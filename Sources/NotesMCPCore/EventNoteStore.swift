import Foundation

public struct EventNoteStore: NoteStore {
    let session: NotesSession

    public init(
        connection: any NotesConnection = SystemNotesConnection(), eventTimeout: Duration = Configuration.eventTimeout
    ) {
        session = NotesSession(connection: connection, eventTimeout: eventTimeout)
    }

    public func availability() -> NotesAvailability {
        session.connection.availability()
    }

    func perform<Result>(writes: Bool, _ body: () async throws -> Result) async throws -> Result {
        let state = availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
        do {
            return try await body()
        } catch let failure as EventFailure {
            let now = availability()
            if now.blocksCalls { throw ToolError.notAvailable(now) }
            throw session.failure(failure, writes: writes)
        }
    }

    struct Reference {
        let kind: Code
        let id: String
        let name: String

        var containerKind: ContainerKind { NotesTerms.isAccount(kind) ? .account : .folder }
    }

    func identity(of reply: EventValue, what: String) async throws -> Reference? {
        switch reply {
        case .missing:
            return nil
        case .specifier(let target):
            guard let kind = target.kind else {
                throw ToolError.unexpectedReply(property: what, found: reply.typeName)
            }
            let identifier = try await session.read("id of \(what)", NotesTerms.noteID.code, of: target)
            guard case .text(let id) = identifier, !id.isEmpty else { throw ToolError.emptyIdentifier(what: "id of \(what)") }
            let name = try await session.read("name of \(what)", NotesTerms.noteName.code, of: target)
            guard case .text(let text) = name else {
                if name.isMissing { return Reference(kind: kind, id: id, name: "") }
                throw ToolError.unexpectedReply(property: "name of \(what)", found: name.typeName)
            }
            return Reference(kind: kind, id: id, name: text)
        default:
            throw ToolError.unexpectedReply(property: what, found: reply.typeName)
        }
    }

    func required(_ reference: Reference?, what: String) throws -> Reference {
        guard let reference else { throw ToolError.emptyIdentifier(what: what) }
        return reference
    }

    func identifiers(of scope: Specifier, term: PropertyTerm, matching: Bool = false) async throws -> [String] {
        let values = matching ? try await session.matchingColumn(term, of: scope) : try await session.column(term, of: scope)
        let reading = Reading(term)
        return try values.map { value in
            let text = try reading.text(value)
            guard !text.isEmpty else { throw ToolError.emptyIdentifier(what: term.name) }
            return text
        }
    }

    static func isDuplicateFolderName(_ failure: EventFailure) -> Bool {
        failure.number == -10000 && failure.message?.localizedCaseInsensitiveContains("duplicate folder name") == true
    }

    static func unique(_ identifiers: [String]) -> [String] {
        var seen = Set<String>()
        return identifiers.filter { seen.insert($0).inserted }
    }

    static func slice<Row>(_ rows: [Row], offset: Int, limit: Int) -> [Row] {
        Array(rows.dropFirst(offset).prefix(limit))
    }

    func locate(_ kind: Code, id: String, noun: String) async throws -> Specifier {
        let found = try await session.matching(
            kind, in: .application, where: .equals(property: NotesTerms.noteID.code, value: .text(id)))
        guard !found.isEmpty else { throw ToolError.notFound(kind: noun, id: id) }
        return .application.identified(kind, .text(id))
    }

    func locateContainer(_ id: String) async throws -> (target: Specifier, kind: ContainerKind) {
        let test = Test.equals(property: NotesTerms.noteID.code, value: .text(id))
        if !(try await session.matching(NotesTerms.account, in: .application, where: test)).isEmpty {
            return (.application.identified(NotesTerms.account, .text(id)), .account)
        }
        if !(try await session.matching(NotesTerms.folder, in: .application, where: test)).isEmpty {
            return (.application.identified(NotesTerms.folder, .text(id)), .folder)
        }
        throw ToolError.notFound(kind: "account or folder", id: id)
    }

    func owner(of containerID: String?) async throws -> Specifier {
        guard let containerID else { return .application }
        return try await locateContainer(containerID).target
    }

    func flag(_ term: PropertyTerm, of target: Specifier) async throws -> Bool {
        try Reading(term).boolean(try await session.read(term, of: target))
    }

