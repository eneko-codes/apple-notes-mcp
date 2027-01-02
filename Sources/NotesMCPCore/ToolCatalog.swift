import Foundation

public enum ToolCatalog {

    public static let statusName = "notes_status"
    public static let applicationName = "notes_get_application"
    public static let setDefaultName = "notes_set_default"
    public static let accountsName = "notes_list_accounts"
    public static let foldersName = "notes_list_folders"
    public static let createFolderName = "notes_create_folder"
    public static let renameFolderName = "notes_rename_folder"
    public static let deleteFolderName = "notes_delete_folder"
    public static let searchName = "notes_search"
    public static let getName = "notes_get"
    public static let createName = "notes_create"
    public static let renameName = "notes_rename"
    public static let replaceBodyName = "notes_replace_body"
    public static let moveName = "notes_move"
    public static let deleteName = "notes_delete"
    public static let attachmentsName = "notes_list_attachments"
    public static let saveAttachmentName = "notes_save_attachment"
    public static let createAttachmentName = "notes_create_attachment"
    public static let deleteAttachmentName = "notes_delete_attachment"
    public static let showName = "notes_show"

    public static let offsetRange = 0...10_000_000
    public static let accountLimitRange = 1...50
    public static let defaultAccountLimit = 25
    public static let folderLimitRange = 1...100
    public static let defaultFolderLimit = 50
    public static let searchLimitRange = 1...50
    public static let attachmentLimitRange = 1...50
    public static let defaultAttachmentLimit = 20
    public static let selectionLimitRange = 1...50
    public static let defaultSelectionLimit = 25

    public static let maxCharactersRange = 1...(ToolStandard.longestResult * 3 / 4)

    public static let receiptTextWidth = ToolStandard.usualPage

    static let redirects: [String: [String: String]] = [
        replaceBodyName: ["name": renameName],
        renameName: ["body": replaceBodyName],
    ]

    public static func all() -> [Tool] {
        [
            ChosenFolders.tool(prefix: "notes"),
            status, application, setDefault, accounts, folders, createFolder, renameFolder,
            deleteFolder, search, get, create, rename, replaceBody, move, delete, attachments,
            saveAttachment, createAttachment, deleteAttachment, show,
        ]
    }

    private static func object(
        properties: [String: Value], required: [String] = [], dependentRequired: [String: [String]] = [:]
    ) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        if !dependentRequired.isEmpty {
            schema["dependentRequired"] = .object(dependentRequired.mapValues { .array($0.map { .string($0) }) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func boolean(_ description: String, default def: Bool? = nil) -> Value {
        var schema: [String: Value] = ["type": .string("boolean"), "description": .string(description)]
        if let def { schema["default"] = .bool(def) }
        return .object(schema)
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int) -> Value {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(def),
        ])
    }

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer("Most \(things) to return.", range: range, default: def)
    }

    private static let offset = integer(
        "Number of rows to skip.",
        range: offsetRange, default: 0)

    private static func expectedName(_ kind: String) -> Value {
        string("The \(kind)'s present name, whole.")
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let additive = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)

    private static let changing = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let destructive = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    private static let noteID = string("The note's id.")
    private static let folderID = string("The folder's id.")
    private static let attachmentID = string("The attachment's id.")
    private static let confirm = boolean(
        "Acknowledges the act.", default: false)

    private static let bodyHelp =
        "The note's content as HTML, each line in a <div>."

    private static let containerHelp =
        "The id of an account or a folder."

