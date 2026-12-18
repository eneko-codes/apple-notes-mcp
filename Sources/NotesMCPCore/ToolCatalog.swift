import Foundation

public enum ToolCatalog {

    public static let statusName = "notes_status"
    public static let applicationName = "notes_get_application"
    public static let setDefaultName = "notes_set_default"
    public static let accountsName = "notes_list_accounts"
    public static let foldersName = "notes_list_folders"
    public static let createFolderName = "notes_create_folder"
    public static let updateFolderName = "notes_update_folder"
    public static let deleteFolderName = "notes_delete_folder"
    public static let searchName = "notes_search"
    public static let getName = "notes_get"
    public static let createName = "notes_create"
    public static let updateName = "notes_update"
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

    public static func all() -> [Tool] {
        [
            status, application, setDefault, accounts, folders, createFolder, updateFolder,
            deleteFolder, search, get, create, update, move, delete, attachments,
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
        integer("Maximum number of \(things) in one page.", range: range, default: def)
    }

    private static let offset = integer(
        "Number of rows to skip. A result that does not hold every row says, in its first lines, the offset to pass for the next page.",
        range: offsetRange, default: 0)

    private static func expectedName(_ kind: String) -> Value {
        let source =
            kind == "note"
            ? "as notes_get returns it: a listing cuts a name to \(Configuration.titleWidth) characters"
            : "as notes_list_folders returns it"
        return string(
            "The \(kind)'s present name, \(source). The call is refused and nothing is changed when the present name differs; letter case and surrounding spaces are ignored.")
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let additive = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)

    private static let changing = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let destructive = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    private static let dateHelp =
        "Accepts 2026-08-12 (whole day), 2026-08-12T09:00 (local time), or 2026-08-12T09:00:00+02:00 (explicit offset)."

    private static let noteID = string("The note's id, as notes_search returns it.")
    private static let folderID = string("The folder's id, as notes_list_folders returns it.")
    private static let attachmentID = string("The attachment's id, as notes_list_attachments returns it.")
    private static let confirm = boolean(
        "Must be true: the call is refused without it.", default: false)

    private static let bodyHelp =
        "The note's content as HTML, which is how Notes stores a body. Newlines in plain text are ignored: wrap each line in <div>…</div> or end it with <br>."

    private static let containerHelp =
        "The id of an account or a folder, as notes_list_accounts or notes_list_folders returns it."

    private static let dateNote =
        "creation_date and modification_date are ISO 8601 in this Mac's time zone."

    static let status = Tool(
        name: statusName,
        title: "Notes availability and settings",
        description: """
            Checks whether Notes is running and whether this server may control it, without sending Notes an Apple event.

            Returns notes (RUNNING, NOT RUNNING or NOT INSTALLED), automation (PERMITTED, DENIED, NOT REQUESTED YET or unknown), binary (this server's path), target (Notes' bundle identifier), time_limit_seconds (\(Configuration.callTimeout.components.seconds)), default_max_characters (\(Configuration.textLimit)), default_search_limit (\(Configuration.searchLimit)) and, when control is missing, help with what to enable and where.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "Notes application")

    static let application = Tool(
        name: applicationName,
        title: "Notes application state",
        description: """
            Reads what the person has selected in the Notes window, the names of the selected notes included, and the application's default account.

            Returns default_account (id and name, or null when Notes has none), total (how many notes are selected) and selection: a page of \(defaultSelectionLimit) selected notes in the order Notes gives them, each with id, name (cut to \(Configuration.titleWidth) characters) and password_protected.
            """,
        inputSchema: object(properties: [
            "limit": limit("selected notes", range: selectionLimitRange, default: defaultSelectionLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "Notes application")

    static let setDefault = Tool(
        name: setDefaultName,
        title: "Set the default account or folder",
        description: """
            Changes where Notes puts a note made without a location. With make_default_account=true the account becomes the default account of the application; with default_folder_id the folder becomes the default folder of the account named by account_id. Both are Notes settings that last until changed again.

            Returns done and result: default_account (the application's default account afterwards, id and name) and account (id, name, upgraded and default_folder with its id and name) as Notes holds them after the change.

            Refuses a call that asks for neither change, and a folder that does not belong to account_id, directly or inside another of its folders.
            """,
        inputSchema: object(
            properties: [
                "account_id": string("The account to change, as notes_list_accounts returns its id."),
                "make_default_account": boolean(
                    "Make this account the default account of the application.", default: false),
                "default_folder_id": string(
                    "A folder, as notes_list_folders returns its id, to become this account's default folder."),
            ], required: ["account_id"]),
        annotations: changing, effect: .update, on: "default account or folder")

    static let accounts = Tool(
        name: accountsName,
        title: "List Notes accounts",
        description: """
            Lists the Notes accounts, such as iCloud and On My Mac, which are separate stores.

            Returns total and accounts: \(defaultAccountLimit) accounts to a page, in the order Notes gives them, each with id, name, upgraded (whether the account was upgraded) and default_folder (id and name of the folder new notes go to, or null).
            """,
        inputSchema: object(properties: [
            "limit": limit("accounts", range: accountLimitRange, default: defaultAccountLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "account")

    static let folders = Tool(
        name: foldersName,
        title: "List folders",
        description: """
            Lists folders: with no container_id, the folders Notes returns for the application as a whole; with it, those directly inside that account or folder.

            Returns total and folders: \(defaultFolderLimit) folders to a page, in the order Notes gives them, each with id, name, shared and container (id, name and kind, account or folder).
            """,
        inputSchema: object(properties: [
            "container_id": string(containerHelp),
            "limit": limit("folders", range: folderLimitRange, default: defaultFolderLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "folder")

    static let createFolder = Tool(
        name: createFolderName,
        title: "Create a folder",
        description: """
            Adds a new, empty folder to an account or inside another folder. With no container_id Notes decides where it goes.

            Returns done and result: the new folder as Notes holds it, with id, name, shared and container (id, name and kind).

            Refuses a name that a folder there already has.
            """,
        inputSchema: object(
            properties: [
                "name": string("The folder's name."),
                "container_id": string(containerHelp),
            ], required: ["name"]),
        annotations: additive, effect: .create, on: "folder")

    static let updateFolder = Tool(
        name: updateFolderName,
        title: "Rename a folder",
        description: """
            Sets a folder's name. Nothing else about the folder or its notes changes. A folder cannot be moved from here: moving a folder by an Apple event damages the library.

            Returns done and result: the folder as Notes holds it afterwards, with id, name, shared and container (id, name and kind).

            Refuses a name that a folder in the same place already has.
            """,
        inputSchema: object(
            properties: ["id": folderID, "name": string("The new name.")],
            required: ["id", "name"]),
        annotations: changing, effect: .update, on: "folder")

    static let deleteFolder = Tool(
        name: deleteFolderName,
        title: "Delete a folder",
        description: """
            Deletes a folder, and with it the notes and folders it holds, password-protected notes included. This server cannot bring them back; whether Notes keeps a copy is Notes' own behaviour.

            Returns done and result: the folder as it was before it was deleted, with id, name, shared and container (id, name and kind).

            Refuses a call without confirm=true, and a call whose expected_name differs from the folder's present name.
            """,
        inputSchema: object(
            properties: ["id": folderID, "expected_name": expectedName("folder"), "confirm": confirm],
            required: ["id", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "folder")

    static let search = Tool(
        name: searchName,
        title: "Search notes",
        description: """
            Finds notes with a filter that Notes itself evaluates (a "whose" clause). container_id limits it to the notes directly in one account or folder; without it every note is searched. query matches a note whose name or plain text contains it; name_contains and plaintext_contains match one property each. The text of a password-protected note is never matched, only its name. Matching is Notes' own: it ignores case but not accents. from_date and to_date bound the date date_field names, both included; one alone runs to the end.

            Returns total and notes: \(Configuration.searchLimit) notes to a page, most recently modified first, then by id, each with id, name (cut to \(Configuration.titleWidth) characters), creation_date, modification_date, password_protected, shared and container (id, name cut to \(Configuration.titleWidth) characters, and kind folder). \(dateNote)
            """,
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
            "from_date": string("Earliest date, inclusive. \(dateHelp)"),
            "to_date": string("Latest date, inclusive: a whole day includes all of that day. \(dateHelp)"),
            "limit": limit("notes", range: searchLimitRange, default: Configuration.searchLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "note")

    static let get = Tool(
        name: getName,
        title: "Read one note",
        description: """
            Reads one note: all its properties, and its content as plain text, or as HTML with html=true, which is several times larger.

            Returns the note's id, name (whole), creation_date, modification_date, password_protected, shared, container (id, name and kind folder) and attachments (how many it holds), then text, a window of max_characters characters (\(Configuration.textLimit) by default) counted in the form asked for, and showing (what the text is and its whole length). A password-protected note has locked, a sentence saying so, in place of text, and attachments is null. \(dateNote)
            """,
        inputSchema: object(
            properties: [
                "id": noteID,
                "html": boolean("Return the note's HTML instead of its plain text.", default: false),
                "character_offset": integer(
                    "Number of characters of the note's text to skip. A result that does not hold all of it says, in its first lines, the value to pass for the rest.",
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
        description: """
            Adds a new note. With no container_id Notes puts it in its default folder. Notes normally takes the note's name from the first line of its body.

            Returns done and result: the new note as Notes holds it, with id, name, creation_date, modification_date, password_protected, shared, container (id, name and kind folder) and attachments. \(dateNote)
            """,
        inputSchema: object(
            properties: [
                "body": string(bodyHelp),
                "name": string("The note's name, when it should not come from the body."),
                "container_id": string(containerHelp),
            ],
            required: ["body"]),
        annotations: additive, effect: .create, on: "note")

    static let update = Tool(
        name: updateName,
        title: "Set a note's name or body",
        description: """
            Sets a note's body, its name, or both, setting the body first. A body replaces the whole content of the note, Notes offers no way to add to one, and the previous content cannot be brought back from here. A body given without a name also renames the note: Notes names it by the body's first line.

            Returns done and result: the note as Notes holds it afterwards, with id, name, creation_date, modification_date, password_protected, shared, container (id, name and kind folder) and attachments. \(dateNote)

            Refuses a password-protected note, a body without confirm=true and expected_name, and a call whose expected_name differs from the note's present name.
            """,
        inputSchema: object(
            properties: [
                "id": noteID,
                "body": string(
                    "The note's whole new content, as HTML. It REPLACES everything in the note: Notes offers no way to add to a note, so read it first and send the whole new body. Newlines in plain text are ignored: wrap each line in <div>…</div> or end it with <br>. Requires confirm=true and expected_name."),
                "name": string("The note's new name. Give the present name along with a body to keep it."),
                "expected_name": expectedName("note"),
                "confirm": boolean(
                    "Must be true when body is given: the call is refused without it.", default: false),
            ],
            required: ["id"], dependentRequired: ["body": ["confirm", "expected_name"]]),
        annotations: destructive, effect: .update, on: "note",
        unconfirmedBecause:
            "Setting only a name is an ordinary edit that shows at once in the note's title and can be set back; a body, which replaces the whole note, is refused without confirm=true and expected_name.")

    static let move = Tool(
        name: moveName,
        title: "Move a note",
        description: """
            Moves a note into another folder. Its content is untouched.

            Returns done and result: the note as Notes holds it afterwards, with id, name, creation_date, modification_date, password_protected, shared, container (id, name and kind folder) and attachments. \(dateNote)

            Refuses a password-protected note, an account as destination, and a call whose expected_name differs from the note's present name.
            """,
        inputSchema: object(
            properties: [
                "id": noteID, "container_id": string("The destination folder, as notes_list_folders returns its id."),
                "expected_name": expectedName("note"),
            ],
            required: ["id", "container_id", "expected_name"]),
        annotations: changing, effect: .update, on: "note")

    static let delete = Tool(
        name: deleteName,
        title: "Delete a note",
        description: """
            Deletes a note. This server cannot bring it back; whether Notes keeps a copy is Notes' own behaviour.

            Returns done and result: the note as it was, with id, name, creation_date, modification_date, password_protected, shared, container (id, name and kind folder), attachments and text (its first \(receiptTextWidth) characters of plain text). \(dateNote)

            Refuses a password-protected note, a call without confirm=true and a call whose expected_name differs from the note's present name.
            """,
        inputSchema: object(
            properties: ["id": noteID, "expected_name": expectedName("note"), "confirm": confirm],
            required: ["id", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "note")

    static let attachments = Tool(
        name: attachmentsName,
        title: "List a note's attachments",
        description: """
            Lists what is attached to one note.

            Returns total and attachments: \(defaultAttachmentLimit) attachments to a page, in the order Notes gives them, each with id, name (the file name; for an attachment without one its content_identifier, else unnamed attachment), container (the note's id, name and kind note), content_identifier, creation_date, modification_date, URL (for a link attachment, else null) and shared. \(dateNote)

            Refuses a password-protected note.
            """,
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
        description: """
            Asks Notes to write one attachment to a new file in ~/Downloads, under the attachment's own name with a number added when that name is taken, or at the path given in file. An existing file is never overwritten.

            Returns done and result: path (the file written) and attachment (id, name, container with the note's id and name, content_identifier, creation_date, modification_date, URL and shared). name is the file name; for an attachment without one it is the content_identifier, else unnamed attachment.

            Refuses a file outside ~/Downloads or that already exists, a folder that does not exist, and an attachment of a password-protected note.
            """,
        inputSchema: object(
            properties: [
                "id": attachmentID,
                "file": string(
                    "Path of the file to write, in ~/Downloads or a folder inside it. It must not exist. Left out, the attachment's own name in ~/Downloads, numbered when taken."),
            ],
            required: ["id"]),
        annotations: additive, effect: .create, on: "attachment file")

    static let createAttachment = Tool(
        name: createAttachmentName,
        title: "Attach a file to a note",
        description: """
            Asks Notes to attach a copy of a file in ~/Downloads to a note. The file itself is not changed. Notes shows the attachment twice in the note, with one id, and the text of the note holds two object characters for it.

            Returns done and result: the new attachment as Notes holds it, with id, name, container (the note's id and name), content_identifier, creation_date, modification_date, URL and shared.

            Refuses a file outside ~/Downloads or that cannot be read, and a password-protected note.
            """,
        inputSchema: object(
            properties: [
                "id": noteID,
                "file": string("Path of an existing file in ~/Downloads or a folder inside it."),
            ],
            required: ["id", "file"]),
        annotations: additive, effect: .create, on: "attachment")

    static let deleteAttachment = Tool(
        name: deleteAttachmentName,
        title: "Delete an attachment",
        description: """
            Removes one attachment from its note. This server cannot bring it back.

            Returns done and result: the attachment as it was, with id, name, container (the note's id and name), content_identifier, creation_date, modification_date, URL and shared.

            Refuses a call without confirm=true, a call whose expected_name differs from the attachment's present name, and an attachment of a password-protected note.
            """,
        inputSchema: object(
            properties: [
                "id": attachmentID,
                "expected_name": string(
                    "The attachment's present name, as notes_list_attachments returns it. The call is refused and nothing is changed when the present name differs; letter case and surrounding spaces are ignored."),
                "confirm": confirm,
            ],
            required: ["id", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "attachment")

    static let show = Tool(
        name: showName,
        title: "Show something in Notes",
        description: """
            Changes what the Notes window shows: selects an account, folder, note or attachment given by kind and id, or opens a note URL. With separately=true Notes may open it in a window of its own. Nothing is written to any note.

            Returns done and result: for kind and id, the object shown (kind, id, name and separately); for url, the url.
            """,
        inputSchema: object(properties: [
            "kind": .object([
                "type": .string("string"),
                "enum": .array(ShowKind.allCases.map { .string($0.rawValue) }),
                "description": .string("What kind of object id names. Required with id."),
            ]),
            "id": string("The id of the object to show, as notes_list_accounts, notes_list_folders, notes_search or notes_list_attachments returns it."),
            "url": string("A note URL to open instead, such as one copied from Notes. Do not pass kind or id with it."),
            "separately": boolean("Show it in a window of its own.", default: false),
        ]),
        annotations: changing, effect: .update, on: "Notes window")
}