    func text(_ term: PropertyTerm, of target: Specifier) async throws -> String {
        try Reading(term).text(try await session.read(term, of: target))
    }

    func optionalText(_ term: PropertyTerm, of target: Specifier) async throws -> String? {
        try Reading(term).optionalText(try await session.read(term, of: target))
    }

    func date(_ term: PropertyTerm, of target: Specifier) async throws -> Date? {
        try Reading(term).optionalDate(try await session.read(term, of: target))
    }

    func made(_ reply: EventValue, what: String) async throws -> String {
        guard case .specifier(let created) = reply else {
            throw ToolError.madeWithoutIdentifier(what: what)
        }
        do {
            let identifier = try await session.read("id of the new \(what)", NotesTerms.noteID.code, of: created)
            guard case .text(let id) = identifier, !id.isEmpty else { throw ToolError.madeWithoutIdentifier(what: what) }
            return id
        } catch is ToolError {
            throw ToolError.madeWithoutIdentifier(what: what)
        }
    }

    public func application(selectionOffset: Int, selectionLimit: Int) async throws -> ApplicationRecord {
        try await perform(writes: false) {
            let account = try await identity(
                of: try await session.read(NotesTerms.defaultAccount, of: .application), what: "default account")
            let reply = try await session.read(NotesTerms.selection, of: .application)
            let selected = try session.specifiers(of: reply)
            var rows: [SelectionRow] = []
            for target in Self.slice(selected, offset: selectionOffset, limit: selectionLimit) {
                let id = try await text(NotesTerms.noteID, of: target)
                guard !id.isEmpty else { throw ToolError.emptyIdentifier(what: "id of a selected note") }
                rows.append(
                    SelectionRow(
                        id: id, name: try await text(NotesTerms.noteName, of: target),
                        isPasswordProtected: try await flag(NotesTerms.notePasswordProtected, of: target)))
            }
            return ApplicationRecord(
                defaultAccountID: account?.id, defaultAccountName: account?.name,
                selection: Page(total: selected.count, rows: rows))
        }
    }

    public func setDefault(accountID: String, makeDefaultAccount: Bool, defaultFolderID: String?) async throws {
        try await perform(writes: true) {
            let account = try await locate(NotesTerms.account, id: accountID, noun: "account")
            var folder: Specifier?
            if let defaultFolderID { folder = try await locate(NotesTerms.folder, id: defaultFolderID, noun: "folder") }
            if makeDefaultAccount { try await session.set(NotesTerms.defaultAccount, of: .application, to: .specifier(account)) }
            if let folder { try await session.set(NotesTerms.accountDefaultFolder, of: account, to: .specifier(folder)) }
        }
    }

    func accountRecord(id: String) async throws -> AccountRecord {
        let target = Specifier.application.identified(NotesTerms.account, .text(id))
        let folder = try await identity(
            of: try await session.read(NotesTerms.accountDefaultFolder, of: target), what: "default folder of an account")
        return AccountRecord(
            id: id, name: try await text(NotesTerms.accountName, of: target),
            isUpgraded: try await flag(NotesTerms.accountUpgraded, of: target), defaultFolderID: folder?.id,
            defaultFolderName: folder?.name)
    }

    public func accounts(offset: Int, limit: Int) async throws -> Page<AccountRecord> {
        try await perform(writes: false) {
            let ids = try await identifiers(of: .application.every(NotesTerms.account), term: NotesTerms.accountID)
            var rows: [AccountRecord] = []
            for id in Self.slice(ids, offset: offset, limit: limit) { rows.append(try await accountRecord(id: id)) }
            return Page(total: ids.count, rows: rows)
        }
    }

    public func account(id: String) async throws -> AccountRecord {
        try await perform(writes: false) {
            _ = try await locate(NotesTerms.account, id: id, noun: "account")
            return try await accountRecord(id: id)
        }
    }

    func folderRecord(id: String) async throws -> FolderRecord {
        let target = Specifier.application.identified(NotesTerms.folder, .text(id))
        let name = try await text(NotesTerms.folderName, of: target)
        let shared = try await flag(NotesTerms.folderShared, of: target)
        let container = try required(
            try await identity(of: try await session.read(NotesTerms.folderContainer, of: target), what: "container of a folder"),
            what: "container of a folder")
        return FolderRecord(
            id: id, name: name, isShared: shared,
            container: ContainerRecord(id: container.id, name: container.name, kind: container.containerKind))
    }

