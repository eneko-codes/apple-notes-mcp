import Foundation

public enum NotesMCPServer {

    public static let name = "apple-notes-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Access to the macOS Notes app through Apple events, with the names of its scripting dictionary. Notes must be running: this server never launches it.

        Accounts, folders, notes and attachments are addressed by the id that a listing gives, shown beside the name a person knows. Deleting or moving needs expected_name, the present name, and deleting needs confirm=true. A body passed to notes_update replaces the whole note and needs both.

        Lists come in pages and a note in windows of \(Configuration.textLimit) characters; each result says in its first lines what it left out and what to pass for the rest. A call that has not finished after \(Configuration.callTimeout.components.seconds) seconds is abandoned; for a tool that writes, the change may still have been made.

        Password-protected notes are listed but locked: nothing reads or changes their content or attachments. Attachments are saved to and read from ~/Downloads only.
        """

    public static func run(store: (any NoteStore)? = nil) async {
        let store = store ?? EventNoteStore()
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: NoteTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: NoteTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
