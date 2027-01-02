import Foundation
import Testing

@testable import NotesMCPCore

@Suite("Names of saved attachments")
struct AttachmentFileNameTests {

    @Test("A name that could leave the folder or hide, or that is too long, is made safe and keeps its extension")
    func safeNames() {
        #expect(AttachmentFileName.safe("a/b:c.png") == "a-b-c.png")
        #expect(AttachmentFileName.safe("..hidden") == "attachment..hidden")
        #expect(AttachmentFileName.safe("  ") == "attachment")
        let long = AttachmentFileName.safe(String(repeating: "n", count: 400) + ".png")
        #expect(long.utf8.count <= AttachmentFileName.longestBytes && long.hasSuffix(".png"))
    }

    @Test("A taken name gets a number before its extension")
    func numbering() {
        #expect(AttachmentFileName.numbered("map.png", 1) == "map.png")
        #expect(AttachmentFileName.numbered("map.png", 3) == "map 3.png")
        #expect(AttachmentFileName.numbered("notes", 2) == "notes 2")
    }

    @Test("The first free name is chosen, and a folder where every number is taken is refused")
    func firstFree() throws {
        let folder = URL(fileURLWithPath: "/Users/user/Downloads")
        let taken: Set = [folder.appendingPathComponent("a.txt").path, folder.appendingPathComponent("a 2.txt").path]
        #expect(try AttachmentFileName.freePath(for: "a.txt", in: folder) { taken.contains($0) } == folder.appendingPathComponent("a 3.txt").path)
        #expect(throws: ToolError.self) { try AttachmentFileName.freePath(for: "a.txt", in: folder) { _ in true } }
    }
}
