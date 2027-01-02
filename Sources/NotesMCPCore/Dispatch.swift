import Foundation
import Synchronization

public struct ToolReply: Sendable {
    public var text: String
    public var objects: [TouchedObject]
    public var count: Int?

    public init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.text = text
        self.objects = objects
        self.count = count
    }
}

final class Subject: Sendable {
    private let held = Mutex<[TouchedObject]>([])
    var objects: [TouchedObject] { held.withLock { $0 } }
    func set(_ objects: [TouchedObject]) { held.withLock { $0 = objects } }
}

public struct NoteTools: ToolHandler {
    @TaskLocal static var subject: Subject?

    private let store: any NoteStore
    private let calendar: Calendar
    private let format: Format
    private let timeout: Duration
    private let folders: ChosenFolders
    private let settleLimit: Duration
    private let settlePoll: Duration

    public init(
        store: any NoteStore, calendar: Calendar = .current, timeout: Duration = Configuration.callTimeout,
        folders: ChosenFolders = .shared, settleLimit: Duration = Configuration.settleLimit,
        settlePoll: Duration = Configuration.settlePoll
    ) {
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.timeout = timeout
        self.folders = folders
        self.settleLimit = settleLimit
        self.settlePoll = settlePoll
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let subject = Subject()
        let trail = FinderAlias.Trail()
        let outcome = await Self.$subject.withValue(subject) {
            await FinderAlias.$trail.withValue(trail) {
                await ToolStandard.$noticesAddedLater.withValue({ trail.notices }) {
                    await Deadline.run(within: timeout) {
                        do {
                            return Result<ToolReply, any Error>.success(try await run(parameters))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            return ToolOutput(text: ToolStandard.withNotices(trail.notices, reply.text), objects: reply.objects, count: reply.count)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started, objects: subject.objects, notices: trail.notices)
        case nil:
            let readOnly =
                ToolCatalog.all().first { $0.name == parameters.name }?.annotations.readOnlyHint ?? true
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds), readOnly: readOnly),
                tool: parameters.name, since: started, objects: subject.objects, notices: trail.notices)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject], notices: [String]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let known = error as? ToolError ?? .storeFailure(error.localizedDescription)
        return ToolOutput(failure: Diagnostics.kind(of: known), text: ToolStandard.withNotices(notices, known.message), objects: objects)
    }

    private func run(_ parameters: ToolCall) async throws -> ToolReply {
        let arguments = Arguments(parameters.arguments, calendar: calendar)

        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            if let other = ToolCatalog.redirects[tool.name]?[stray] {
                throw ToolError.argumentOfAnotherTool(name: stray, tool: tool.name, other: other)
            }
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }

        if tool.name == ToolCatalog.statusName {
            return ToolReply(format.status(store.availability(), binaryPath: Self.binaryPath, folders: folders), objects: [])
        }