    public func folders(inContainer containerID: String?, offset: Int, limit: Int) async throws -> Page<FolderRecord> {
        try await perform(writes: false) {
            let scope = try await owner(of: containerID).every(NotesTerms.folder)
            let ids = try await identifiers(of: scope, term: NotesTerms.folderID)
            var rows: [FolderRecord] = []
            var unreadable = 0
            var firstProblem: String?
            for id in Self.slice(ids, offset: offset, limit: limit) {
                do {
                    rows.append(try await folderRecord(id: id))
                } catch ToolError.readFailed(let property, let number, _) {
                    unreadable += 1
                    firstProblem = firstProblem ?? "reading '\(property)' failed with error \(number)"
                }
            }
            return Page(total: ids.count, rows: rows, unreadable: unreadable, firstProblem: firstProblem)
        }
    }

    public func folder(id: String) async throws -> FolderRecord {
        try await perform(writes: false) {
            _ = try await locate(NotesTerms.folder, id: id, noun: "folder")
            return try await folderRecord(id: id)
        }
    }

    public func createFolder(name: String, inContainer containerID: String?) async throws -> String {
        try await perform(writes: true) {
            let target = try await owner(of: containerID)
            let reply: EventValue
            do {
                reply = try await session.send(
                    NotesTerms.Commands.make.event(
                        [
                            ("new", .type(NotesTerms.folder)),
                            ("at", .insertion(position: NotesTerms.endOfContainer, of: target.every(NotesTerms.folder))),
                            ("with properties", .record([RecordField(NotesTerms.folderName.code, .text(name))])),
                        ], subject: target))
            } catch let failure as EventFailure where Self.isDuplicateFolderName(failure) {
                throw ToolError.folderNameTaken(name: name)
            }
            return try await made(reply, what: "folder")
        }
    }

    public func renameFolder(id: String, to name: String) async throws {
        try await perform(writes: true) {
            let target = try await locate(NotesTerms.folder, id: id, noun: "folder")
            do {
                try await session.set(NotesTerms.folderName, of: target, to: .text(name))
            } catch let failure as EventFailure where Self.isDuplicateFolderName(failure) {
                throw ToolError.folderNameTaken(name: name)
            }
        }
    }

    public func deleteFolder(id: String) async throws {
        try await perform(writes: true) {
            let target = try await locate(NotesTerms.folder, id: id, noun: "folder")
            try await session.send(NotesTerms.Commands.delete.event(direct: .specifier(target)))
        }
    }

    func noteRow(id: String, modified: Date??, containerNames: inout [String: String]) async throws -> NoteRow {
        let target = Specifier.application.identified(NotesTerms.note, .text(id))
        let name = try await text(NotesTerms.noteName, of: target)
        let created = try await date(NotesTerms.noteCreationDate, of: target)
        let modifiedAt: Date?
        if let modified { modifiedAt = modified } else { modifiedAt = try await date(NotesTerms.noteModificationDate, of: target) }
        let locked = try await flag(NotesTerms.notePasswordProtected, of: target)
        let shared = try await flag(NotesTerms.noteShared, of: target)
        let container = try await containerOfNote(target, names: &containerNames)
        return NoteRow(
            id: id, name: name, creationDate: created, modificationDate: modifiedAt, isPasswordProtected: locked,
            isShared: shared, containerID: container.id, containerName: container.name)
    }

    func containerOfNote(_ target: Specifier, names: inout [String: String]) async throws -> (id: String, name: String) {
        let reply = try await session.read(NotesTerms.noteContainer, of: target)
        guard case .specifier(let folder) = reply else {
            if reply.isMissing { throw ToolError.emptyIdentifier(what: "container of a note") }
            throw ToolError.unexpectedReply(property: "container of a note", found: reply.typeName)
        }
        let id = try await text(NotesTerms.folderID, of: folder)
        guard !id.isEmpty else { throw ToolError.emptyIdentifier(what: "id of the container of a note") }
        if let known = names[id] { return (id, known) }
        let name = try await text(NotesTerms.folderName, of: folder)
        names[id] = name
        return (id, name)
    }

