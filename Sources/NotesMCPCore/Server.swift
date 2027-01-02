import Foundation

public enum NotesMCPServer {

    public static let name = "apple-notes-mcp"
    public static let version = "3.1.0"

    public static func run(store: (any NoteStore)? = nil) async {
        let store = store ?? EventNoteStore()
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: NoteTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: NoteTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: FolderChoosing(tools, server: name), log: log)
    }
}
