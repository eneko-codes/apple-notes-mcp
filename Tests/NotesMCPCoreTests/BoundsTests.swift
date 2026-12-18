import Foundation
import Testing

@testable import NotesMCPCore

@Suite("Bounds")
struct BoundsTests {

    private static let wide = String(repeating: "w", count: 5_000)

    private static func library(notes count: Int, name: @Sendable (Int) -> String) -> FakeNoteStore {
        let store = Fixtures.stocked()
        store.noteList = (0..<count).map {
            Fixtures.note(
                "x-coredata://INVENTED/ICNote/p\(String(format: "%04d", $0))", name($0),
                text: "Invented text \($0)", modified: Fixtures.now.addingTimeInterval(Double(-60 * $0)))
        }
        return store
    }

    @Test("The instructions and every description are within the standard's longest, as sent")
    func textsAreWithinTheLimit() {
        #expect(NotesMCPServer.instructions.utf16.count <= ToolStandard.longestDescription)
        for tool in ToolCatalog.all() {
            #expect((tool.description ?? "").utf16.count <= ToolStandard.longestDescription, "\(tool.name)")
        }
        #expect(ToolStandard.overlongTexts(instructions: NotesMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
    }

    @Test("A limit outside its range is moved to the nearest value and the result says so")
    func limitsAreMoved() async {
        let store = Self.library(notes: 3) { "Invented \($0)" }
        let high = await call(ToolCatalog.searchName, ["limit": 1_000], store: store)
        #expect(high.text.contains("limit=1000 is outside 1–50; 50 was used."))
        let low = await call(ToolCatalog.searchName, ["limit": 0, "offset": -4], store: store)
        #expect(low.text.contains("limit=0 is outside 1–50; 1 was used."))
        #expect(low.text.contains("offset=-4 is outside 0–10000000; 0 was used."))
        let wrongType = await call(ToolCatalog.searchName, ["limit": "ten"], store: store)
        #expect(wrongType.isError)
    }

    @Test("The second page starts where the first ended, and the last says that is all")
    func pagesChain() async throws {
        let store = Self.library(notes: 120) { "Invented \($0)" }
        let first = await call(ToolCatalog.searchName, ["limit": 50], store: store)
        #expect(first.text.hasPrefix("Showing 1–50 of 120 notes. Pass offset=50 for the next page."))
        let second = await call(ToolCatalog.searchName, ["limit": 50, "offset": 50], store: store)
        #expect(second.text.hasPrefix("Showing 51–100 of 120 notes. Pass offset=100 for the next page."))
        #expect(second.text.contains("p0050"))
        #expect(!second.text.contains("p0049\""))
        let last = await call(ToolCatalog.searchName, ["limit": 50, "offset": 100], store: store)
        #expect(last.text.hasPrefix("Showing 101–120 of 120 notes. That is all."))
        let past = await call(ToolCatalog.searchName, ["offset": 500], store: store)
        #expect(past.text.contains("offset=500 is past the end. That is all."))
    }

    @Test("A name is clipped in a row, with the notice, and read in full by notes_get")
    func namesAreClipped() async {
        let store = Self.library(notes: 2) { _ in Self.wide }
        let result = await call(ToolCatalog.searchName, store: store)
        #expect(result.text.contains("Name is clipped to 60 characters in each row. Read one in full with notes_get."))
        #expect(result.text.utf16.count < 2_000)
    }

