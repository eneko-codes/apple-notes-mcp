import Foundation
import Testing

@testable import NotesMCPCore

@Suite("Names in Downloads")
struct DownloadsTests {

    @Test("A name that could leave the folder or hide, or that is too long, is made safe and keeps its extension")
    func safeNames() {
        #expect(DownloadsName.safe("a/b:c.png") == "a-b-c.png")
        #expect(DownloadsName.safe("..hidden") == "attachment..hidden")
        #expect(DownloadsName.safe("  ") == "attachment")
        let long = DownloadsName.safe(String(repeating: "n", count: 400) + ".png")
        #expect(long.utf8.count <= DownloadsName.longestBytes && long.hasSuffix(".png"))
    }

    @Test("A taken name gets a number before its extension")
    func numbering() {
        #expect(DownloadsName.numbered("map.png", 1) == "map.png")
        #expect(DownloadsName.numbered("map.png", 3) == "map 3.png")
        #expect(DownloadsName.numbered("notes", 2) == "notes 2")
    }

    @Test("The first free name is chosen, and a folder where every number is taken is refused")
    func firstFree() throws {
        let folder = URL(fileURLWithPath: "/Users/user/Downloads")
        let taken: Set = [folder.appendingPathComponent("a.txt").path, folder.appendingPathComponent("a 2.txt").path]
        #expect(try DownloadsName.freePath(for: "a.txt", in: folder) { taken.contains($0) } == folder.appendingPathComponent("a 3.txt").path)
        #expect(throws: ToolError.self) { try DownloadsName.freePath(for: "a.txt", in: folder) { _ in true } }
    }
}