    static let status = Tool(
        name: statusName,
        title: "Notes availability and settings",
        description: "Check whether Notes is running, whether this server may control it, and the chosen folders.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "Notes application")

    static let application = Tool(
        name: applicationName,
        title: "Notes application state",
        description: "Read the notes selected in the Notes window and the application's default account.",
        inputSchema: object(properties: [
            "limit": limit("selected notes", range: selectionLimitRange, default: defaultSelectionLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "Notes application")

    static let setDefault = Tool(
        name: setDefaultName,
        title: "Set the default account or folder",
        description: "Set the default account of Notes, or the default folder of an account.",
        inputSchema: object(
            properties: [
                "account_id": string("The account to change."),
                "make_default_account": boolean(
                    "Make this the account that receives new notes.", default: false),
                "default_folder_id": string(
                    "The folder that receives new notes made in this account."),
            ], required: ["account_id"]),
        annotations: changing, effect: .update, on: "default account or folder")

    static let accounts = Tool(
        name: accountsName,
        title: "List Notes accounts",
        description: "List the Notes accounts.",
        inputSchema: object(properties: [
            "limit": limit("accounts", range: accountLimitRange, default: defaultAccountLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "account")

    static let folders = Tool(
        name: foldersName,
        title: "List folders",
        description: "List the folders of Notes, or those directly inside an account or folder.",
        inputSchema: object(properties: [
            "container_id": string(containerHelp),
            "limit": limit("folders", range: folderLimitRange, default: defaultFolderLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "folder")

    static let createFolder = Tool(
        name: createFolderName,
        title: "Create a folder",
        description: "Create an empty folder in an account or inside another folder.",
        inputSchema: object(
            properties: [
                "name": string("The folder's name."),
                "container_id": string(containerHelp),
            ], required: ["name"]),
        annotations: additive, effect: .create, on: "folder")

    static let renameFolder = Tool(
        name: renameFolderName,
        title: "Rename a folder",
        description: "Rename a folder.",
        inputSchema: object(
            properties: [
                "id": folderID, "name": string("The new name."), "expected_name": expectedName("folder"),
            ],
            required: ["id", "name", "expected_name"]),
        annotations: changing, effect: .update, on: "folder")

    static let deleteFolder = Tool(
        name: deleteFolderName,
        title: "Delete a folder",
        description: "Delete a folder together with the notes and folders it holds.",
        inputSchema: object(
            properties: ["id": folderID, "expected_name": expectedName("folder"), "confirm": confirm],
            required: ["id", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "folder")

    static let search = Tool(
        name: searchName,
        title: "Search notes",
        description: "Search notes by name, text, sharing, protection or date, in all of Notes or in one account or folder.",
        inputSchema: object(properties: [
            "container_id": string(containerHelp),
            "query": string("Text that a note's name or plain text contains."),
            "name_contains": string("Text that a note's name contains."),
            "plaintext_contains": string("Text that a note's plain text contains."),
            "shared": boolean("Only notes that are (true) or are not (false) shared."),
            "password_protected": boolean("Only notes that are (true) or are not (false) password protected."),
            "date_field": .object([
                "type": .string("string"),
                "enum": .array(NoteDateField.allCases.map { .string($0.rawValue) }),
                "default": .string(NoteDateField.modificationDate.rawValue),
                "description": .string("Which date from_date and to_date apply to."),
            ]),
            "from_date": string("Earliest date, inclusive, such as 2026-08-12 or 2026-08-12T09:00."),
            "to_date": string("Latest date, inclusive, such as 2026-08-12 or 2026-08-12T09:00."),
            "limit": limit("notes", range: searchLimitRange, default: Configuration.searchLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "note")

    static let get = Tool(
        name: getName,
        title: "Read one note",
        description: "Read one note's properties and its text, or its HTML.",
        inputSchema: object(
            properties: [
                "id": noteID,
                "html": boolean("Return the note's HTML instead of its plain text.", default: false),
                "character_offset": integer(
                    "Number of characters of the note's text to skip.",
                    range: offsetRange, default: 0),
                "max_characters": integer(
                    "The most characters of the note's text to return.",
                    range: maxCharactersRange, default: Configuration.textLimit),
            ],
            required: ["id"]),
        annotations: readOnly, effect: .read, on: "note")

    static let create = Tool(
        name: createName,
        title: "Create a note",
        description: "Create a note from an HTML body, in a folder.",
        inputSchema: object(
            properties: [
                "body": string(bodyHelp),
                "name": string("The note's name, instead of the body's first line."),
                "container_id": string(containerHelp),
            ],
            required: ["body"]),
        annotations: additive, effect: .create, on: "note")

    static let rename = Tool(
        name: renameName,
        title: "Rename a note",
        description: "Rename a note.",
        inputSchema: object(
            properties: [
                "id": noteID, "name": string("The note's new name."), "expected_name": expectedName("note"),
            ],
            required: ["id", "name", "expected_name"]),
        annotations: changing, effect: .update, on: "note")

    static let replaceBody = Tool(
        name: replaceBodyName,
        title: "Replace a note's body",
        description: "Replace the whole content of a note with a new HTML body.",
        inputSchema: object(
            properties: [
                "id": noteID,
                "body": string("The note's whole new content as HTML, each line in a <div>."),
                "expected_name": expectedName("note"),
                "confirm": confirm,
            ],
            required: ["id", "body", "expected_name", "confirm"]),
        annotations: destructive, effect: .update, on: "note")

    static let move = Tool(
        name: moveName,
        title: "Move a note",
        description: "Move a note to another folder.",
        inputSchema: object(
            properties: [
                "id": noteID, "container_id": string("The destination folder's id."),
                "expected_name": expectedName("note"),
            ],
            required: ["id", "container_id", "expected_name"]),
        annotations: changing, effect: .update, on: "note")

    static let delete = Tool(
        name: deleteName,
        title: "Delete a note",
        description: "Delete a note.",
        inputSchema: object(
            properties: ["id": noteID, "expected_name": expectedName("note"), "confirm": confirm],
            required: ["id", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "note")

    static let attachments = Tool(
        name: attachmentsName,
        title: "List a note's attachments",
        description: "List the attachments of a note.",
        inputSchema: object(
            properties: [
                "id": noteID,
                "limit": limit("attachments", range: attachmentLimitRange, default: defaultAttachmentLimit),
                "offset": offset,
            ],
            required: ["id"]),
        annotations: readOnly, effect: .read, on: "attachment")

    static let saveAttachment = Tool(
        name: saveAttachmentName,
        title: "Save an attachment to a file",
        description: "Save an attachment of a note to a new file.",
        inputSchema: object(
            properties: [
                "id": attachmentID,
                "file": string(
                    "Path of the new file, in a chosen folder; omitted, it goes into the folder chosen last."),
            ],
            required: ["id"]),
        annotations: additive, effect: .create, on: "attachment file")

    static let createAttachment = Tool(
        name: createAttachmentName,
        title: "Attach a file to a note",
        description: "Attach a copy of a file to a note.",
        inputSchema: object(
            properties: [
                "id": noteID,
                "file": string("Path of the file, in a chosen folder."),
            ],
            required: ["id", "file"]),
        annotations: additive, effect: .create, on: "attachment")

    static let deleteAttachment = Tool(
        name: deleteAttachmentName,
        title: "Delete an attachment",
        description: "Delete an attachment from its note.",
        inputSchema: object(
            properties: [
                "id": attachmentID,
                "expected_name": string(
                    "The attachment's present name, whole."),
                "confirm": confirm,
            ],
            required: ["id", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "attachment")

    static let show = Tool(
        name: showName,
        title: "Show something in Notes",
        description: "Show an account, folder, note or attachment, or open a note URL, in the Notes window.",
        inputSchema: object(properties: [
            "kind": .object([
                "type": .string("string"),
                "enum": .array(ShowKind.allCases.map { .string($0.rawValue) }),
                "description": .string("What kind of object id names."),
            ]),
            "id": string("The id of the object to show."),
            "url": string("A note URL to open instead of an object."),
            "separately": boolean("Show it on its own.", default: false),
        ]),
        annotations: changing, effect: .update, on: "Notes window")
}