    public func notes(
        inContainer containerID: String?, matching filter: NoteFilter, offset: Int, limit: Int
    ) async throws -> Page<NoteRow> {
        try await perform(writes: false) {
            let target = try await owner(of: containerID)
            let scope = filter.test.map { target.whose(NotesTerms.note, $0) } ?? target.every(NotesTerms.note)
            let matching = filter.test != nil
            let ids = try await identifiers(of: scope, term: NotesTerms.noteID, matching: matching)
            let dates = try await (matching
                ? session.matchingColumn(NotesTerms.noteModificationDate, of: scope)
                : session.column(NotesTerms.noteModificationDate, of: scope))
            guard dates.count == ids.count else { throw ToolError.changedWhileReading }
            let reading = Reading(NotesTerms.noteModificationDate)
            let modified = try dates.map { try reading.optionalDate($0) }
            let order = ids.indices.sorted { left, right in
                let leftDate = modified[left] ?? .distantPast
                let rightDate = modified[right] ?? .distantPast
                return leftDate == rightDate ? ids[left] < ids[right] : leftDate > rightDate
            }
            var names: [String: String] = [:]
            var rows: [NoteRow] = []
            for position in Self.slice(order, offset: offset, limit: limit) {
                rows.append(try await noteRow(id: ids[position], modified: .some(modified[position]), containerNames: &names))
            }
            return Page(total: ids.count, rows: rows)
        }
    }

    public func note(id: String, content: NoteContent) async throws -> NoteRecord {
        try await perform(writes: false) {
            _ = try await locate(NotesTerms.note, id: id, noun: "note")
            let target = Specifier.application.identified(NotesTerms.note, .text(id))
            var names: [String: String] = [:]
            let row = try await noteRow(id: id, modified: nil, containerNames: &names)
            guard !row.isPasswordProtected else {
                return NoteRecord(row: row, attachmentCount: nil, plaintext: nil, body: nil)
            }
            let attached = try await identifiers(of: target.every(NotesTerms.attachment), term: NotesTerms.attachmentID)
            var plaintext: String?
            var body: String?
            switch content {
            case .none: break
            case .plaintext: plaintext = try await text(NotesTerms.notePlaintext, of: target)
            case .html: body = try await text(NotesTerms.noteBody, of: target)
            }
            return NoteRecord(row: row, attachmentCount: Self.unique(attached).count, plaintext: plaintext, body: body)
        }
    }

    public func createNote(name: String?, body: String, inContainer containerID: String?) async throws -> String {
        try await perform(writes: true) {
            let target = try await owner(of: containerID)
            var properties = [RecordField(NotesTerms.noteBody.code, .text(body))]
            if let name { properties.append(RecordField(NotesTerms.noteName.code, .text(name))) }
            let reply = try await session.send(
                NotesTerms.Commands.make.event(
                    [
                        ("new", .type(NotesTerms.note)),
                        ("at", .insertion(position: NotesTerms.endOfContainer, of: target.every(NotesTerms.note))),
                        ("with properties", .record(properties)),
                    ], subject: target))
            return try await made(reply, what: "note")
        }
    }

    public func updateNote(id: String, name: String?, body: String?) async throws {
        try await perform(writes: true) {
            let target = try await locate(NotesTerms.note, id: id, noun: "note")
            if let body { try await session.set(NotesTerms.noteBody, of: target, to: .text(body)) }
            if let name { try await session.set(NotesTerms.noteName, of: target, to: .text(name)) }
        }
    }

    public func moveNote(id: String, toContainer containerID: String) async throws {
        try await perform(writes: true) {
            let target = try await locate(NotesTerms.note, id: id, noun: "note")
            let destination = try await locateContainer(containerID).target
            try await session.send(NotesTerms.Commands.move.event(direct: .specifier(target), [("to", .specifier(destination))]))
        }
    }

    public func deleteNote(id: String) async throws {
        try await perform(writes: true) {
            let target = try await locate(NotesTerms.note, id: id, noun: "note")
            try await session.send(NotesTerms.Commands.delete.event(direct: .specifier(target)))
        }
    }

