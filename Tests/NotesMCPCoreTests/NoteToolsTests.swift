import Foundation
import Testing

@testable import NotesMCPCore

private func absent() -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("invented-\(UUID().uuidString)").path
}

@Suite("Tool dispatch")
struct NoteToolsTests {

    private func object(_ text: String) throws -> [String: Any] {
        let start = try #require(text.firstIndex(of: "{"))
        let data = Data(text[start...].utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func scratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "notes-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func ids(_ body: [String: Any], _ key: String) -> [String?] {
        (body[key] as? [[String: Any]])?.map { $0["id"] as? String } ?? []
    }

    @Test("Every tool has a unique name, title and description, and the catalogue has twenty-one tools")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all()
        #expect(tools.count == 21)
        #expect(Set(tools.map(\.name)).count == tools.count)
        for tool in tools {
            #expect(tool.description?.isEmpty == false, "\(tool.name)")
            #expect(tool.title?.isEmpty == false, "\(tool.name)")
            #expect(tool.name.hasPrefix("notes_"))
        }
    }

    @Test("Reads are marked read-only and every write is not")
    func annotationsMatchEffects() {
        let reads: Set<String> = [
            ToolCatalog.statusName, ToolCatalog.applicationName, ToolCatalog.accountsName,
            ToolCatalog.foldersName, ToolCatalog.searchName, ToolCatalog.getName, ToolCatalog.attachmentsName,
        ]
        for tool in ToolCatalog.all() {
            #expect((tool.annotations.readOnlyHint == true) == reads.contains(tool.name), "\(tool.name)")
        }
    }

    @Test("An argument no schema lists is refused, with the names allowed")
    func unknownArgumentIsRefused() async {
        let result = await call(ToolCatalog.getName, ["id": "n1", "folder": "Notes"], store: Fixtures.stocked())
        #expect(result.isError)
        #expect(result.text.contains("'folder' is not an argument of notes_get"))
        #expect(result.text.contains("character_offset"))
    }

    @Test("Notes closed is reported before any call reaches the store")
    func notRunning() async {
        let store = Fixtures.stocked()
        store.state = .notRunning
        let result = await call(ToolCatalog.accountsName, store: store)
        #expect(result.isError)
        #expect(result.text.contains("never launches"))
        let status = await call(ToolCatalog.statusName, store: store)
        #expect(!status.isError)
        #expect(status.text.contains("NOT RUNNING"))
    }

    @Test("get_application returns the default account and a page of the selection")
    func application() async throws {
        let body = try object(await call(ToolCatalog.applicationName, store: Fixtures.stocked()).text)
        #expect((body["default_account"] as? [String: Any])?["name"] as? String == "iCloud")
        #expect(ids(body, "selection") == ["n1"])
    }

    @Test("set_default needs an effect, applies it and checks it")
    func setDefault() async {
        let store = Fixtures.stocked()
        store.accountList.append(AccountRecord(id: "acct-2", name: "On My Mac", isUpgraded: true, defaultFolderID: nil))
        store.folderList.append(
            FolderRecord(
                id: "f-9", name: "Mac", isShared: false,
                container: ContainerRecord(id: "acct-2", name: "On My Mac", kind: .account)))
        let none = await call(ToolCatalog.setDefaultName, ["account_id": "acct-2"], store: store)
        #expect(none.isError)
        let done = await call(
            ToolCatalog.setDefaultName,
            ["account_id": "acct-2", "make_default_account": true, "default_folder_id": "f-9"], store: store)
        #expect(!done.isError)
        #expect(store.defaultAccountID == "acct-2")
        store.applyWrites = false
        let ignored = await call(
            ToolCatalog.setDefaultName, ["account_id": "acct-1", "make_default_account": true], store: store)
        #expect(ignored.isError)
        #expect(ignored.text.contains("not the one asked for"))
    }

