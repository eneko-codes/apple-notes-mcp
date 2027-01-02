import Foundation

public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    func date(_ date: Date?) -> Value {
        guard let date else { return .null }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = calendar.timeZone
        return .string(formatter.string(from: date))
    }

    static func text(_ text: String?) -> Value { text.map(Value.string) ?? .null }

    static func clip(_ text: String, to width: Int) -> String {
        guard text.count > width else { return text }
        return String(text.prefix(width - 1)) + "…"
    }

    static func titleIsClipped(_ name: String) -> Bool { name.count > Configuration.titleWidth }

    static func container(_ container: ContainerRecord) -> Value {
        ["id": .string(container.id), "name": .string(container.name), "kind": .string(container.kind.rawValue)]
    }

    static func value(_ account: AccountRecord) -> Value {
        let folder: Value =
            account.defaultFolderID.map { ["id": .string($0), "name": .string(account.defaultFolderName ?? "")] } ?? .null
        return [
            "id": .string(account.id), "name": .string(account.name), "upgraded": .bool(account.isUpgraded),
            "default_folder": folder,
        ]
    }

    static func value(_ folder: FolderRecord) -> Value {
        [
            "id": .string(folder.id), "name": .string(folder.name), "shared": .bool(folder.isShared),
            "container": container(folder.container),
        ]
    }

    func value(_ row: NoteRow) -> Value {
        [
            "id": .string(row.id), "name": .string(Self.clip(row.name, to: Configuration.titleWidth)),
            "creation_date": date(row.creationDate), "modification_date": date(row.modificationDate),
            "password_protected": .bool(row.isPasswordProtected), "shared": .bool(row.isShared),
            "container": container(row),
        ]
    }

    private func container(_ row: NoteRow) -> Value {
        [
            "id": .string(row.containerID), "name": .string(Self.clip(row.containerName, to: Configuration.titleWidth)),
            "kind": "folder",
        ]
    }

    func value(_ attachment: AttachmentRecord) -> Value {
        [
            "id": .string(attachment.id), "name": .string(attachment.displayName),
            "container": ["id": .string(attachment.noteID), "name": .string(attachment.noteName), "kind": "note"],
            "content_identifier": Self.text(attachment.contentIdentifier),
            "creation_date": date(attachment.creationDate),
            "modification_date": date(attachment.modificationDate), "URL": Self.text(attachment.url),
            "shared": .bool(attachment.isShared),
        ]
    }

    func value(_ note: NoteRecord) -> Value {
        var fields: [String: Value] = [:]
        if case .object(let row) = value(note.row) { fields = row }
        fields["name"] = .string(note.row.name)
        fields["container"] = [
            "id": .string(note.row.containerID), "name": .string(note.row.containerName), "kind": "folder",
        ]
        fields["attachments"] = note.attachmentCount.map(Value.int) ?? .null
        return .object(fields)
    }

    func record(_ note: NoteRecord, text: String?, label: String, notices: [String]) -> String {
        var fields: [String: Value] = [:]
        if case .object(let described) = value(note) { fields = described }
        if let text {
            fields["text"] = .string(text)
            fields["showing"] = .string(label)
        } else {
            fields["locked"] = .string(
                "This note is password protected. Notes lists it but will not give its content to a script; the note is not empty.")
        }
        return ToolStandard.withNotices(notices, Self.json(.object(fields)))
    }

    func receipt(_ title: String, _ value: Value, notices: [String] = []) -> String {
        ToolStandard.withNotices(notices, Self.json(["done": .string(title), "result": value]))
    }

    func deleted(_ note: NoteRecord, textWidth: Int, done: String) -> String {
        let text = note.plaintext ?? ""
        let shown = String(text.prefix(textWidth))
        let notices = shown.count < text.count ? [Notice.cutForGood(limit: shown.count, total: text.count)] : []
        var fields: [String: Value] = [:]
        if case .object(let described) = value(note) { fields = described }
        fields["text"] = .string(shown)
        return ToolStandard.withNotices(
            notices, Self.json(["done": .string(done), "result": .object(fields)]))
    }

    func status(_ state: NotesAvailability, binaryPath: String, folders: ChosenFolders = .shared) -> String {
        let application: String
        let automation: String
        switch state {
        case .ready: (application, automation) = ("RUNNING", "PERMITTED")
        case .consentNotGranted: (application, automation) = ("RUNNING", "NOT REQUESTED YET")
        case .automationDenied: (application, automation) = ("RUNNING", "DENIED")
        case .notRunning: (application, automation) = ("NOT RUNNING", "unknown until Notes is running")
        case .notInstalled: (application, automation) = ("NOT INSTALLED", "unknown: there is no Notes to control")
        }
        var fields: [String: Value] = [
            "notes": .string(application), "automation": .string(automation),
            "binary": .string(binaryPath), "target": .string(SystemNotesConnection.bundleIdentifier),
            "time_limit_seconds": .int(Int(Configuration.callTimeout.components.seconds)),
            "default_max_characters": .int(Configuration.textLimit),
            "default_search_limit": .int(Configuration.searchLimit),
            "folders": .string(folders.summary + " notes_choose_folder lets the person choose one."),
        ]
        if state != .ready { fields["help"] = .string(ToolError.availabilityMessage(state)) }
        return Self.json(.object(fields))
    }
}
