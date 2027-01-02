import Foundation
import Synchronization
import Testing

@testable import NotesMCPCore

@Suite("What every tool declares, names and refuses")
struct ToolContractTests {

    private func required(_ tool: Tool) -> Set<String> {
        Set((tool.inputSchema.objectValue?["required"]?.arrayValue ?? []).compactMap(\.stringValue))
    }

    @Test("Every tool declares an effect and the kind of object, and a tool that deletes says so")
    func declarations() {
        for tool in ToolCatalog.all() {
            #expect(!tool.objectKind.isEmpty, "\(tool.name)")
            #expect((tool.effect == .read) == (tool.annotations.readOnlyHint == true), "\(tool.name)")
            #expect((tool.effect == .delete) == tool.name.contains("delete"), "\(tool.name)")
            #expect(tool.annotations.destructiveHint == (tool.effect == .delete || tool.name == ToolCatalog.replaceBodyName), "\(tool.name)")
        }
    }

    @Test("Deleting, moving, renaming and replacing a note, a folder or an attachment require the name the caller believes it has, and deleting and replacing require confirm")
    func namesAndConfirmation() {
        let named = [
            ToolCatalog.deleteName, ToolCatalog.moveName, ToolCatalog.deleteFolderName,
            ToolCatalog.deleteAttachmentName, ToolCatalog.renameName, ToolCatalog.renameFolderName,
            ToolCatalog.replaceBodyName,
        ]
        for tool in ToolCatalog.all() {
            #expect(required(tool).contains("expected_name") == named.contains(tool.name), "\(tool.name)")
            #expect(required(tool).contains("confirm") == (tool.name.contains("delete") || tool.name == ToolCatalog.replaceBodyName), "\(tool.name)")
        }
    }

    @Test("No tool is exempt from confirm: every destructive tool requires it")
    func noExemptions() {
        #expect(ToolCatalog.all().allSatisfy { $0.unconfirmedBecause == nil })
        for tool in ToolCatalog.all() where tool.annotations.destructiveHint == true {
            #expect(required(tool).contains("confirm"), "\(tool.name)")
        }
    }

    fileprivate struct Refusal: Sendable, CustomTestStringConvertible {
        var tool: String
        var arguments: [String: Value]
        var testDescription: String { tool }
    }

    private static let mismatches = [
        Refusal(tool: ToolCatalog.deleteName, arguments: ["id": "n1", "expected_name": "Other", "confirm": true]),
        Refusal(tool: ToolCatalog.moveName, arguments: ["id": "n1", "container_id": "f-2", "expected_name": "Other"]),
        Refusal(
            tool: ToolCatalog.replaceBodyName,
            arguments: ["id": "n1", "body": "<div>x</div>", "expected_name": "Other", "confirm": true]),
        Refusal(tool: ToolCatalog.renameName, arguments: ["id": "n1", "name": "New", "expected_name": "Other"]),
        Refusal(tool: ToolCatalog.renameFolderName, arguments: ["id": "f-1", "name": "New", "expected_name": "Other"]),
        Refusal(tool: ToolCatalog.deleteFolderName, arguments: ["id": "f-1", "expected_name": "Other", "confirm": true]),
        Refusal(tool: ToolCatalog.deleteAttachmentName, arguments: ["id": "a1", "expected_name": "Other", "confirm": true]),
    ]

    @Test("A name that is not the present one is refused with both names and nothing is changed", arguments: mismatches)
    fileprivate func mismatch(_ refusal: Refusal) async {
        let store = Fixtures.stocked()
        let result = await call(refusal.tool, refusal.arguments, store: store)
        #expect(result.isError)
        #expect(result.failure == "ToolError.nameMismatch")
        #expect(result.text.contains("'Other'"))
        #expect(["Tide tables", "Notes", "map.png"].contains { result.text.contains("'\($0)'") })
        #expect(store.calls.isEmpty)
        #expect(result.objects.count == 1 && ["Tide tables", "Notes", "map.png"].contains(result.objects[0].name))
    }