    @Test("Folders are listed with their container and can be limited to one container")
    func listFolders() async throws {
        let all = try object(await call(ToolCatalog.foldersName, store: Fixtures.stocked()).text)
        #expect(all["total"] as? Int == 3)
        let inside = try object(
            await call(ToolCatalog.foldersName, ["container_id": "f-2"], store: Fixtures.stocked()).text)
        let rows = try #require(inside["folders"] as? [[String: Any]])
        #expect(rows.map { $0["id"] as? String } == ["f-3"])
        #expect((rows[0]["container"] as? [String: Any])?["kind"] as? String == "folder")
        #expect((rows[0]["container"] as? [String: Any])?["name"] as? String == "Archive")
        let missing = await call(ToolCatalog.foldersName, ["container_id": "nope"], store: Fixtures.stocked())
        #expect(missing.isError)
    }

    @Test("Folder writes create, rename and delete, each checked afterwards")
    func folderWrites() async throws {
        let store = Fixtures.stocked()
        let created = try object(await call(ToolCatalog.createFolderName, ["name": "Ideas"], store: store).text)
        let id = try #require((created["result"] as? [String: Any])?["id"] as? String)
        let renamed = await call(
            ToolCatalog.renameFolderName, ["id": .string(id), "name": "Plans", "expected_name": "Ideas"], store: store)
        #expect(renamed.text.contains("Plans"))
        let refused = await call(
            ToolCatalog.deleteFolderName, ["id": .string(id), "expected_name": "Plans", "confirm": false],
            store: store)
        #expect(refused.isError)
        #expect(refused.text.contains("confirm=true"))
        let deleted = await call(
            ToolCatalog.deleteFolderName, ["id": .string(id), "expected_name": "Plans", "confirm": true], store: store)
        #expect(!deleted.isError)
        #expect(!store.folderList.contains { $0.id == id })
        store.applyWrites = false
        let folderName = try #require(store.folderList.first { $0.id == "f-1" }?.name)
        let unchanged = await call(
            ToolCatalog.renameFolderName, ["id": "f-1", "name": "Other", "expected_name": .string(folderName)], store: store)
        #expect(unchanged.isError)
        #expect(unchanged.text.contains("not the one asked for"))
    }

    @Test("Search sends Notes a filter built from the arguments and lists newest first")
    func searchBuildsTheFilter() async throws {
        let store = Fixtures.stocked()
        let result = try object(await call(ToolCatalog.searchName, ["query": "olives"], store: store).text)
        #expect(ids(result, "notes") == ["n2"])
        #expect(try #require(store.filters.last).query == "olives")
        let all = try object(await call(ToolCatalog.searchName, store: store).text)
        #expect(ids(all, "notes") == ["n1", "n3", "n2"])
        #expect(try #require(store.filters.last).test == nil)
    }

    @Test("A locked note's text is never matched, its name is")
    func lockedTextNotMatched() async throws {
        let store = Fixtures.stocked()
        let byText = try object(await call(ToolCatalog.searchName, ["plaintext_contains": "sealed"], store: store).text)
        #expect(byText["total"] as? Int == 0)
        let byName = try object(await call(ToolCatalog.searchName, ["name_contains": "Sealed"], store: store).text)
        #expect(byName["total"] as? Int == 1)
    }

    @Test("Filters combine, in a container, by flags and by dates")
    func searchFilters() async throws {
        let store = Fixtures.stocked()
        let inFolder = try object(
            await call(ToolCatalog.searchName, ["container_id": "f-2", "password_protected": true], store: store).text)
        #expect(inFolder["total"] as? Int == 1)
        let early = try object(
            await call(
                ToolCatalog.searchName, ["from_date": "2026-08-08", "to_date": "2026-08-08"], store: store
            ).text)
        #expect(ids(early, "notes") == ["n2"])
        let created = try object(
            await call(
                ToolCatalog.searchName, ["date_field": "creation_date", "from_date": "2026-08-02"], store: store
            ).text)
        #expect(created["total"] as? Int == 0)
        let backwards = await call(
            ToolCatalog.searchName, ["from_date": "2026-08-09", "to_date": "2026-08-01"], store: store)
        #expect(backwards.isError)
        let impossible = await call(ToolCatalog.searchName, ["from_date": "2026-02-30"], store: store)
        #expect(impossible.isError)
        let wrongType = await call(ToolCatalog.searchName, ["shared": "yes"], store: store)
        #expect(wrongType.isError)
    }

