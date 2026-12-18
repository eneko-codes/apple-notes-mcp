import Foundation

public enum NotesAvailability: Sendable, Equatable {
    case ready
    case notInstalled
    case notRunning
    case automationDenied
    case consentNotGranted

    public var blocksCalls: Bool {
        switch self {
        case .ready, .consentNotGranted: return false
        case .notInstalled, .notRunning, .automationDenied: return true
        }
    }
}

public struct Page<Row: Sendable & Equatable>: Sendable, Equatable {
    public let total: Int
    public let rows: [Row]
    public let unreadable: Int
    public let firstProblem: String?

    public init(total: Int, rows: [Row], unreadable: Int = 0, firstProblem: String? = nil) {
        self.total = total
        self.rows = rows
        self.unreadable = unreadable
        self.firstProblem = firstProblem
    }
}

public enum ContainerKind: String, Sendable, Equatable {
    case account
    case folder
}

public enum ShowKind: String, Sendable, Equatable, CaseIterable {
    case account
    case folder
    case note
    case attachment
}

public enum NoteContent: Sendable, Equatable {
    case none
    case plaintext
    case html
}

public struct ContainerRecord: Sendable, Equatable {
    public let id: String
    public let name: String
    public let kind: ContainerKind

    public init(id: String, name: String, kind: ContainerKind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

public struct AccountRecord: Sendable, Equatable {
    public let id: String
    public let name: String
    public let isUpgraded: Bool
    public let defaultFolderID: String?
    public let defaultFolderName: String?

    public init(id: String, name: String, isUpgraded: Bool, defaultFolderID: String?, defaultFolderName: String? = nil) {
        self.id = id
        self.name = name
        self.isUpgraded = isUpgraded
        self.defaultFolderID = defaultFolderID
        self.defaultFolderName = defaultFolderName
    }
}

public struct FolderRecord: Sendable, Equatable {
    public let id: String
    public let name: String
    public let isShared: Bool
    public let container: ContainerRecord

    public init(id: String, name: String, isShared: Bool, container: ContainerRecord) {
        self.id = id
        self.name = name
        self.isShared = isShared
        self.container = container
    }
}

public struct NoteRow: Sendable, Equatable {
    public let id: String
    public let name: String
    public let creationDate: Date?
    public let modificationDate: Date?
    public let isPasswordProtected: Bool
    public let isShared: Bool
    public let containerID: String
    public let containerName: String

    public init(
        id: String, name: String, creationDate: Date?, modificationDate: Date?, isPasswordProtected: Bool,
        isShared: Bool, containerID: String, containerName: String
    ) {
        self.id = id
        self.name = name
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.isPasswordProtected = isPasswordProtected
        self.isShared = isShared
        self.containerID = containerID
        self.containerName = containerName
    }
}

public struct NoteRecord: Sendable, Equatable {
    public let row: NoteRow
    public let attachmentCount: Int?
    public let plaintext: String?
    public let body: String?

    public init(row: NoteRow, attachmentCount: Int?, plaintext: String?, body: String?) {
        self.row = row
        self.attachmentCount = attachmentCount
        self.plaintext = plaintext
        self.body = body
    }
}

public struct AttachmentRecord: Sendable, Equatable {
    public let id: String
    public let name: String?
    public let noteID: String
    public let noteName: String
    public let contentIdentifier: String?
    public let creationDate: Date?
    public let modificationDate: Date?
    public let url: String?
    public let isShared: Bool

    public init(
        id: String, name: String?, noteID: String, noteName: String, contentIdentifier: String?,
        creationDate: Date?, modificationDate: Date?, url: String?, isShared: Bool
    ) {
        self.id = id
        self.name = name
        self.noteID = noteID
        self.noteName = noteName
        self.contentIdentifier = contentIdentifier
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.url = url
        self.isShared = isShared
    }

    public var displayName: String { name ?? contentIdentifier ?? "unnamed attachment" }
}

public struct SelectionRow: Sendable, Equatable {
    public let id: String
    public let name: String
    public let isPasswordProtected: Bool

    public init(id: String, name: String, isPasswordProtected: Bool) {
        self.id = id
        self.name = name
        self.isPasswordProtected = isPasswordProtected
    }
}

public struct ApplicationRecord: Sendable, Equatable {
    public let defaultAccountID: String?
    public let defaultAccountName: String?
    public let selection: Page<SelectionRow>

    public init(defaultAccountID: String?, defaultAccountName: String?, selection: Page<SelectionRow>) {
        self.defaultAccountID = defaultAccountID
        self.defaultAccountName = defaultAccountName
        self.selection = selection
    }
}

public enum NoteDateField: String, Sendable, Equatable, CaseIterable {
    case modificationDate = "modification_date"
    case creationDate = "creation_date"

    var term: PropertyTerm {
        switch self {
        case .modificationDate: return NotesTerms.noteModificationDate
        case .creationDate: return NotesTerms.noteCreationDate
        }
    }
}

public struct NoteFilter: Sendable, Equatable {
    public var query: String?
    public var nameContains: String?
    public var plaintextContains: String?
    public var isShared: Bool?
    public var isPasswordProtected: Bool?
    public var dateField: NoteDateField
    public var from: Date?
    public var to: Date?

    public init(
        query: String? = nil, nameContains: String? = nil, plaintextContains: String? = nil,
        isShared: Bool? = nil, isPasswordProtected: Bool? = nil,
        dateField: NoteDateField = .modificationDate, from: Date? = nil, to: Date? = nil
    ) {
        self.query = query
        self.nameContains = nameContains
        self.plaintextContains = plaintextContains
        self.isShared = isShared
        self.isPasswordProtected = isPasswordProtected
        self.dateField = dateField
        self.from = from
        self.to = to
    }

    public var test: Test? {
        var clauses: [Test] = []
        func contains(_ term: PropertyTerm, _ text: String) -> Test {
            .compare(property: term.code, comparison: .contains, value: .text(text))
        }
        func readable(_ text: String) -> Test {
            .allOf([
                .equals(property: NotesTerms.notePasswordProtected.code, value: .boolean(false)),
                contains(NotesTerms.notePlaintext, text),
            ])
        }
        if let query { clauses.append(.anyOf([contains(NotesTerms.noteName, query), readable(query)])) }
        if let nameContains { clauses.append(contains(NotesTerms.noteName, nameContains)) }
        if let plaintextContains { clauses.append(readable(plaintextContains)) }
        if let isShared {
            clauses.append(.equals(property: NotesTerms.noteShared.code, value: .boolean(isShared)))
        }
        if let isPasswordProtected {
            clauses.append(
                .equals(property: NotesTerms.notePasswordProtected.code, value: .boolean(isPasswordProtected)))
        }
        if let from {
            clauses.append(.compare(property: dateField.term.code, comparison: .atLeast, value: .date(from)))
        }
        if let to {
            clauses.append(.compare(property: dateField.term.code, comparison: .atMost, value: .date(to)))
        }
        switch clauses.count {
        case 0: return nil
        case 1: return clauses[0]
        default: return .allOf(clauses)
        }
    }
}
