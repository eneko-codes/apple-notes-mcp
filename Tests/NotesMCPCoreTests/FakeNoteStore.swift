import Foundation
import Synchronization

@testable import NotesMCPCore

final class FakeNoteStore: NoteStore, @unchecked Sendable {
    private let lock = NSLock()
    var state = NotesAvailability.ready
    var accountList: [AccountRecord] = []
    var folderList: [FolderRecord] = []
    var noteList: [NoteRecord] = []
    var attachmentList: [AttachmentRecord] = []
    var defaultAccountID: String?
    var selection: [SelectionRow] = []
    var filters: [NoteFilter] = []
    var calls: [String] = []
    var lastSavedPath: String?
    var applyWrites = true
    var delay: Duration?
    var staleReadsAfterWrites = 0
    var unreadableFolders: Set<String> = []
    private var queued: [() -> Void] = []
    private var countdown = 0
    private var counter = 0

    func availability() -> NotesAvailability { state }

    private func locked<Result>(_ body: () throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func read<Result>(_ body: () throws -> Result) rethrows -> Result {
        try locked {
            if !queued.isEmpty {
                if countdown > 0 { countdown -= 1 }
                if countdown == 0 {
                    queued.forEach { $0() }
                    queued = []
                }
            }
            return try body()
        }
    }

    private func write(_ name: String, _ change: @escaping () -> Void) {
        locked {
            calls.append(name)
            guard applyWrites else { return }
            if staleReadsAfterWrites > 0 {
                queued.append(change)
                countdown = staleReadsAfterWrites
            } else {
                change()
            }
        }
    }

    private func slice<Row>(_ rows: [Row], _ offset: Int, _ limit: Int) -> [Row] {
        Array(rows.dropFirst(offset).prefix(limit))
    }

    private func nextID(_ kind: String) -> String {
        counter += 1
        return "x-coredata://INVENTED/IC\(kind)/p\(900 + counter)"
    }

    private func missing(_ kind: String, _ id: String) -> ToolError { .notFound(kind: kind, id: id) }

    private func pause() async throws {
        if let delay { try await Task.sleep(for: delay) }
    }

    private func container(_ id: String) -> ContainerRecord? {
        if let account = accountList.first(where: { $0.id == id }) {
            return ContainerRecord(id: id, name: account.name, kind: .account)
        }
        if let folder = folderList.first(where: { $0.id == id }) {
            return ContainerRecord(id: id, name: folder.name, kind: .folder)
        }
        return nil
    }

    private func requireContainer(_ id: String?) throws {
        guard let id else { return }
        guard container(id) != nil else { throw missing("account or folder", id) }
    }

    func application(selectionOffset: Int, selectionLimit: Int) async throws -> ApplicationRecord {
        read {
            ApplicationRecord(
                defaultAccountID: defaultAccountID,
                defaultAccountName: accountList.first { $0.id == defaultAccountID }?.name,
                selection: Page(total: selection.count, rows: slice(selection, selectionOffset, selectionLimit)))
        }
    }

    func setDefault(accountID: String, makeDefaultAccount: Bool, defaultFolderID: String?) async throws {
        try locked {
            guard accountList.contains(where: { $0.id == accountID }) else { throw missing("account", accountID) }
        }
        write("setDefault") { [self] in
            if makeDefaultAccount { defaultAccountID = accountID }
            if let defaultFolderID, let index = accountList.firstIndex(where: { $0.id == accountID }) {
                let account = accountList[index]
                accountList[index] = AccountRecord(
                    id: account.id, name: account.name, isUpgraded: account.isUpgraded,
                    defaultFolderID: defaultFolderID,
                    defaultFolderName: folderList.first { $0.id == defaultFolderID }?.name)
            }
        }
    }

    func accounts(offset: Int, limit: Int) async throws -> Page<AccountRecord> {
        read { Page(total: accountList.count, rows: slice(accountList, offset, limit)) }
    }

    func account(id: String) async throws -> AccountRecord {
        try read {
            guard let account = accountList.first(where: { $0.id == id }) else { throw missing("account", id) }
            return account
        }
    }

    func folders(inContainer containerID: String?, offset: Int, limit: Int) async throws -> Page<FolderRecord> {
        try read {
            try requireContainer(containerID)
            let rows = folderList.filter { containerID == nil || $0.container.id == containerID }
            let page = slice(rows, offset, limit)
            let readable = page.filter { !unreadableFolders.contains($0.id) }
            return Page(
                total: rows.count, rows: readable, unreadable: page.count - readable.count,
                firstProblem: page.count == readable.count ? nil : "reading 'name' failed with error -1728")
        }
    }

    func folder(id: String) async throws -> FolderRecord {
        try read {
            guard let folder = folderList.first(where: { $0.id == id }) else { throw missing("folder", id) }
            return folder
        }
    }

    func createFolder(name: String, inContainer containerID: String?) async throws -> String {
        try locked { try requireContainer(containerID) }
        let id = locked { nextID("Folder") }
        write("createFolder") { [self] in
            let destination = container(containerID ?? accountList.first?.id ?? "")
                ?? ContainerRecord(id: "", name: "", kind: .account)
            folderList.append(FolderRecord(id: id, name: name, isShared: false, container: destination))
        }
        return id
    }

    func renameFolder(id: String, to name: String) async throws {
        write("renameFolder") { [self] in
            guard let index = folderList.firstIndex(where: { $0.id == id }) else { return }
            let folder = folderList[index]
            folderList[index] = FolderRecord(id: id, name: name, isShared: folder.isShared, container: folder.container)
        }
    }

    func deleteFolder(id: String) async throws {
        write("deleteFolder") { [self] in folderList.removeAll { $0.id == id } }
    }

    private func matches(_ note: NoteRecord, _ filter: NoteFilter) -> Bool {
        let row = note.row
        func has(_ text: String, _ part: String) -> Bool { text.range(of: part, options: .caseInsensitive) != nil }
        let readable = { (part: String) in !row.isPasswordProtected && has(note.plaintext ?? "", part) }
        if let query = filter.query, !(has(row.name, query) || readable(query)) { return false }
        if let part = filter.nameContains, !has(row.name, part) { return false }
        if let part = filter.plaintextContains, !readable(part) { return false }
        if let shared = filter.isShared, row.isShared != shared { return false }
        if let locked = filter.isPasswordProtected, row.isPasswordProtected != locked { return false }
        let moment = (filter.dateField == .creationDate ? row.creationDate : row.modificationDate) ?? .distantPast
        if let from = filter.from, moment < from { return false }
        if let to = filter.to, moment > to { return false }
        return true
    }

    func notes(
        inContainer containerID: String?, matching filter: NoteFilter, offset: Int, limit: Int
    ) async throws -> Page<NoteRow> {
        try await pause()
        return try read {
            try requireContainer(containerID)
            filters.append(filter)
            let rows = noteList.filter { containerID == nil || $0.row.containerID == containerID }
                .filter { matches($0, filter) }
                .map(\.row)
                .sorted {
                    let left = $0.modificationDate ?? .distantPast
                    let right = $1.modificationDate ?? .distantPast
                    return left == right ? $0.id < $1.id : left > right
                }
            return Page(total: rows.count, rows: slice(rows, offset, limit))
        }
    }

    func note(id: String, content: NoteContent) async throws -> NoteRecord {
        try read {
            guard let note = noteList.first(where: { $0.row.id == id }) else { throw missing("note", id) }
            let locked = note.row.isPasswordProtected
            return NoteRecord(
                row: note.row, attachmentCount: locked ? nil : note.attachmentCount,
                plaintext: !locked && content == .plaintext ? note.plaintext : nil,
                body: !locked && content == .html ? note.body : nil)
        }
    }

    func createNote(name: String?, body: String, inContainer containerID: String?) async throws -> String {
        try locked { try requireContainer(containerID) }
        let id = locked { nextID("Note") }
        write("createNote") { [self] in
            let folder = containerID ?? folderList.first?.id ?? ""
            let text = body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            noteList.append(
                NoteRecord(
                    row: NoteRow(
                        id: id, name: name ?? text, creationDate: Fixtures.now, modificationDate: Fixtures.now,
                        isPasswordProtected: false, isShared: false, containerID: folder,
                        containerName: container(folder)?.name ?? ""),
                    attachmentCount: 0, plaintext: text, body: body))
        }
        return id
    }

    private func replace(_ id: String, _ change: (NoteRecord) -> NoteRecord) {
        guard let index = noteList.firstIndex(where: { $0.row.id == id }) else { return }
        noteList[index] = change(noteList[index])
    }

    func updateNote(id: String, name: String?, body: String?) async throws {
        write("updateNote") { [self] in
            replace(id) { note in
                let text = body?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                let row = NoteRow(
                    id: id, name: name ?? text ?? note.row.name, creationDate: note.row.creationDate,
                    modificationDate: Fixtures.now, isPasswordProtected: false, isShared: note.row.isShared,
                    containerID: note.row.containerID, containerName: note.row.containerName)
                return NoteRecord(
                    row: row, attachmentCount: note.attachmentCount, plaintext: text ?? note.plaintext,
                    body: body ?? note.body)
            }
        }
    }

    func moveNote(id: String, toContainer containerID: String) async throws {
        try locked { try requireContainer(containerID) }
        write("moveNote") { [self] in
            replace(id) { note in
                NoteRecord(
                    row: NoteRow(
                        id: id, name: note.row.name, creationDate: note.row.creationDate,
                        modificationDate: note.row.modificationDate, isPasswordProtected: false,
                        isShared: note.row.isShared, containerID: containerID,
                        containerName: container(containerID)?.name ?? ""),
                    attachmentCount: note.attachmentCount, plaintext: note.plaintext, body: note.body)
            }
        }
    }

    func deleteNote(id: String) async throws {
        write("deleteNote") { [self] in noteList.removeAll { $0.row.id == id } }
    }

    func attachments(ofNote id: String, offset: Int, limit: Int) async throws -> Page<AttachmentRecord> {
        try read {
            guard noteList.contains(where: { $0.row.id == id }) else { throw missing("note", id) }
            let rows = attachmentList.filter { $0.noteID == id }
            return Page(total: rows.count, rows: slice(rows, offset, limit))
        }
    }

    func attachment(id: String) async throws -> AttachmentRecord {
        try read {
            guard let attachment = attachmentList.first(where: { $0.id == id }) else {
                throw missing("attachment", id)
            }
            return attachment
        }
    }

    func saveAttachment(id: String, toPath path: String) async throws {
        locked { lastSavedPath = path }
        write("saveAttachment") { FileManager.default.createFile(atPath: path, contents: Data("invented".utf8)) }
    }

    func createAttachment(inNote id: String, fromFileAtPath path: String) async throws -> String {
        let attachment = locked { nextID("Attachment") }
        write("createAttachment") { [self] in
            attachmentList.append(
                AttachmentRecord(
                    id: attachment, name: URL(fileURLWithPath: path).lastPathComponent, noteID: id,
                    noteName: noteList.first { $0.row.id == id }?.row.name ?? "", contentIdentifier: nil,
                    creationDate: Fixtures.now, modificationDate: Fixtures.now, url: nil, isShared: false))
        }
        return attachment
    }

    func deleteAttachment(id: String) async throws {
        write("deleteAttachment") { [self] in attachmentList.removeAll { $0.id == id } }
    }

    func show(kind: ShowKind, id: String, separately: Bool) async throws {
        locked { calls.append("show \(kind.rawValue) \(separately)") }
    }

    func openNoteLocation(_ location: String) async throws {
        locked { calls.append("open \(location)") }
    }
}

enum Fixtures {
    static let now = date(2026, 8, 9, 12, 0)

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static let iCloud = ContainerRecord(id: "acct-1", name: "iCloud", kind: .account)
    static let archive = ContainerRecord(id: "f-2", name: "Archive", kind: .folder)