    @Test("query matches a note by name or by plain text, and a locked note by its name only")
    func queryOnLockedNotes() async throws {
        let store = Fixtures.stocked()
        let byName = try object(await call(ToolCatalog.searchName, ["query": "Sealed"], store: store).text)
        #expect(ids(byName, "notes") == ["n3"])
        let byTextOfLocked = try object(await call(ToolCatalog.searchName, ["query": "words"], store: store).text)
        #expect(byTextOfLocked["total"] as? Int == 0)
        let byTextOfOpen = try object(await call(ToolCatalog.searchName, ["query": "bread"], store: store).text)
        #expect(ids(byTextOfOpen, "notes") == ["n2"])
    }

    @Test("An empty search says what its emptiness does not prove")
    func emptySearch() async {
        let result = await call(ToolCatalog.searchName, ["query": "nothing here"], store: Fixtures.stocked())
        #expect(result.text.contains("does not prove"))
    }

    @Test("get returns the note's properties and its text, or says it is locked")
    func getNote() async throws {
        let store = Fixtures.stocked()
        let plain = try object(await call(ToolCatalog.getName, ["id": "n1"], store: store).text)
        #expect(plain["text"] as? String == "High water at 04:12")
        #expect(plain["attachments"] as? Int == 0)
        let html = try object(await call(ToolCatalog.getName, ["id": "n1", "html": true], store: store).text)
        #expect(html["text"] as? String == "<div>High water at 04:12</div>")
        let sealed = try object(await call(ToolCatalog.getName, ["id": "n3"], store: store).text)
        #expect(sealed["text"] == nil)
        #expect((sealed["locked"] as? String)?.contains("not empty") == true)
        let windowed = await call(
            ToolCatalog.getName, ["id": "n1", "character_offset": 5, "max_characters": 5], store: store)
        #expect(windowed.text.contains("Characters 6–10 of 19. Pass character_offset=10 for the rest."))
        let missing = await call(ToolCatalog.getName, ["id": "none"], store: store)
        #expect(missing.isError)
    }

    @Test("create, update and move act and are read back")
    func noteWrites() async throws {
        let store = Fixtures.stocked()
        let created = try object(
            await call(
                ToolCatalog.createName, ["body": "<div>Invented list</div>", "container_id": "f-2"], store: store
            ).text)
        let id = try #require((created["result"] as? [String: Any])?["id"] as? String)
        #expect(store.noteList.first { $0.row.id == id }?.row.containerID == "f-2")
        let renamed = await call(
            ToolCatalog.renameName, ["id": .string(id), "name": "Renamed", "expected_name": "Invented list"],
            store: store)
        #expect(renamed.text.contains("Renamed"))
        let rebodied = await call(
            ToolCatalog.replaceBodyName,
            ["id": .string(id), "body": "<div>New</div>", "expected_name": "Renamed", "confirm": true], store: store)
        #expect(rebodied.text.contains("previous content is gone"))
        #expect(rebodied.text.contains("Notes renamed it to 'New', the body's first line"))
        let moved = await call(
            ToolCatalog.moveName, ["id": .string(id), "container_id": "f-1", "expected_name": "New"], store: store)
        #expect(!moved.isError)
        let nothing = await call(ToolCatalog.replaceBodyName, ["id": "n1"], store: store)
        #expect(nothing.isError)
        let notAFolder = await call(
            ToolCatalog.moveName, ["id": "n1", "container_id": "acct-1", "expected_name": "Tide tables"], store: store)
        #expect(notAFolder.isError)
    }

