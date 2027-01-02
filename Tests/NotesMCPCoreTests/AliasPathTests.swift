import Foundation
import Testing

@testable import NotesMCPCore

@Suite("A Finder alias given as a path")
struct AliasPathTests {
    private let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        for folder in ["Chosen", "Elsewhere"] {
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    private func alias(_ name: String, of original: String) throws {
        try Data("invented".utf8).write(to: home.appendingPathComponent(original))
        let data = try home.appendingPathComponent(original).bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: home.appendingPathComponent(name))
    }

    private func attaching(_ name: String, to store: FakeNoteStore) async -> ToolOutput {
        let tools = NoteTools(store: store, folders: ChosenFolders(paths: [home.appendingPathComponent("Chosen").resolvingSymlinksInPath().path], canWrite: true))
        return await tools.handle(
            ToolCall(
                name: "notes_create_attachment",
                arguments: ["id": "n1", "file": .string(home.appendingPathComponent(name).path)]))
    }

    @Test("An alias is followed to its original, and the result says so")
    func followsToTheOriginal() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try alias("Chosen/Map alias", of: "Chosen/Map.png")
        let store = Fixtures.stocked()
        let output = await attaching("Chosen/Map alias", to: store)
        #expect(!output.isError && output.text.contains("is a Finder alias of"), "\(output.text)")
        #expect(store.attachmentList.last?.name == "Map.png", "\(store.attachmentList)")
    }

    @Test("An original outside the chosen folders is refused without its path")
    func refusesAnOriginalOutside() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try alias("Chosen/Map alias", of: "Elsewhere/Hidden.png")
        let store = Fixtures.stocked()
        let output = await attaching("Chosen/Map alias", to: store)
        #expect(output.isError && output.text.contains("this server cannot read"), "\(output.text)")
        #expect(!output.text.contains("Elsewhere") && !output.text.contains("Hidden"))
        #expect(!store.calls.contains("createAttachment"))
    }
}