        let state = store.availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }

        switch tool.name {
        case ToolCatalog.applicationName: return try await application(arguments)
        case ToolCatalog.setDefaultName: return try await setDefault(arguments)
        case ToolCatalog.accountsName: return try await accounts(arguments)
        case ToolCatalog.foldersName: return try await folders(arguments)
        case ToolCatalog.createFolderName: return try await createFolder(arguments)
        case ToolCatalog.renameFolderName: return try await renameFolder(arguments)
        case ToolCatalog.deleteFolderName: return try await deleteFolder(arguments)
        case ToolCatalog.searchName: return try await search(arguments)
        case ToolCatalog.getName: return try await get(arguments)
        case ToolCatalog.createName: return try await create(arguments)
        case ToolCatalog.renameName: return try await rename(arguments)
        case ToolCatalog.replaceBodyName: return try await replaceBody(arguments)
        case ToolCatalog.moveName: return try await move(arguments)
        case ToolCatalog.deleteName: return try await delete(arguments)
        case ToolCatalog.attachmentsName: return try await attachments(arguments)
        case ToolCatalog.saveAttachmentName: return try await saveAttachment(arguments)
        case ToolCatalog.createAttachmentName: return try await createAttachment(arguments)
        case ToolCatalog.deleteAttachmentName: return try await deleteAttachment(arguments)
        case ToolCatalog.showName: return try await show(arguments)
        default: throw ToolError.unknownTool(tool.name)
        }
    }

    private func settle<Observed: Sendable>(
        _ observe: () async throws -> Observed?, until accepted: (Observed?) -> Bool
    ) async throws -> (observed: Observed?, accepted: Bool) {
        let clock = ContinuousClock()
        let deadline = clock.now + settleLimit
        while true {
            let observed: Observed?
            do {
                observed = try await observe()
            } catch ToolError.notFound {
                observed = nil
            }
            if accepted(observed) { return (observed, true) }
            if clock.now >= deadline { return (observed, false) }
            try await Task.sleep(for: settlePoll)
        }
    }

    private func listing<Row: Sendable & Equatable>(
        _ page: Page<Row>, offset: Int, things: String, notices: [String], fields: [String: Value] = [:],
        key: String, render: (Row) -> Value
    ) -> String {
        ToolStandard.fitting(page.rows.count) { size in
            let shown = Array(page.rows.prefix(size))
            var notices = notices
            let covered = shown.count == page.rows.count ? shown.count + page.unreadable : shown.count
            if let position = Notice.page(offset: offset, count: covered, total: page.total, things: things) {
                notices.append(position)
            }
            if page.unreadable > 0, shown.count == page.rows.count {
                notices.append(
                    "\(page.unreadable) of the \(things) in this range could not be read (\(page.firstProblem ?? "a read failed")) and are not shown.")
            }
            var body = fields
            body["total"] = .int(page.total)
            body[key] = .array(shown.map(render))
            return ToolStandard.withNotices(notices, Format.json(.object(body)))
        }
    }

    private func requireUnlocked(_ note: NoteRecord, action: String) throws {
        guard !note.row.isPasswordProtected else {
            throw ToolError.notePasswordProtected(name: note.row.name, action: action)
        }
    }

    private func requireConfirmation(_ arguments: Arguments, action: String, consequence: String) throws {
        guard try arguments.bool("confirm") else {
            throw ToolError.confirmationRequired(action: action, consequence: consequence)
        }
    }

    private func requireName(_ expected: String, is present: String, kind: String) throws {
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed(expected).caseInsensitiveCompare(trimmed(present)) == .orderedSame else {
            throw ToolError.nameMismatch(kind: kind, expected: expected, present: present)
        }
    }

    private func clippedTitleNotices(_ names: [String]) -> [String] {
        names.contains(where: Format.titleIsClipped)
            ? [Notice.clipped(field: "Name", width: Configuration.titleWidth, tool: ToolCatalog.getName)] : []
    }

    private func concerning(_ objects: TouchedObject...) {
        Self.subject?.set(objects)
    }

    private func quoted(_ name: String) -> String { "'\(ToolStandard.echo(name))'" }

    private func object(_ account: AccountRecord) -> TouchedObject { TouchedObject(name: account.name, identifier: account.id) }
    private func object(_ folder: FolderRecord) -> TouchedObject { TouchedObject(name: folder.name, identifier: folder.id) }
    private func object(_ row: NoteRow) -> TouchedObject { TouchedObject(name: row.name, identifier: row.id) }
    private func object(_ attachment: AttachmentRecord) -> TouchedObject {
        TouchedObject(name: attachment.displayName, identifier: attachment.id)
    }

    private func application(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultSelectionLimit, limits: ToolCatalog.selectionLimitRange)
        let record = try await store.application(selectionOffset: page.offset, selectionLimit: page.limit)
        let account: Value =
            if let id = record.defaultAccountID {
                ["id": .string(id), "name": Format.text(record.defaultAccountName)]
            } else { .null }
        let text = listing(
            record.selection, offset: page.offset, things: "selected notes",
            notices: arguments.notices + clippedTitleNotices(record.selection.rows.map(\.name)),
            fields: ["default_account": account], key: "selection"
        ) { row in
            [
                "id": .string(row.id), "name": .string(Format.clip(row.name, to: Configuration.titleWidth)),
                "password_protected": .bool(row.isPasswordProtected),
            ]
        }
        var touched = record.selection.rows.map { TouchedObject(name: $0.name, identifier: $0.id) }
        if let id = record.defaultAccountID {
            touched.insert(TouchedObject(name: record.defaultAccountName ?? "", identifier: id), at: 0)
        }
        return ToolReply(text, objects: touched)
    }

    private func setDefault(_ arguments: Arguments) async throws -> ToolReply {
        let accountID = try arguments.requiredString("account_id")
        let makeDefault = try arguments.bool("make_default_account")
        let folderID = try arguments.optionalString("default_folder_id")
        guard makeDefault || folderID != nil else {
            throw ToolError.badArgument(
                name: "make_default_account",
                reason: "nothing was asked for: pass make_default_account=true or default_folder_id")
        }
        var chosen: FolderRecord?
        if let folderID {
            let folder = try await store.folder(id: folderID)
            var owner = folder.container
            while owner.kind == .folder { owner = try await store.folder(id: owner.id).container }
            if owner.id != accountID {
                throw ToolError.badArgument(
                    name: "default_folder_id", reason: "that folder belongs to another account than account_id")
            }
            chosen = folder
        }
        let before = try await store.account(id: accountID)
        try await store.setDefault(accountID: accountID, makeDefaultAccount: makeDefault, defaultFolderID: folderID)
        let applied = try await settle(
            { () -> (application: ApplicationRecord, account: AccountRecord) in
                (
                    try await store.application(selectionOffset: 0, selectionLimit: 1),
                    try await store.account(id: accountID)
                )
            },
            until: { state in
                guard let state else { return false }
                return (!makeDefault || state.application.defaultAccountID == accountID)
                    && (folderID == nil || state.account.defaultFolderID == folderID)
            })
        guard let state = applied.observed, applied.accepted else {
            throw ToolError.notApplied(
                what: "the default account or folder read back is not the one asked for")
        }
        var done = "Set the default"
        if makeDefault { done += ": \(quoted(before.name)) is now the default account" }
        if let chosen { done += "; \(quoted(chosen.name)) is now the default folder of \(quoted(before.name))" }
        let text = format.receipt(
            done + ".",
            [
                "default_account": [
                    "id": Format.text(state.application.defaultAccountID),
                    "name": Format.text(state.application.defaultAccountName),
                ],
                "account": Format.value(state.account),
            ])
        return ToolReply(text, objects: [object(state.account)] + (chosen.map { [object($0)] } ?? []))
    }

    private func accounts(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultAccountLimit, limits: ToolCatalog.accountLimitRange)
        let result = try await store.accounts(offset: page.offset, limit: page.limit)
        let text = listing(
            result, offset: page.offset, things: "accounts", notices: arguments.notices, key: "accounts",
            render: Format.value)
        return ToolReply(text, objects: result.rows.map(object))
    }

    private func folders(_ arguments: Arguments) async throws -> ToolReply {
        let container = try arguments.optionalString("container_id")
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultFolderLimit, limits: ToolCatalog.folderLimitRange)
        let result = try await store.folders(inContainer: container, offset: page.offset, limit: page.limit)
        let text = listing(
            result, offset: page.offset, things: "folders", notices: arguments.notices, key: "folders",
            render: Format.value)
        return ToolReply(text, objects: result.rows.map(object))
    }

    private func createFolder(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("name")
        let container = try arguments.optionalString("container_id")
        let id = try await store.createFolder(name: name, inContainer: container)
        let read = try await settle({ try await store.folder(id: id) }, until: { $0 != nil })
        guard let folder = read.observed else {
            throw ToolError.notApplied(what: "the folder it made cannot be read back")
        }
        let text = format.receipt(
            "Created the folder \(quoted(folder.name)) in \(quoted(folder.container.name)).", Format.value(folder))
        return ToolReply(text, objects: [object(folder)])
    }

    private func renameFolder(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let name = try arguments.requiredString("name")
        let expected = try arguments.expectedName()
        let before = try await store.folder(id: id)
        concerning(object(before))
        try requireName(expected, is: before.name, kind: "folder")
        try await store.renameFolder(id: id, to: name)
        let read = try await settle({ try await store.folder(id: id) }, until: { $0?.name == name })
        guard read.accepted, let renamed = read.observed else {
            throw ToolError.notApplied(what: "the folder's name read back is not the one asked for")
        }
        let text = format.receipt(
            "Renamed the folder \(quoted(before.name)) to \(quoted(renamed.name)).", Format.value(renamed))
        return ToolReply(text, objects: [object(renamed)])
    }

    private func deleteFolder(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        try requireConfirmation(
            arguments, action: "Deleting a folder",
            consequence: "It deletes the folder with the notes and folders in it, and this server cannot undo it.")
        let folder = try await store.folder(id: id)
        concerning(object(folder))
        try requireName(expected, is: folder.name, kind: "folder")
        try await store.deleteFolder(id: id)
        let read = try await settle(
            { try await store.folder(id: id) }, until: { $0 == nil || $0?.container.id != folder.container.id })
        guard read.accepted else { throw ToolError.notApplied(what: "the folder is still where it was") }
        let text = format.receipt(
            "Deleted the folder \(quoted(folder.name)) from \(quoted(folder.container.name)). This server cannot undo it.",
            Format.value(folder))
        return ToolReply(text, objects: [object(folder)])
    }

    private func search(_ arguments: Arguments) async throws -> ToolReply {
        let container = try arguments.optionalString("container_id")
        let from = try arguments.optionalDate("from_date")?.date
        let to = try arguments.optionalDate("to_date")?.through
        if let from, let to, to < from {
            throw ToolError.badArgument(
                name: "to_date",
                reason: "it is earlier than from_date. Both are inclusive: pass a from_date that is not after to_date, or only one of the two.")
        }
        let filter = NoteFilter(
            query: try arguments.optionalString("query"),
            nameContains: try arguments.optionalString("name_contains"),
            plaintextContains: try arguments.optionalString("plaintext_contains"),
            isShared: try arguments.optionalBool("shared"),
            isPasswordProtected: try arguments.optionalBool("password_protected"),
            dateField: try arguments.dateField("date_field"), from: from, to: to)
        let page = try arguments.page(
            defaultLimit: Configuration.searchLimit, limits: ToolCatalog.searchLimitRange)
        let result = try await store.notes(
            inContainer: container, matching: filter, offset: page.offset, limit: page.limit)
        var notices =
            arguments.notices
            + clippedTitleNotices(result.rows.flatMap { [$0.name, $0.containerName] })
        if result.total == 0 {
            notices.append(
                "No note matched. This does not prove no such text exists: the text of a password-protected note is never matched, and a container_id covers only the notes directly in it. Matching ignores letter case but not accents.")
        }
        let text = listing(
            result, offset: page.offset, things: "notes", notices: notices, key: "notes", render: format.value)
        return ToolReply(text, objects: result.rows.map(object))
    }

    private func get(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let wantsHTML = try arguments.bool("html")
        let characterOffset = try arguments.int("character_offset", default: 0, in: ToolCatalog.offsetRange)
        let maxCharacters = try arguments.int(
            "max_characters", default: Configuration.textLimit, in: ToolCatalog.maxCharactersRange)
        let note = try await store.note(id: id, content: wantsHTML ? .html : .plaintext)
        let notices = arguments.notices
        let touched = [object(note.row)]
        guard !note.row.isPasswordProtected else {
            return ToolReply(format.record(note, text: nil, label: "", notices: notices), objects: touched)
        }
        let full = (wantsHTML ? note.body : note.plaintext) ?? ""
        let text = ToolStandard.fitting(maxCharacters) { size in
            let window = ToolStandard.window(
                of: full, characterOffset: characterOffset, maxCharacters: size)
            var shown = notices
            if let position = window.notice { shown.append(position) }
            let label =
                wantsHTML ? "HTML, \(full.count) characters"
                : "plain text, \(full.count) characters; html=true returns the markup"
            return format.record(note, text: window.text, label: label, notices: shown)
        }
        return ToolReply(text, objects: touched)
    }

    private func created(_ id: String, _ title: String) async throws -> ToolReply {
        let read = try await settle({ try await store.note(id: id, content: .none) }, until: { $0 != nil })
        guard let note = read.observed else {
            throw ToolError.notApplied(what: "the note it made cannot be read back")
        }
        let text = format.receipt(
            "\(title) \(quoted(note.row.name)) in \(quoted(note.row.containerName)).", format.value(note))
        return ToolReply(text, objects: [object(note.row)])
    }

    private func create(_ arguments: Arguments) async throws -> ToolReply {
        let body = try arguments.requiredBody("body")
        let name = try arguments.optionalString("name")
        let container = try arguments.optionalString("container_id")
        let id = try await store.createNote(name: name, body: body, inContainer: container)
        return try await created(id, "Created the note")
    }

    private func rename(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let name = try arguments.requiredString("name")
        let expected = try arguments.expectedName()
        let existing = try await store.note(id: id, content: .none)
        concerning(object(existing.row))
        try requireName(expected, is: existing.row.name, kind: "note")
        try requireUnlocked(existing, action: "renaming it")
        try await store.updateNote(id: id, name: name, body: nil)
        let read = try await settle(
            { try await store.note(id: id, content: .none) }, until: { $0?.row.name == name })
        guard read.accepted, let renamed = read.observed else {
            throw ToolError.notApplied(what: "the note's name read back is not the one asked for")
        }
        let done = "Renamed the note \(quoted(existing.row.name)) to \(quoted(renamed.row.name))."
        return ToolReply(format.receipt(done, format.value(renamed)), objects: [object(renamed.row)])
    }

    private func replaceBody(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let body = try arguments.requiredBody("body")
        let expected = try arguments.expectedName()
        try requireConfirmation(
            arguments, action: "Replacing a note's body",
            consequence: "It replaces the whole content of the note, and this server cannot undo it.")
        let existing = try await store.note(id: id, content: .none)
        concerning(object(existing.row))
        try requireName(expected, is: existing.row.name, kind: "note")
        try requireUnlocked(existing, action: "changing it")
        try await store.updateNote(id: id, name: nil, body: body)
        let read = try await settle({ try await store.note(id: id, content: .none) }, until: { $0 != nil })
        guard let updated = read.observed else {
            throw ToolError.notApplied(what: "the note cannot be read back")
        }
        let renamed =
            updated.row.name == existing.row.name
            ? "" : " Notes renamed it to \(quoted(updated.row.name)), the body's first line."
        let done = "Replaced the body of the note \(quoted(existing.row.name)).\(renamed) The previous content is gone."
        return ToolReply(format.receipt(done, format.value(updated)), objects: [object(updated.row)])
    }

    private func move(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let container = try arguments.requiredString("container_id")
        let expected = try arguments.expectedName()
        let note = try await store.note(id: id, content: .none)
        concerning(object(note.row))
        try requireName(expected, is: note.row.name, kind: "note")
        try requireUnlocked(note, action: "moving it")
        let destination = try await store.folder(id: container)
        try await store.moveNote(id: id, toContainer: container)
        let read = try await settle(
            { try await store.note(id: id, content: .none) }, until: { $0?.row.containerID == container })
        guard let moved = read.observed else {
            throw ToolError.notApplied(
                what: "the note no longer has that id; Notes may have re-created it in the destination, as it can when a note changes account. Search the destination for it before repeating the call. It was not found")
        }
        guard read.accepted else {
            throw ToolError.notApplied(what: "the note is not in the folder asked for")
        }
        let text = format.receipt(
            "Moved the note \(quoted(moved.row.name)) from \(quoted(note.row.containerName)) into \(quoted(destination.name)).",
            format.value(moved))
        return ToolReply(text, objects: [object(moved.row)])
    }

    private func delete(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        try requireConfirmation(
            arguments, action: "Deleting a note",
            consequence: "This server cannot undo it.")
        let note = try await store.note(id: id, content: .plaintext)
        concerning(object(note.row))
        try requireName(expected, is: note.row.name, kind: "note")
        try requireUnlocked(note, action: "deleting it")
        try await store.deleteNote(id: id)
        let read = try await settle(
            { try await store.note(id: id, content: .none) },
            until: { $0 == nil || $0?.row.containerID != note.row.containerID })
        guard read.accepted else { throw ToolError.notApplied(what: "the note is still where it was") }
        let done = "Deleted the note \(quoted(note.row.name)) from \(quoted(note.row.containerName)). This server cannot undo it."
        let text = ToolStandard.fitting(ToolCatalog.receiptTextWidth) {
            format.deleted(note, textWidth: $0, done: done)
        }
        return ToolReply(text, objects: [object(note.row)])
    }

    private func attachments(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultAttachmentLimit, limits: ToolCatalog.attachmentLimitRange)
        try requireUnlocked(try await store.note(id: id, content: .none), action: "listing its attachments")
        let result = try await store.attachments(ofNote: id, offset: page.offset, limit: page.limit)
        let text = listing(
            result, offset: page.offset, things: "attachments", notices: arguments.notices,
            key: "attachments", render: format.value)
        return ToolReply(text, objects: result.rows.map(object))
    }

    private func lockedGuard(forAttachment attachment: AttachmentRecord, action: String) async throws {
        try requireUnlocked(try await store.note(id: attachment.noteID, content: .none), action: action)
    }

    private func saveAttachment(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let manager = FileManager.default
        let requested = arguments.isGiven("file") ? try arguments.chosenPath("file", in: folders, forNewFile: true) : nil
        if let requested {
            guard !manager.fileExists(atPath: requested) else { throw ToolError.fileExists(path: requested) }
            let parent = URL(fileURLWithPath: requested).deletingLastPathComponent().path
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: parent, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw ToolError.folderMissing(path: parent)
            }
        }
        guard let destination = folders.destination else { throw ToolError.noFolderChosen }
        let attachment = try await store.attachment(id: id)
        concerning(object(attachment))
        try await lockedGuard(forAttachment: attachment, action: "saving its attachment")
        let path: String
        if let requested {
            path = requested
        } else {
            path = try AttachmentFileName.freePath(for: attachment.name ?? "attachment", in: destination) {
                manager.fileExists(atPath: $0)
            }
        }
        try await store.saveAttachment(id: id, toPath: path)
        let written = try await settle({ manager.fileExists(atPath: path) ? true : nil }, until: { $0 == true })
        guard written.accepted else {
            throw ToolError.notApplied(what: "no file appeared at '\(ToolStandard.echo(path))'")
        }
        let text = format.receipt(
            "Saved the attachment \(quoted(attachment.displayName)) of the note \(quoted(attachment.noteName)) to a new file.",
            ["path": .string(path), "attachment": format.value(attachment)])
        return ToolReply(text, objects: [object(attachment)])
    }

    private func createAttachment(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let path = try arguments.chosenPath("file", in: folders)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
            FileManager.default.isReadableFile(atPath: path)
        else { throw ToolError.fileMissing(path: path) }
        let note = try await store.note(id: id, content: .none)
        concerning(object(note.row))
        try requireUnlocked(note, action: "attaching a file to it")
        let attachmentID = try await store.createAttachment(inNote: id, fromFileAtPath: path)
        let read = try await settle({ try await store.attachment(id: attachmentID) }, until: { $0 != nil })
        guard let attachment = read.observed else {
            throw ToolError.notApplied(what: "the attachment it made cannot be read back")
        }
        let text = format.receipt(
            "Attached the file as \(quoted(attachment.displayName)) to the note \(quoted(note.row.name)). Notes shows the attachment twice in the note, with one id.",
            format.value(attachment))
        return ToolReply(text, objects: [object(attachment)])
    }

    private func deleteAttachment(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.requiredString("id")
        let expected = try arguments.expectedName()
        try requireConfirmation(
            arguments, action: "Deleting an attachment",
            consequence: "This server cannot undo it.")
        let attachment = try await store.attachment(id: id)
        concerning(object(attachment))
        try requireName(expected, is: attachment.displayName, kind: "attachment")
        try await lockedGuard(forAttachment: attachment, action: "deleting its attachment")
        try await store.deleteAttachment(id: id)
        let read = try await settle(
            { try await store.attachment(id: id) }, until: { $0 == nil || $0?.noteID != attachment.noteID })
        guard read.accepted else { throw ToolError.notApplied(what: "the attachment is still where it was") }
        let text = format.receipt(
            "Deleted the attachment \(quoted(attachment.displayName)) from the note \(quoted(attachment.noteName)). This server cannot undo it.",
            format.value(attachment))
        return ToolReply(text, objects: [object(attachment)])
    }

    private func shownName(kind: ShowKind, id: String) async throws -> String {
        switch kind {
        case .account: return try await store.account(id: id).name
        case .folder: return try await store.folder(id: id).name
        case .note: return try await store.note(id: id, content: .none).row.name
        case .attachment: return try await store.attachment(id: id).displayName
        }
    }

    private func show(_ arguments: Arguments) async throws -> ToolReply {
        let url = try arguments.optionalString("url")
        let id = try arguments.optionalString("id")
        let separately = try arguments.bool("separately")
        if let url {
            guard id == nil, !arguments.isGiven("kind") else {
                throw ToolError.badArgument(name: "url", reason: "pass either url, or kind with id, not both")
            }
            guard URL(string: url) != nil else {
                throw ToolError.badArgument(name: "url", reason: "a URL was expected")
            }
            try await store.openNoteLocation(url)
            return ToolReply(
                format.receipt("Asked Notes to open the location \(quoted(url)).", ["url": .string(url)]),
                objects: [TouchedObject(name: ToolStandard.echo(url))])
        }
        guard let id else { throw ToolError.missingArgument("id") }
        let kind = try arguments.showKind("kind")
        let name = try await shownName(kind: kind, id: id)
        concerning(TouchedObject(name: name, identifier: id))
        try await store.show(kind: kind, id: id, separately: separately)
        return ToolReply(
            format.receipt(
                "Asked Notes to show the \(kind.rawValue) \(quoted(name)).",
                [
                    "kind": .string(kind.rawValue), "id": .string(id), "name": .string(name),
                    "separately": .bool(separately),
                ]),
            objects: [TouchedObject(name: name, identifier: id)])
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? "(unknown)"
    }
}