    @Test("A note needs a body to be made, and a body to be replaced, and neither may be blank or not text")
    func bodies() async {
        let store = Fixtures.stocked()
        for (name, arguments) in [
            (ToolCatalog.createName, [:] as [String: Value]),
            (ToolCatalog.createName, ["body": "  \n"]),
            (ToolCatalog.createName, ["body": 5]),
            (ToolCatalog.replaceBodyName, ["id": "n1", "body": "", "expected_name": "Tide tables", "confirm": true]),
        ] {
            let result = await call(name, arguments, store: store)
            #expect(result.isError, "\(name) \(arguments)")
        }
        #expect(store.calls.isEmpty)
    }

    @Test("A folder that does not exist is refused by rename and delete, and nothing is written")
    func missingFolder() async {
        let store = Fixtures.stocked()
        let rename = await call(
            ToolCatalog.renameFolderName, ["id": "nope", "name": "X", "expected_name": "X"], store: store)
        let delete = await call(
            ToolCatalog.deleteFolderName, ["id": "nope", "expected_name": "X", "confirm": true], store: store)
        for result in [rename, delete] { #expect(result.isError) }
        #expect(store.calls.isEmpty)
    }

    @Test("The attachments of a password-protected note cannot be saved or deleted")
    func lockedAttachments() async {
        let store = Fixtures.stocked()
        let save = await call(ToolCatalog.saveAttachmentName, ["id": "a3", "file": .string(absent())], store: store)
        let delete = await call(
            ToolCatalog.deleteAttachmentName, ["id": "a3", "expected_name": "sealed.png", "confirm": true], store: store)
        for result in [save, delete] {
            #expect(result.isError)
            #expect(result.text.contains("password-protected"))
        }
        #expect(store.calls.isEmpty)
        #expect(store.attachmentList.contains { $0.id == "a3" })
    }

    @Test("A password-protected note is never changed, moved or deleted, and nothing reaches the store")
    func lockedNotesAreRefused() async {
        let store = Fixtures.stocked()
        let file = absent()
        FileManager.default.createFile(atPath: file, contents: Data("invented".utf8))
        defer { try? FileManager.default.removeItem(atPath: file) }
        let attempts: [(String, [String: Value])] = [
            (ToolCatalog.replaceBodyName, ["id": "n3", "body": "x", "expected_name": "Sealed", "confirm": true]),
            (ToolCatalog.renameName, ["id": "n3", "name": "x", "expected_name": "Sealed"]),
            (ToolCatalog.moveName, ["id": "n3", "container_id": "f-1", "expected_name": "Sealed"]),
            (ToolCatalog.deleteName, ["id": "n3", "expected_name": "Sealed", "confirm": true]),
            (ToolCatalog.attachmentsName, ["id": "n3"]),
            (ToolCatalog.createAttachmentName, ["id": "n3", "file": .string(file)]),
        ]
        for (name, arguments) in attempts {
            let result = await call(name, arguments, store: store)
            #expect(result.isError, "\(name)")
            #expect(result.text.contains("password-protected"), "\(name)")
        }
        #expect(store.calls.isEmpty)
    }

    @Test("delete needs confirm, returns the start of the text and checks the note is gone")
    func deleteNote() async {
        let store = Fixtures.stocked()
        let refused = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "Tide tables", "confirm": false], store: store)
        #expect(refused.isError)
        #expect(store.calls.isEmpty)
        let done = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "Tide tables", "confirm": true], store: store)
        #expect(done.text.contains("High water"))
        #expect(!store.noteList.contains { $0.row.id == "n1" })
        store.applyWrites = false
        let stuck = await call(
            ToolCatalog.deleteName, ["id": "n2", "expected_name": "Shopping", "confirm": true], store: store)
        #expect(stuck.isError)
        #expect(stuck.text.contains("still where it was"))
    }

    @Test("Attachments are listed, saved to a new file, attached from an existing one and deleted")
    func attachments() async throws {
        let store = Fixtures.stocked()
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let listed = try object(await call(ToolCatalog.attachmentsName, ["id": "n1"], store: store).text)
        #expect(listed["total"] as? Int == 1)

        let target = folder.appending(path: "map.png").path
        let saved = await call(ToolCatalog.saveAttachmentName, ["id": "a1", "file": .string(target)], store: store)
        #expect(!saved.isError)
        let again = await call(ToolCatalog.saveAttachmentName, ["id": "a1", "file": .string(target)], store: store)
        #expect(again.isError)
        #expect(again.text.contains("never overwritten"))
        let orphan = await call(
            ToolCatalog.saveAttachmentName, ["id": "a1", "file": .string(folder.appending(path: "none/x.png").path)],
            store: store)
        #expect(orphan.text.contains("does not exist"))
        let relative = await call(ToolCatalog.saveAttachmentName, ["id": "a1", "file": "x.png"], store: store)
        #expect(relative.text.contains("absolute path"))
        store.applyWrites = false
        let unwritten = await call(
            ToolCatalog.saveAttachmentName, ["id": "a1", "file": .string(folder.appending(path: "other.png").path)],
            store: store)
        #expect(unwritten.text.contains("no file appeared"))

        store.applyWrites = true
        let attached = await call(ToolCatalog.createAttachmentName, ["id": "n1", "file": .string(target)], store: store)
        #expect(!attached.isError)
        let absent = await call(ToolCatalog.createAttachmentName, ["id": "n1", "file": .string(folder.path)], store: store)
        #expect(absent.isError)
        let refused = await call(
            ToolCatalog.deleteAttachmentName, ["id": "a1", "expected_name": "map.png", "confirm": false], store: store)
        #expect(refused.isError)
        let deleted = await call(
            ToolCatalog.deleteAttachmentName, ["id": "a1", "expected_name": "MAP.png", "confirm": true], store: store)
        #expect(!deleted.isError)
        #expect(!store.attachmentList.contains { $0.id == "a1" })
    }

    @Test("show takes a kind with an id, or a URL, and not both")
    func show() async {
        let store = Fixtures.stocked()
        let shown = await call(
            ToolCatalog.showName, ["kind": "note", "id": "n1", "separately": true], store: store)
        #expect(!shown.isError)
        #expect(store.calls.last == "show note true")
        let opened = await call(
            ToolCatalog.showName, ["url": "notes://showNote?identifier=INVENTED"], store: store)
        #expect(!opened.isError)
        #expect(store.calls.last == "open notes://showNote?identifier=INVENTED")
        let both = await call(
            ToolCatalog.showName, ["url": "notes://x", "id": "n1", "kind": "note"], store: store)
        #expect(both.isError)
        let noKind = await call(ToolCatalog.showName, ["id": "n1"], store: store)
        #expect(noKind.isError)
        let badKind = await call(ToolCatalog.showName, ["kind": "window", "id": "n1"], store: store)
        #expect(badKind.isError)
        let nothing = await call(ToolCatalog.showName, [:], store: store)
        #expect(nothing.isError)
    }

    @Test("A read that outlives the time limit says nothing changed, a write that it may still happen")
    func timeouts() async {
        let store = Fixtures.stocked()
        store.delay = .seconds(5)
        let read = await call(ToolCatalog.searchName, store: store, timeout: .milliseconds(100))
        #expect(read.isError)
        #expect(read.text.contains("only reads"))
        #expect(ToolError.timedOut(seconds: 1, readOnly: false).message.contains("may have been made"))
    }
}