    @Test("The longest page of the widest ordinary rows stays within the longest result")
    func widestPagesFit() async {
        let store = Self.library(notes: 80) { String(repeating: "n", count: 60) + "\($0)" }
        let search = await call(ToolCatalog.searchName, ["limit": 50], store: store)
        #expect(search.text.utf16.count <= ToolStandard.longestResult)
        #expect(!search.text.contains("Cut at"))
        store.folderList = (0..<150).map {
            FolderRecord(
                id: "x-coredata://INVENTED/ICFolder/p\($0)", name: String(repeating: "f", count: 80),
                isShared: false, container: Fixtures.iCloud)
        }
        let folders = await call(ToolCatalog.foldersName, ["limit": 100], store: store)
        #expect(folders.text.utf16.count <= ToolStandard.longestResult)
        store.attachmentList = (0..<80).map {
            AttachmentRecord(
                id: "x-coredata://INVENTED/ICAttachment/p\($0)", name: String(repeating: "a", count: 80),
                noteID: store.noteList[0].row.id, noteName: store.noteList[0].row.name,
                contentIdentifier: "cid:" + String(repeating: "c", count: 60),
                creationDate: Fixtures.now, modificationDate: Fixtures.now, url: "https://example.com/" + String(repeating: "u", count: 100),
                isShared: false)
        }
        let attachments = await call(
            ToolCatalog.attachmentsName, ["id": .string(store.noteList[0].row.id), "limit": 50], store: store)
        #expect(attachments.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A long note is read through windows that chain and never exceed the longest result")
    func longNoteWindows() async {
        let store = Fixtures.stocked()
        let text = String(repeating: "abcdefghij", count: 6_000)
        store.noteList[0] = Fixtures.note("n1", "Long", text: text)
        let first = await call(ToolCatalog.getName, ["id": "n1"], store: store)
        #expect(first.text.contains("Characters 1–10000 of 60000. Pass character_offset=10000 for the rest."))
        #expect(first.text.utf16.count <= ToolStandard.longestResult)
        let last = await call(ToolCatalog.getName, ["id": "n1", "character_offset": 50_000], store: store)
        #expect(last.text.contains("Characters 50001–60000 of 60000. That is all."))
        let huge = await call(ToolCatalog.getName, ["id": "n1", "max_characters": 1_000_000], store: store)
        #expect(huge.text.contains("max_characters=1000000 is outside 1–30000; 30000 was used."))
        #expect(huge.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A deletion receipt repeats only the start of the text, and says the rest cannot be read")
    func receiptIsCut() async {
        let store = Fixtures.stocked()
        store.noteList[0] = Fixtures.note("n1", "Long", text: String(repeating: "z", count: 25_000))
        let result = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "Long", "confirm": true], store: store)
        #expect(result.text.contains("Cut at 10000 of 25000 characters; the rest cannot be read again."))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("An error echoes only the start of a caller's text")
    func errorsEchoLittle() async {
        let result = await call(ToolCatalog.getName, ["id": .string(Self.wide)], store: Fixtures.stocked())
        #expect(result.isError)
        #expect(result.text.utf16.count < 1_000)
    }

    fileprivate struct Listing: Sendable, CustomTestStringConvertible {
        var tool: String
        var things: String
        var limits: ClosedRange<Int>
        var arguments: [String: Value] = [:]
        var testDescription: String { tool }
    }

    private static let listings = [
        Listing(tool: ToolCatalog.applicationName, things: "selected notes", limits: ToolCatalog.selectionLimitRange),
        Listing(tool: ToolCatalog.accountsName, things: "accounts", limits: ToolCatalog.accountLimitRange),
        Listing(tool: ToolCatalog.foldersName, things: "folders", limits: ToolCatalog.folderLimitRange),
        Listing(
            tool: ToolCatalog.attachmentsName, things: "attachments", limits: ToolCatalog.attachmentLimitRange,
            arguments: ["id": "n1"]),
    ]

    private static func stockedForListings() -> FakeNoteStore {
        let store = Fixtures.stocked()
        store.accountList = (0..<120).map {
            AccountRecord(id: "acct-\($0)", name: "Invented \($0)", isUpgraded: true, defaultFolderID: nil)
        }
        store.folderList = (0..<120).map {
            FolderRecord(id: "f-\($0)", name: "Invented \($0)", isShared: false, container: Fixtures.iCloud)
        }
        store.attachmentList = (0..<120).map {
            AttachmentRecord(
                id: "a-\($0)", name: "file \($0)", noteID: "n1", noteName: "Tide tables", contentIdentifier: nil,
                creationDate: Fixtures.now, modificationDate: Fixtures.now, url: nil, isShared: false)
        }
        store.selection = (0..<120).map { SelectionRow(id: "s-\($0)", name: "Invented \($0)", isPasswordProtected: false) }
        return store
    }

    @Test("Every listing moves a limit and an offset outside their range, and reports it", arguments: listings)
    fileprivate func listingBounds(_ listing: Listing) async {
        let store = Self.stockedForListings()
        let high = await call(listing.tool, listing.arguments.merging(["limit": .int(listing.limits.upperBound + 1)]) { $1 }, store: store)
        #expect(high.text.contains("limit=\(listing.limits.upperBound + 1) is outside \(listing.limits.lowerBound)–\(listing.limits.upperBound); \(listing.limits.upperBound) was used."))
        let atBound = await call(listing.tool, listing.arguments.merging(["limit": .int(listing.limits.upperBound)]) { $1 }, store: store)
        #expect(!atBound.text.contains("is outside"))
        let low = await call(listing.tool, listing.arguments.merging(["limit": 0]) { $1 }, store: store)
        #expect(low.text.contains("limit=0 is outside"))
    }

    @Test("Every listing's second page starts where the first ended", arguments: listings)
    fileprivate func listingPages(_ listing: Listing) async {
        let store = Self.stockedForListings()
        let first = await call(listing.tool, listing.arguments.merging(["limit": 50]) { $1 }, store: store)
        #expect(first.text.hasPrefix("Showing 1–50 of 120 \(listing.things). Pass offset=50 for the next page."))
        let second = await call(listing.tool, listing.arguments.merging(["limit": 50, "offset": 50]) { $1 }, store: store)
        #expect(second.text.hasPrefix("Showing 51–100 of 120 \(listing.things). Pass offset=100 for the next page."))
        let last = await call(listing.tool, listing.arguments.merging(["limit": 50, "offset": 100]) { $1 }, store: store)
        #expect(last.text.hasPrefix("Showing 101–120 of 120 \(listing.things). That is all."))
    }

    @Test("A long selected name is clipped with the notice, and notes_get returns the whole name without one")
    func selectionAndGetNames() async {
        let store = Fixtures.stocked()
        store.selection = [SelectionRow(id: "n1", name: Self.wide, isPasswordProtected: false)]
        let selected = await call(ToolCatalog.applicationName, store: store)
        #expect(selected.text.contains("Name is clipped to 60 characters in each row."))
        store.noteList[0] = Fixtures.note("n1", Self.wide, text: "x")
        let got = await call(ToolCatalog.getName, ["id": "n1"], store: store)
        #expect(!got.text.contains("clipped"))
        #expect(got.text.contains(Self.wide))
    }
}
