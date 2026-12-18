import Foundation

public struct CommandTerm: Sendable {
    public let name: String
    public let eventClass: Code
    public let eventID: Code
    public let parameters: [String: Code]

    init(_ name: String, _ eventClass: Code, _ eventID: Code, parameters: [String: Code] = [:]) {
        self.name = name
        self.eventClass = eventClass
        self.eventID = eventID
        self.parameters = parameters
    }

    public func parameter(_ parameterName: String) -> Code {
        guard let code = parameters[parameterName] else {
            preconditionFailure("the command '\(name)' has no parameter '\(parameterName)'")
        }
        return code
    }

    public func event(
        direct: EventValue? = nil, _ fields: [(String, EventValue)] = [], subject: Specifier? = nil
    ) -> ScriptEvent {
        ScriptEvent(
            eventClass, eventID, direct: direct, fields.map { RecordField(parameter($0.0), $0.1) }, subject: subject)
    }
}

public struct PropertyTerm: Sendable {

    public enum Kind: Sendable, Equatable {
        case text
        case boolean
        case date
        case reference(String)
        case referenceList(String)
        case oneOf([String])
    }

    public let owner: String
    public let name: String
    public let code: Code
    public let kind: Kind
    public let writable: Bool

    init(_ owner: String, _ name: String, _ code: Code, _ kind: Kind, writable: Bool = false) {
        self.owner = owner
        self.name = name
        self.code = code
        self.kind = kind
        self.writable = writable
    }
}

public enum NotesTerms {

    static let application = Code("capp")
    static let account = Code("acct")
    static let folder = Code("cfol")
    static let folderSynonym = Code("asdr")
    static let note = Code("note")
    static let attachment = Code("atts")

    static let classes: [(name: String, code: Code)] = [
        ("application", application), ("account", account), ("folder", folder), ("note", note),
        ("attachment", attachment),
    ]

    static let elementTerms: [(owner: String, element: String)] = [
        ("application", "account"), ("application", "folder"), ("application", "note"),
        ("application", "attachment"), ("account", "folder"), ("account", "note"), ("folder", "folder"),
        ("folder", "note"), ("note", "attachment"),
    ]

    static let endOfContainer = Code("end ")
    static let nativeFormat = Code("item")

    enum Commands {
        static let get = CommandTerm("get", "core", "getd")
        static let set = CommandTerm("set", "core", "setd", parameters: ["to": "data"])
        static let delete = CommandTerm("delete", "core", "delo")
        static let make = CommandTerm(
            "make", "core", "crel",
            parameters: ["new": "kocl", "at": "insh", "with data": "data", "with properties": "prdt"])
        static let move = CommandTerm("move", "core", "move", parameters: ["to": "insh"])
        static let save = CommandTerm("save", "core", "save", parameters: ["in": "kfil", "as": "fltp"])
        static let show = CommandTerm("show", "note", "show", parameters: ["separately": "sepa"])
        static let openNoteLocation = CommandTerm("open note location", "note", "open")

        static let all = [get, set, delete, make, move, save, show, openNoteLocation]
    }

    static let defaultAccount = PropertyTerm("application", "default account", "dfac", .reference("account"), writable: true)
    static let selection = PropertyTerm("application", "selection", "seln", .referenceList("note"), writable: true)

    static let accountName = PropertyTerm("account", "name", "pnam", .text, writable: true)
    static let accountUpgraded = PropertyTerm("account", "upgraded", "upgr", .boolean)
    static let accountID = PropertyTerm("account", "id", "ID  ", .text)
    static let accountDefaultFolder = PropertyTerm("account", "default folder", "dfol", .reference("folder"), writable: true)

    static let folderName = PropertyTerm("folder", "name", "pnam", .text, writable: true)
    static let folderID = PropertyTerm("folder", "id", "ID  ", .text)
    static let folderShared = PropertyTerm("folder", "shared", "shrd", .boolean)
    static let folderContainer = PropertyTerm("folder", "container", "cntr", .oneOf(["account", "folder"]))

    static let noteName = PropertyTerm("note", "name", "pnam", .text, writable: true)
    static let noteID = PropertyTerm("note", "id", "ID  ", .text)
    static let noteContainer = PropertyTerm("note", "container", "cntr", .reference("folder"))
    static let noteBody = PropertyTerm("note", "body", "body", .text, writable: true)
    static let notePlaintext = PropertyTerm("note", "plaintext", "text", .text)
    static let noteCreationDate = PropertyTerm("note", "creation date", "ascd", .date)
    static let noteModificationDate = PropertyTerm("note", "modification date", "asmo", .date)
    static let notePasswordProtected = PropertyTerm("note", "password protected", "pwpr", .boolean)
    static let noteShared = PropertyTerm("note", "shared", "shrd", .boolean)

    static let attachmentName = PropertyTerm("attachment", "name", "pnam", .text)
    static let attachmentID = PropertyTerm("attachment", "id", "ID  ", .text)
    static let attachmentContainer = PropertyTerm("attachment", "container", "cntr", .reference("note"))
    static let attachmentContentIdentifier = PropertyTerm("attachment", "content identifier", "cid ", .text)
    static let attachmentCreationDate = PropertyTerm("attachment", "creation date", "ascd", .date)
    static let attachmentModificationDate = PropertyTerm("attachment", "modification date", "asmo", .date)
    static let attachmentURL = PropertyTerm("attachment", "URL", "URL ", .text)
    static let attachmentShared = PropertyTerm("attachment", "shared", "shrd", .boolean)

    static let propertyTerms: [PropertyTerm] = [
        defaultAccount, selection, accountName, accountUpgraded, accountID, accountDefaultFolder, folderName,
        folderID, folderShared, folderContainer, noteName, noteID, noteContainer, noteBody, notePlaintext,
        noteCreationDate, noteModificationDate, notePasswordProtected, noteShared, attachmentName, attachmentID,
        attachmentContainer, attachmentContentIdentifier, attachmentCreationDate, attachmentModificationDate,
        attachmentURL, attachmentShared,
    ]

    static func isAccount(_ kind: Code) -> Bool { kind == account }
}