@Suite("Write checks")
struct WriteCheckTests {

    @Test("A deleted note that Notes keeps elsewhere counts as deleted, one still in place does not")
    func deleteMovedElsewhere() async {
        let store = Fixtures.stocked()
        store.applyWrites = false
        let stuck = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "Tide tables", "confirm": true], store: store)
        #expect(stuck.isError)
        store.applyWrites = true
        let done = await call(
            ToolCatalog.deleteName, ["id": "n1", "expected_name": "Tide tables", "confirm": true], store: store)
        #expect(!done.isError)
    }

    @Test("A default folder of another account is refused before Notes is asked")
    func defaultFolderOfAnotherAccount() async {
        let store = Fixtures.stocked()
        store.accountList.append(AccountRecord(id: "acct-2", name: "On My Mac", isUpgraded: true, defaultFolderID: nil))
        let result = await call(
            ToolCatalog.setDefaultName, ["account_id": "acct-2", "default_folder_id": "f-1"], store: store)
        #expect(result.isError)
        #expect(store.calls.isEmpty)
    }

    @Test("A file outside the chosen folders, reached directly, through .. or through a link, never gets to Notes")
    func onlyChosenFolders() async throws {
        let folder = URL(fileURLWithPath: absent())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let linkedFolder = folder.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: URL(fileURLWithPath: "/usr/share"))
        let store = Fixtures.stocked()
        for path in ["/etc/hosts", folder.path + "/../../../../../../../../etc/hosts", link.path] {
            let result = await call(ToolCatalog.createAttachmentName, ["id": "n1", "file": .string(path)], store: store)
            #expect(result.isError, "\(path)")
            #expect(result.text.contains("outside the folders the person chose"), "\(path)")
        }
        for path in ["/usr/share/x.png", linkedFolder.appendingPathComponent("x.png").path, folder.path + "-other/../../x.png"] {
            let result = await call(ToolCatalog.saveAttachmentName, ["id": "a1", "file": .string(path)], store: store)
            #expect(result.isError, "\(path)")
            #expect(result.text.contains("outside the folders the person chose"), "\(path)")
        }
        #expect(store.calls.isEmpty)
    }

    @Test("A path is taken as written, never trimmed into another file")
    func pathsAreNotTrimmed() async {
        let path = absent() + " "
        defer { try? FileManager.default.removeItem(atPath: path) }
        let result = await call(
            ToolCatalog.saveAttachmentName, ["id": "a1", "file": .string(path)], store: Fixtures.stocked())
        #expect(!result.isError)
        #expect(result.text.contains("\(URL(fileURLWithPath: path).lastPathComponent)\""))
    }
}