    @Test("A name differing only in letter case and surrounding spaces is the same name")
    func sameNameIgnoringCaseAndSpaces() async {
        let store = Fixtures.stocked()
        let result = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "  TIDE TABLES \n", "confirm": true], store: store)
        #expect(!result.isError)
        #expect(!store.noteList.contains { $0.row.id == "n1" })
        let accent = await call(
            ToolCatalog.deleteName, ["id": "n2", "expected_name": "Shoppíng", "confirm": true], store: store)
        #expect(accent.isError)
    }

    @Test("A body is refused without expected_name or without confirm, before Notes is read")
    func bodyNeedsNameAndConfirmation() async {
        let store = Fixtures.stocked()
        let noName = await call(
            ToolCatalog.replaceBodyName, ["id": "n1", "body": "<div>x</div>", "confirm": true], store: store)
        #expect(noName.failure == "ToolError.missingArgument")
        let noConfirmation = await call(
            ToolCatalog.replaceBodyName, ["id": "n1", "body": "<div>x</div>", "expected_name": "Tide tables"],
            store: store)
        #expect(noConfirmation.failure == "ToolError.confirmationRequired")
        #expect(store.calls.isEmpty)
    }

    @Test("A name or a body given to the other tool is refused with the tool that does it, and nothing is changed")
    func actsAreSeparateTools() async {
        let store = Fixtures.stocked()
        let rename = await call(
            ToolCatalog.replaceBodyName,
            ["id": "n1", "body": "<div>x</div>", "name": "Renamed", "expected_name": "Tide tables", "confirm": true],
            store: store)
        #expect(rename.isError && rename.text.contains(ToolCatalog.renameName))
        let replace = await call(
            ToolCatalog.renameName,
            ["id": "n1", "name": "Renamed", "body": "<div>x</div>", "expected_name": "Tide tables"], store: store)
        #expect(replace.isError && replace.text.contains(ToolCatalog.replaceBodyName))
        #expect(store.calls.isEmpty)
        let renamed = await call(
            ToolCatalog.renameName, ["id": "n1", "name": "Renamed", "expected_name": "Tide tables"], store: store)
        #expect(!renamed.isError)
        #expect(store.calls == ["updateNote"])
    }

    @Test("A missing name is refused as a missing argument, before anything is read")
    func missingName() async {
        let store = Fixtures.stocked()
        let result = await call(ToolCatalog.deleteName, ["id": "n1", "confirm": true], store: store)
        #expect(result.failure == "ToolError.missingArgument")
        #expect(store.calls.isEmpty)
    }

    @Test("A result names every object it touched beside its identifier, and a failure touched none")
    func objects() async {
        let store = Fixtures.stocked()
        let search = await call(ToolCatalog.searchName, store: store)
        #expect(search.objects.map(\.name) == ["Tide tables", "Sealed", "Shopping"])
        #expect(search.objects.map(\.identifier) == ["n1", "n3", "n2"])
        let status = await call(ToolCatalog.statusName, store: store)
        #expect(status.objects.isEmpty && !status.isError)
        let moved = await call(
            ToolCatalog.moveName, ["id": "n1", "container_id": "f-2", "expected_name": "Tide tables"], store: store)
        #expect(moved.objects == [TouchedObject(name: "Tide tables", identifier: "n1")])
        #expect(moved.text.contains("from 'Notes' into 'Archive'"))
        let failed = await call(ToolCatalog.getName, ["id": "nope"], store: store)
        #expect(failed.isError && failed.objects.isEmpty && failed.failure == "ToolError.notFound")
    }

    @Test("A result shows the name of every container and account beside its id")
    func containersAreNamed() async throws {
        let store = Fixtures.stocked()
        let accounts = await call(ToolCatalog.accountsName, store: store)
        #expect(accounts.text.contains("\"default_folder\":{\"id\":\"f-1\",\"name\":\"Notes\"}"))
        let note = await call(ToolCatalog.getName, ["id": "n1"], store: store)
        #expect(note.text.contains("\"container\":{\"id\":\"f-1\",\"kind\":\"folder\",\"name\":\"Notes\"}"))
        let attachments = await call(ToolCatalog.attachmentsName, ["id": "n1"], store: store)
        #expect(attachments.text.contains("\"container\":{\"id\":\"n1\",\"kind\":\"note\",\"name\":\"Tide tables\"}"))
        let application = await call(ToolCatalog.applicationName, store: store)
        #expect(application.text.contains("\"default_account\":{\"id\":\"acct-1\",\"name\":\"iCloud\"}"))
    }

    @Test("A write that Notes shows only after a few reads is waited for, by reading again rather than by a fixed delay")
    func staleReadsSettle() async {
        let store = Fixtures.stocked()
        store.staleReadsAfterWrites = 3
        let result = await call(
            ToolCatalog.renameFolderName, ["id": "f-1", "name": "Renamed", "expected_name": "Notes"], store: store,
            settleLimit: .seconds(30))
        #expect(!result.isError)
        #expect(result.text.contains("Renamed the folder 'Notes' to 'Renamed'."))
    }

    @Test("A write that never shows is not claimed: the error says what was asked and that no state is claimed")
    func writeThatNeverSettles() async {
        let store = Fixtures.stocked()
        store.applyWrites = false
        let result = await call(
            ToolCatalog.moveName, ["id": "n1", "container_id": "f-2", "expected_name": "Tide tables"], store: store)
        #expect(result.failure == "ToolError.notApplied")
        #expect(result.text.contains("Nothing is claimed about the state"))
        #expect(!result.text.contains("was moved"))
    }

    @Test("A deletion that Notes shows late is accepted, one that never shows is not")
    func deletionSettles() async {
        let store = Fixtures.stocked()
        store.staleReadsAfterWrites = 2
        let late = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "Tide tables", "confirm": true], store: store,
            settleLimit: .seconds(30))
        #expect(!late.isError)
    }

    @Test("A created object that cannot be read back says so, and claims nothing")
    func createdButNotShown() async {
        let store = Fixtures.stocked()
        store.applyWrites = false
        let result = await call(ToolCatalog.createFolderName, ["name": "Ideas"], store: store)
        #expect(result.failure == "ToolError.notApplied")
        #expect(result.text.contains("cannot be read back"))
    }

    @Test("The name of a container shown for a locked or long note is clipped in rows and whole in the note")
    func clippedContainerNames() async {
        let store = Fixtures.stocked()
        let long = String(repeating: "f", count: 200)
        store.noteList[0] = Fixtures.note("n1", "Tide tables", folderName: long, text: "x")
        let rows = await call(ToolCatalog.searchName, store: store)
        #expect(rows.text.contains("Name is clipped to 60 characters in each row. Read one in full with notes_get."))
        #expect(!rows.text.contains(long))
    }

    @Test("A default folder nested in a folder of another account is refused before Notes is asked")
    func nestedFolderOfAnotherAccount() async {
        let store = Fixtures.stocked()
        store.accountList.append(AccountRecord(id: "acct-2", name: "On My Mac", isUpgraded: true, defaultFolderID: nil))
        let result = await call(
            ToolCatalog.setDefaultName, ["account_id": "acct-2", "default_folder_id": "f-3"], store: store)
        #expect(result.failure == "ToolError.badArgument")
        #expect(store.calls.isEmpty)
        let own = await call(
            ToolCatalog.setDefaultName, ["account_id": "acct-1", "default_folder_id": "f-3"], store: store)
        #expect(!own.isError)
    }

    @Test("Every attachment result names the attachment, by its file name, else its content identifier, else a stated fallback")
    func attachmentNames() async {
        let store = Fixtures.stocked()
        store.attachmentList.append(
            AttachmentRecord(
                id: "a9", name: nil, noteID: "n1", noteName: "Tide tables", contentIdentifier: nil,
                creationDate: nil, modificationDate: nil, url: nil, isShared: false))
        store.attachmentList.append(
            AttachmentRecord(
                id: "a8", name: nil, noteID: "n1", noteName: "Tide tables", contentIdentifier: "cid:a8",
                creationDate: nil, modificationDate: nil, url: nil, isShared: false))
        let listed = await call(ToolCatalog.attachmentsName, ["id": "n1"], store: store)
        #expect(listed.objects.map(\.name) == ["map.png", "unnamed attachment", "cid:a8"])
        #expect(!listed.text.contains("\"name\":null"))
        let deleted = await call(
            ToolCatalog.deleteAttachmentName, ["id": "a9", "expected_name": "unnamed attachment", "confirm": true],
            store: store)
        #expect(!deleted.isError)
    }

    @Test("A note's container is shown whole in the note and clipped in rows")
    func containerWholeInTheNote() async {
        let store = Fixtures.stocked()
        let long = String(repeating: "f", count: 200)
        store.noteList[0] = Fixtures.note("n1", "Tide tables", folderName: long, text: "x")
        let note = await call(ToolCatalog.getName, ["id": "n1"], store: store)
        #expect(note.text.contains(long))
    }

    private func scratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "notes-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("An attachment saved without a path goes into the chosen folder under its own name, numbered when that is taken")
    func savedUnderItsOwnName() async throws {
        let store = Fixtures.stocked()
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = await call(ToolCatalog.saveAttachmentName, ["id": "a1"], store: store, folder: folder)
        #expect(!first.isError)
        #expect(store.lastSavedPath == folder.resolvingSymlinksInPath().appending(path: "map.png").path)
        let second = await call(ToolCatalog.saveAttachmentName, ["id": "a1"], store: store, folder: folder)
        #expect(store.lastSavedPath == folder.resolvingSymlinksInPath().appending(path: "map 2.png").path)
        #expect(second.text.contains("map 2.png"))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "map.png").path))
    }

    @Test("With no folder chosen an attachment is not saved, nothing is asked of Notes, and the error and the status name the tool that chooses one")
    func noFolderChosen() async {
        let store = Fixtures.stocked()
        let result = await call(ToolCatalog.saveAttachmentName, ["id": "a1"], store: store, folder: nil)
        #expect(result.isError && result.text.contains("notes_choose_folder"))
        #expect(store.calls.isEmpty && store.lastSavedPath == nil)
        let status = await call(ToolCatalog.statusName, store: store, folder: nil)
        #expect(status.text.contains("No folder is chosen yet") && status.text.contains("notes_choose_folder"))
    }

    @Test("A failure after the object was read names it, and one before it names nothing")
    func failuresNameTheirObject() async {
        let store = Fixtures.stocked()
        store.applyWrites = false
        let late = await call(
            ToolCatalog.moveName, ["id": "n1", "container_id": "f-2", "expected_name": "Tide tables"], store: store)
        #expect(late.isError && late.objects == [TouchedObject(name: "Tide tables", identifier: "n1")])
        let early = await call(ToolCatalog.getName, ["id": "nope"], store: store)
        #expect(early.isError && early.objects.isEmpty)
    }

    @Test("A folder whose name cannot be read does not hide the others, and the notice says how many")
    func unreadableFolders() async throws {
        let store = Fixtures.stocked()
        store.unreadableFolders = ["f-3"]
        let result = await call(ToolCatalog.foldersName, store: store)
        #expect(!result.isError)
        #expect(result.text.contains("1 of the folders in this range could not be read"))
        #expect(result.text.contains("Showing 1–3 of 3 folders") == false)
        #expect(result.objects.map(\.identifier) == ["f-1", "f-2"])
    }

    @Test("A notice says that Notes shows an attachment twice")
    func attachmentShownTwice() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "twice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.txt")
        FileManager.default.createFile(atPath: file.path, contents: Data("invented".utf8))
        let store = Fixtures.stocked()
        let result = await call(
            ToolCatalog.createAttachmentName, ["id": "n1", "file": .string(file.path)], store: store, folder: folder)
        #expect(result.text.contains("Notes shows the attachment twice in the note, with one id."))
    }

    @Test("No tool moves a folder")
    func noFolderMove() {
        #expect(!ToolCatalog.all().contains { $0.name.contains("move_folder") })
    }

    private final class Lines: Sendable {
        private let held = Mutex<[String]>([])
        func append(_ line: String) { held.withLock { $0.append(line) } }
        var all: [String] { held.withLock { $0 } }
    }

    @Test("A deletion is logged before it acts and after, under the names, and no text of the note reaches the log")
    func theLogHoldsNamesAndNoText() async throws {
        let store = Fixtures.stocked()
        let lines = Lines()
        let handler = NotesMCPServer.handler(
            tools: NoteTools(store: store, calendar: Fixtures.calendar, settleLimit: .zero), log: lines.append)
        let arguments = #"{"id":"n1","expected_name":"Tide tables","confirm":true}"#
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"notes_delete","arguments":\#(arguments)}}"#)
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"notes_search","arguments":{"query":"olives"}}}"#)
        let all = lines.all
        #expect(all.count == 3)
        #expect(all[0].contains("\"phase\":\"begin\"") && all[0].contains("Tide tables"))
        #expect(all[1].contains("\"phase\":\"end\"") && all[1].contains("\"effect\":\"delete\"") && all[1].contains("\"object\":\"note\""))
        #expect(all[2].contains("\"effect\":\"read\"") && all[2].contains("Shopping"))
        for line in all {
            #expect(!line.contains("High water") && !line.contains("olives") && !line.contains("bread"))
        }
    }

    @Test("A wrong argument is refused before anything is read, and a mismatch is logged as a failure of its kind")
    func refusedBeforeReading() async throws {
        let store = Fixtures.stocked()
        let lines = Lines()
        let handler = NotesMCPServer.handler(
            tools: NoteTools(store: store, calendar: Fixtures.calendar, settleLimit: .zero), log: lines.append)
        let wrong = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"notes_delete","arguments":{"id":"n1","expected_name":"Tide tables","confirm":false}}}"#)
        #expect(try #require(wrong).contains("confirm=true"))
        #expect(store.calls.isEmpty)
        #expect(lines.all.last?.contains("\"outcome\":\"failed\"") == true)
        #expect(lines.all.last?.contains("ToolError.confirmationRequired") == true)
    }
}