    func attachmentRecord(_ target: Specifier, id: String) async throws -> AttachmentRecord {
        let note = try required(
            try await identity(
                of: try await session.read(NotesTerms.attachmentContainer, of: target), what: "note of an attachment"),
            what: "note of an attachment")
        return AttachmentRecord(
            id: id, name: try await optionalText(NotesTerms.attachmentName, of: target), noteID: note.id,
            noteName: note.name, contentIdentifier: try await optionalText(NotesTerms.attachmentContentIdentifier, of: target),
            creationDate: try await date(NotesTerms.attachmentCreationDate, of: target),
            modificationDate: try await date(NotesTerms.attachmentModificationDate, of: target),
            url: try await optionalText(NotesTerms.attachmentURL, of: target),
            isShared: try await flag(NotesTerms.attachmentShared, of: target))
    }

    public func attachments(ofNote id: String, offset: Int, limit: Int) async throws -> Page<AttachmentRecord> {
        try await perform(writes: false) {
            _ = try await locate(NotesTerms.note, id: id, noun: "note")
            let note = Specifier.application.identified(NotesTerms.note, .text(id))
            let ids = Self.unique(try await identifiers(of: note.every(NotesTerms.attachment), term: NotesTerms.attachmentID))
            var rows: [AttachmentRecord] = []
            for attachmentID in Self.slice(ids, offset: offset, limit: limit) {
                rows.append(
                    try await attachmentRecord(note.identified(NotesTerms.attachment, .text(attachmentID)), id: attachmentID))
            }
            return Page(total: ids.count, rows: rows)
        }
    }

    public func attachment(id: String) async throws -> AttachmentRecord {
        try await perform(writes: false) {
            _ = try await locate(NotesTerms.attachment, id: id, noun: "attachment")
            return try await attachmentRecord(.application.identified(NotesTerms.attachment, .text(id)), id: id)
        }
    }

    public func saveAttachment(id: String, toPath path: String) async throws {
        try await perform(writes: true) {
            let target = try await locate(NotesTerms.attachment, id: id, noun: "attachment")
            try await session.send(
                NotesTerms.Commands.save.event(
                    direct: .specifier(target),
                    [("in", .file(path)), ("as", .enumerated(NotesTerms.nativeFormat))]))
        }
    }

    public func createAttachment(inNote id: String, fromFileAtPath path: String) async throws -> String {
        try await perform(writes: true) {
            let note = try await locate(NotesTerms.note, id: id, noun: "note")
            let reply = try await session.send(
                NotesTerms.Commands.make.event(
                    [
                        ("new", .type(NotesTerms.attachment)),
                        ("at", .insertion(position: NotesTerms.endOfContainer, of: note.every(NotesTerms.attachment))),
                        ("with data", .file(path)),
                    ], subject: note))
            return try await made(reply, what: "attachment")
        }
    }

    public func deleteAttachment(id: String) async throws {
        try await perform(writes: true) {
            let held = try await locate(NotesTerms.attachment, id: id, noun: "attachment")
            let note = try required(
                try await identity(
                    of: try await session.read(NotesTerms.attachmentContainer, of: held), what: "note of an attachment"),
                what: "note of an attachment")
            let target = Specifier.application.identified(NotesTerms.note, .text(note.id))
                .identified(NotesTerms.attachment, .text(id))
            try await session.send(NotesTerms.Commands.delete.event(direct: .specifier(target)))
        }
    }

    public func show(kind: ShowKind, id: String, separately: Bool) async throws {
        try await perform(writes: true) {
            let code: Code
            switch kind {
            case .account: code = NotesTerms.account
            case .folder: code = NotesTerms.folder
            case .note: code = NotesTerms.note
            case .attachment: code = NotesTerms.attachment
            }
            let target = try await locate(code, id: id, noun: kind.rawValue)
            try await session.send(
                NotesTerms.Commands.show.event(direct: .specifier(target), [("separately", .boolean(separately))]))
        }
    }

    public func openNoteLocation(_ location: String) async throws {
        try await perform(writes: true) {
            _ = try await session.send(NotesTerms.Commands.openNoteLocation.event(direct: .text(location)))
        }
    }
}