@Suite("Note filter")
struct NoteFilterTests {

    private let locked = Test.equals(property: NotesTerms.notePasswordProtected.code, value: .boolean(false))

    @Test("No argument gives no filter, so Notes is not asked to evaluate anything")
    func empty() {
        #expect(NoteFilter().test == nil)
    }

    @Test("Each argument adds one clause, joined by AND")
    func clauses() throws {
        let from = Date(timeIntervalSince1970: 0)
        let to = Date(timeIntervalSince1970: 99)
        let filter = NoteFilter(
            nameContains: "tide", isShared: true, isPasswordProtected: false, dateField: .creationDate, from: from, to: to)
        #expect(
            filter.test
                == .allOf([
                    .compare(property: NotesTerms.noteName.code, comparison: .contains, value: .text("tide")),
                    .equals(property: NotesTerms.noteShared.code, value: .boolean(true)),
                    locked,
                    .compare(property: NotesTerms.noteCreationDate.code, comparison: .atLeast, value: .date(from)),
                    .compare(property: NotesTerms.noteCreationDate.code, comparison: .atMost, value: .date(to)),
                ]))
    }

    @Test("Plain text is only ever matched on a note that is not locked")
    func plaintextIsGuarded() {
        #expect(
            NoteFilter(plaintextContains: "x").test
                == .allOf([
                    locked, .compare(property: NotesTerms.notePlaintext.code, comparison: .contains, value: .text("x")),
                ]))
    }

    @Test("A query matches the name, or the plain text of a note that is not locked")
    func queryIsGuarded() {
        #expect(
            NoteFilter(query: "x").test
                == .anyOf([
                    .compare(property: NotesTerms.noteName.code, comparison: .contains, value: .text("x")),
                    .allOf([
                        locked,
                        .compare(property: NotesTerms.notePlaintext.code, comparison: .contains, value: .text("x")),
                    ]),
                ]))
    }
}