    static func note(
        _ id: String, _ name: String, in folder: String = "f-1", folderName: String = "Notes", text: String = "",
        locked: Bool = false, modified: Date = now
    ) -> NoteRecord {
        NoteRecord(
            row: NoteRow(
                id: id, name: name, creationDate: date(2026, 8, 1, 9, 0), modificationDate: modified,
                isPasswordProtected: locked, isShared: false, containerID: folder, containerName: folderName),
            attachmentCount: 0, plaintext: text, body: "<div>\(text)</div>")
    }

    static func stocked() -> FakeNoteStore {
        let store = FakeNoteStore()
        store.accountList = [
            AccountRecord(id: "acct-1", name: "iCloud", isUpgraded: true, defaultFolderID: "f-1", defaultFolderName: "Notes")
        ]
        store.defaultAccountID = "acct-1"
        store.folderList = [
            FolderRecord(id: "f-1", name: "Notes", isShared: false, container: iCloud),
            FolderRecord(id: "f-2", name: "Archive", isShared: false, container: iCloud),
            FolderRecord(id: "f-3", name: "Old", isShared: false, container: archive),
        ]
        store.noteList = [
            note("n1", "Tide tables", text: "High water at 04:12"),
            note("n2", "Shopping", text: "bread, olives, ice", modified: date(2026, 8, 8, 9, 0)),
            note("n3", "Sealed", in: "f-2", folderName: "Archive", text: "Invented sealed words", locked: true),
        ]
        store.attachmentList = [
            AttachmentRecord(
                id: "a1", name: "map.png", noteID: "n1", noteName: "Tide tables", contentIdentifier: "cid:a1",
                creationDate: now, modificationDate: now, url: nil, isShared: false),
            AttachmentRecord(
                id: "a3", name: "sealed.png", noteID: "n3", noteName: "Sealed", contentIdentifier: nil,
                creationDate: now, modificationDate: now, url: nil, isShared: false),
        ]
        store.selection = [SelectionRow(id: "n1", name: "Tide tables", isPasswordProtected: false)]
        return store
    }
}

struct ToolResult {
    var text: String
    var isError: Bool
    var objects: [TouchedObject]
    var failure: String?
}

func call(
    _ name: String, _ arguments: [String: Value] = [:], store: FakeNoteStore,
    timeout: Duration = Configuration.callTimeout, settleLimit: Duration = .zero, folder: URL? = FileManager.default.temporaryDirectory
) async -> ToolResult {
    let tools = NoteTools(
        store: store, calendar: Fixtures.calendar, timeout: timeout,
        folders: ChosenFolders(paths: folder.map { [$0.resolvingSymlinksInPath().path] } ?? [], canWrite: true),
        settleLimit: settleLimit, settlePoll: .milliseconds(1))
    let output = await tools.handle(.init(name: name, arguments: arguments))
    return ToolResult(text: output.text, isError: output.isError, objects: output.objects, failure: output.failure)
}
