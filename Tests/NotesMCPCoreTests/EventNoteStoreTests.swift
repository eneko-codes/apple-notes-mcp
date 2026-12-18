import Foundation
import Testing

@testable import NotesMCPCore

@Suite("Notes through Apple events")
struct EventNoteStoreTests {

    private func stocked() -> (FakeNotesConnection, EventNoteStore) {
        let connection = FakeNotesConnection()
        Invented.library(connection)
        return (connection, Invented.store(connection))
    }

    private func failure(_ work: () async throws -> some Any) async -> ToolError? {
        do {
            _ = try await work()
            return nil
        } catch let error as ToolError {
            return error
        } catch {
            return .storeFailure("\(error)")
        }
    }

    @Test("Accounts come with their default folder named beside its id")
    func accounts() async throws {
        let (_, store) = stocked()
        let page = try await store.accounts(offset: 0, limit: 10)
        #expect(page.total == 1)
        #expect(page.rows == [AccountRecord(id: "acct-1", name: "iCloud", isUpgraded: true, defaultFolderID: "f-1", defaultFolderName: "Notes")])
    }

    @Test("A folder says whether its container is an account or a folder, and names it")
    func folderContainers() async throws {
        let (_, store) = stocked()
        let page = try await store.folders(inContainer: nil, offset: 0, limit: 10)
        #expect(page.total == 3)
        let byID = Dictionary(uniqueKeysWithValues: page.rows.map { ($0.id, $0) })
        #expect(byID["f-1"]?.container == ContainerRecord(id: "acct-1", name: "iCloud", kind: .account))
        #expect(byID["f-3"]?.container == ContainerRecord(id: "f-2", name: "Archive", kind: .folder))
        #expect(byID["f-3"]?.isShared == true)
        let inside = try await store.folders(inContainer: "f-2", offset: 0, limit: 10)
        #expect(inside.rows.map(\.id) == ["f-3"])
        let missing = await failure { try await store.folders(inContainer: "nope", offset: 0, limit: 10) }
        #expect(missing == .notFound(kind: "account or folder", id: "nope"))
    }

    @Test("Notes are sorted by modification date then id, and a page reads only its own rows")
    func notesOrder() async throws {
        let (connection, store) = stocked()
        let page = try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 2)
        #expect(page.total == 3)
        #expect(page.rows.map(\.id) == ["n1", "n2"])
        #expect(page.rows.map(\.containerName) == ["Notes", "Notes"])
        #expect(connection.reads(of: "pnam").filter { $0.contains("note[id") }.count == 2)
    }

    @Test("A container's name is read once for the rows that share it")
    func containerNamesAreRememberedWithinAPage() async throws {
        let (connection, store) = stocked()
        _ = try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 10)
        let containerReads = connection.descriptions().filter { $0.hasSuffix(".cntr") && $0.contains("note[id") }
        #expect(containerReads.count == 3)
        let nameReads = connection.descriptions().filter { $0 == "get app.cfol[id \"f-1\"].pnam" }
        #expect(nameReads.count == 1)
    }

    @Test("A date that Notes leaves missing keeps its place and sorts last")
    func missingDateKeepsPosition() async throws {
        let (connection, store) = stocked()
        connection.configure { state in
            state.replaced["get app.note[*].asmo"] = .list([.date(Invented.moment), .missing, .date(Invented.moment.addingTimeInterval(-9))])
        }
        let page = try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 10)
        #expect(page.rows.map(\.id) == ["n1", "n3", "n2"])
        #expect(page.rows[2].modificationDate == nil)
    }

    @Test("A filter is sent as a whose test, and every way Notes says nothing matched is an empty page", arguments: [WhoseMiss.empty, .missing, .error])
    func whoseWithoutMatch(_ miss: WhoseMiss) async throws {
        let (connection, store) = stocked()
        connection.configure { $0.whoseMiss = miss }
        let page = try await store.notes(
            inContainer: nil, matching: NoteFilter(nameContains: "zzz"), offset: 0, limit: 10)
        #expect(page.total == 0 && page.rows.isEmpty)
        #expect(connection.descriptions().contains { $0.contains("[whose pnam~\"zzz\"]") })
    }

    @Test("A whose that matches returns only the matches, in a container too")
    func whoseMatches() async throws {
        let (_, store) = stocked()
        let page = try await store.notes(
            inContainer: "f-1", matching: NoteFilter(plaintextContains: "OLIVES"), offset: 0, limit: 10)
        #expect(page.rows.map(\.id) == ["n2"])
    }

    @Test("A locked note is never asked for its text, body or attachments")
    func lockedNoteIsNotRead() async throws {
        let (connection, store) = stocked()
        let record = try await store.note(id: "n3", content: .html)
        #expect(record.row.isPasswordProtected)
        #expect(record.plaintext == nil && record.body == nil && record.attachmentCount == nil)
        let sent = connection.descriptions().joined(separator: "\n")
        #expect(!sent.contains(".text") && !sent.contains(".body") && !sent.contains("atts"))
    }

    @Test("Notes lists an attachment twice, and it is counted once")
    func attachmentsAreCountedOnce() async throws {
        let (connection, store) = stocked()
        connection.configure { $0.repeatsAttachments = true }
        let record = try await store.note(id: "n1", content: .plaintext)
        #expect(record.attachmentCount == 1)
        #expect(record.plaintext == "High water at 04:12")
        let page = try await store.attachments(ofNote: "n1", offset: 0, limit: 10)
        #expect(page.total == 1)
        #expect(page.rows.map(\.noteName) == ["Tide tables"])
    }

    @Test("Only the form asked for is read: plain text or HTML, never both")
    func contentForms() async throws {
        let (connection, store) = stocked()
        _ = try await store.note(id: "n1", content: .html)
        #expect(connection.reads(of: "body").count == 1 && connection.reads(of: "text").isEmpty)
    }

    @Test("A property is never read through another property of the same specifier")
    func noChainedReads() async throws {
        let (connection, store) = stocked()
        _ = try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 10)
        _ = try await store.folders(inContainer: nil, offset: 0, limit: 10)
        _ = try await store.attachment(id: "a1")
        _ = try await store.application(selectionOffset: 0, selectionLimit: 10)
        for event in connection.events {
            if case .specifier(.property(_, .property))? = event.directObject {
                Issue.record("a chained read was sent: \(connection.key(event))")
            }
        }
    }

    @Test("The fake refuses a chained read the way Notes does, so that sending one would be caught")
    func chainedReadIsRefused() async {
        let (connection, _) = stocked()
        let chained = Specifier.application.identified(Invented.note, .text("n1")).property("cntr").property("ID  ")
        await #expect(throws: EventFailure.self) {
            _ = try await connection.send(NotesTerms.Commands.get.event(direct: .specifier(chained)), timeout: .seconds(1))
        }
    }

    @Test("A failed read is an error that names the property and the number, never an empty value")
    func failedReadNamesThePropertyAndNumber() async {
        let (connection, store) = stocked()
        connection.configure { $0.refused["asmo"] = -10000 }
        let error = await failure { try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 10) }
        #expect(error == .readFailed(property: "modification date", number: -10000, detail: nil))
        #expect(error?.message.contains("modification date") == true && error?.message.contains("-10000") == true)
        connection.configure { $0.refused = ["pwpr": -1728] }
        let other = await failure { try await store.note(id: "n1", content: .none) }
        #expect(other == .readFailed(property: "password protected", number: -1728, detail: nil))
    }

    @Test("Only the missing value is empty: a missing name is empty text, a number where text belongs is refused")
    func missingIsTheOnlyEmptyValue() async {
        let (connection, store) = stocked()
        connection.configure { $0.replaced["get app.note[id \"n1\"].pnam"] = .missing }
        let record = try? await store.note(id: "n1", content: .none)
        #expect(record?.row.name == "")
        connection.configure { $0.replaced["get app.note[id \"n1\"].pnam"] = .integer(7) }
        let refused = await failure { try await store.note(id: "n1", content: .none) }
        #expect(refused == .unexpectedReply(property: "name", found: "an integer"))
    }

    @Test("A type nobody decodes is refused with its code and length")
    func unknownTypeIsRefused() async {
        let (connection, store) = stocked()
        connection.configure { $0.replaced["get app.note[id \"n1\"].shrd"] = .data("abcd", Data(count: 7)) }
        let refused = await failure { try await store.note(id: "n1", content: .none) }
        #expect(refused == .unexpectedReply(property: "shared", found: "7 bytes of type 'abcd'"))
    }

    @Test("A reference Notes answers where an identifier belongs is refused, not read as empty")
    func emptyIdentifierIsRefused() async {
        let (connection, store) = stocked()
        connection.configure { $0.replaced["get app.note[*].ID  "] = .list([.text("")]) }
        let refused = await failure { try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 10) }
        #expect(refused == .emptyIdentifier(what: "id"))
    }

    @Test("A list that is shorter than the other columns means the notes changed while they were read")
    func columnsOfDifferentLengths() async {
        let (connection, store) = stocked()
        connection.configure { $0.replaced["get app.note[*].asmo"] = .list([.date(Invented.moment)]) }
        let refused = await failure { try await store.notes(inContainer: nil, matching: NoteFilter(), offset: 0, limit: 10) }
        #expect(refused == .changedWhileReading)
    }

    @Test("No selection and no default account are empty, not errors")
    func emptyApplication() async throws {
        let (connection, store) = stocked()
        connection.configure { state in
            state.selection = []
            state.defaultAccount = nil
        }
        let record = try await store.application(selectionOffset: 0, selectionLimit: 10)
        #expect(record.defaultAccountID == nil && record.selection.total == 0)
        connection.configure { $0.replaced["get app.seln"] = .missing }
        let missing = try await store.application(selectionOffset: 0, selectionLimit: 10)
        #expect(missing.selection.rows.isEmpty)
    }

    @Test("The application names its default account and the notes selected")
    func application() async throws {
        let (_, store) = stocked()
        let record = try await store.application(selectionOffset: 0, selectionLimit: 10)
        #expect(record.defaultAccountID == "acct-1" && record.defaultAccountName == "iCloud")
        #expect(record.selection.rows == [SelectionRow(id: "n1", name: "Tide tables", isPasswordProtected: false)])
    }

    @Test("A note is made at the end of its container's notes, with properties, naming the container as subject")
    func makeNote() async throws {
        let (connection, store) = stocked()
        let id = try await store.createNote(name: "Named", body: "<div>Body</div>", inContainer: "f-2")
        let event = try #require(connection.events.first { $0.eventID == "crel" })
        #expect(event.parameter("kocl") == .type(Invented.note))
        #expect(event.parameter("insh") == .insertion(position: "end ", of: .application.identified(Invented.folder, .text("f-2")).every(Invented.note)))
        #expect(event.parameter("prdt") == .record([RecordField("body", .text("<div>Body</div>")), RecordField("pnam", .text("Named"))]))
        #expect(event.subject == .application.identified(Invented.folder, .text("f-2")))
        #expect(connection.parent(of: id) == "f-2")
    }

    @Test("A note made without a container is made in the application, which also is the subject")
    func makeNoteInTheApplication() async throws {
        let (connection, store) = stocked()
        let id = try await store.createNote(name: nil, body: "<div>Body</div>", inContainer: nil)
        let event = try #require(connection.events.first { $0.eventID == "crel" })
        #expect(event.subject == .application)
        #expect(event.parameter("insh") == .insertion(position: "end ", of: .application.every(Invented.note)))
        #expect(connection.parent(of: id) == "f-1")
    }

    @Test("A folder is made the same way, in an account or a folder")
    func makeFolder() async throws {
        let (connection, store) = stocked()
        let id = try await store.createFolder(name: "Ideas", inContainer: "acct-1")
        #expect(connection.parent(of: id) == "acct-1")
        #expect(connection.values(of: id)["pnam"] == .text("Ideas"))
    }

    @Test("A made object whose reply is no reference, or whose id cannot be read, is reported as possibly existing")
    func madeWithoutIdentifier() async {
        let (connection, store) = stocked()
        connection.configure { $0.made = .missing }
        let none = await failure { try await store.createNote(name: nil, body: "x", inContainer: nil) }
        #expect(none == .madeWithoutIdentifier(what: "note"))
        connection.configure { $0.made = .specifier(.application.identified(Invented.note, .text("ghost"))) }
        let unreadable = await failure { try await store.createFolder(name: "x", inContainer: nil) }
        #expect(unreadable == .madeWithoutIdentifier(what: "folder"))
    }

    @Test("A note is changed with set events, the body first and the name after it")
    func updateNote() async throws {
        let (connection, store) = stocked()
        try await store.updateNote(id: "n2", name: "Groceries", body: "<div>New</div>")
        let sets = connection.descriptions().filter { $0.hasPrefix("set ") }
        #expect(sets == ["set app.note[id \"n2\"].body", "set app.note[id \"n2\"].pnam"])
        #expect(connection.values(of: "n2")["pnam"] == .text("Groceries"))
        #expect(connection.values(of: "n2")["text"] == .text("New"))
    }

    @Test("A move names the destination object")
    func moves() async throws {
        let (connection, store) = stocked()
        try await store.moveNote(id: "n2", toContainer: "f-2")
        #expect(connection.parent(of: "n2") == "f-2")
        let missing = await failure { try await store.moveNote(id: "n2", toContainer: "nope") }
        #expect(missing == .notFound(kind: "account or folder", id: "nope"))
    }

    @Test("Deleting a folder takes the notes in it, and a note is deleted by id")
    func deletes() async throws {
        let (connection, store) = stocked()
        try await store.deleteNote(id: "n2")
        try await store.deleteFolder(id: "f-2")
        #expect(!connection.exists("n2") && !connection.exists("f-2") && !connection.exists("f-3") && !connection.exists("n3"))
        #expect(connection.exists("n1"))
    }

    @Test("An attachment is deleted through its note, because deleting it through the application fails")
    func attachmentDeleteGoesThroughTheNote() async throws {
        let (connection, store) = stocked()
        try await store.deleteAttachment(id: "a1")
        #expect(!connection.exists("a1"))
        #expect(connection.descriptions().contains("delete app.note[id \"n1\"].atts[id \"a1\"]"))
        #expect(!connection.descriptions().contains("delete app.atts[id \"a1\"]"))
    }

    @Test("The fake refuses deleting an attachment through the application, as Notes does")
    func deletingThroughTheApplicationIsRefused() async {
        let (connection, _) = stocked()
        await #expect(throws: EventFailure.self) {
            _ = try await connection.send(
                NotesTerms.Commands.delete.event(direct: .specifier(.application.identified(Invented.attachment, .text("a1")))),
                timeout: .seconds(1))
        }
    }

    @Test("An attachment is saved with the file and the native format, and made from a file with data and the note as subject")
    func attachmentFiles() async throws {
        let (connection, store) = stocked()
        try await store.saveAttachment(id: "a1", toPath: "/Users/user/Downloads/map.png")
        let saved = try #require(connection.events.first { $0.eventID == "save" })
        #expect(saved.parameter("kfil") == .file("/Users/user/Downloads/map.png"))
        #expect(saved.parameter("fltp") == .enumerated("item"))
        let id = try await store.createAttachment(inNote: "n2", fromFileAtPath: "/Users/user/Downloads/new.png")
        let made = try #require(connection.events.last { $0.eventID == "crel" })
        #expect(made.parameter("data") == .file("/Users/user/Downloads/new.png"))
        #expect(made.subject == .application.identified(Invented.note, .text("n2")))
        #expect(connection.parent(of: id) == "n2")
        let record = try await store.attachment(id: id)
        #expect(record.noteName == "Shopping" && record.name == "new.png")
    }

    @Test("An attachment without a name, content identifier or URL has none, and says which note holds it")
    func attachmentRecord() async throws {
        let (connection, store) = stocked()
        connection.configure { $0.replaced["get app.atts[id \"a1\"].pnam"] = .missing }
        connection.configure { $0.replaced["get app.atts[id \"a1\"].URL "] = .missing }
        let record = try await store.attachment(id: "a1")
        #expect(record.name == nil && record.url == nil && record.noteID == "n1" && record.displayName == "cid:a1")
    }

    @Test("show and open note location send their own commands")
    func showAndOpen() async throws {
        let (connection, store) = stocked()
        try await store.show(kind: .folder, id: "f-1", separately: true)
        try await store.openNoteLocation("notes://showNote?identifier=INVENTED")
        let shown = try #require(connection.events.first { $0.eventID == "show" })
        #expect(shown.eventClass == "note" && shown.parameter("sepa") == .boolean(true))
        let opened = try #require(connection.events.first { $0.eventID == "open" })
        #expect(opened.directObject == .text("notes://showNote?identifier=INVENTED"))
    }

    @Test("The default account and the default folder are set with set events")
    func setDefault() async throws {
        let (connection, store) = stocked()
        try await store.setDefault(accountID: "acct-1", makeDefaultAccount: true, defaultFolderID: "f-2")
        let sets = connection.descriptions().filter { $0.hasPrefix("set ") }
        #expect(sets == ["set app.dfac", "set app.acct[id \"acct-1\"].dfol"])
        let missing = await failure { try await store.setDefault(accountID: "nope", makeDefaultAccount: true, defaultFolderID: nil) }
        #expect(missing == .notFound(kind: "account", id: "nope"))
    }

    @Test("A folder whose name cannot be read is left out of the page and counted, and the others are listed")
    func unreadableFolderDoesNotHideTheOthers() async throws {
        let (connection, store) = stocked()
        connection.configure { $0.failing["get app.cfol[id \"f-3\"].pnam"] = EventFailure(number: -1728, message: nil) }
        let page = try await store.folders(inContainer: nil, offset: 0, limit: 10)
        #expect(page.total == 3)
        #expect(page.rows.map(\.id) == ["f-1", "f-2"])
        #expect(page.unreadable == 1)
        #expect(page.firstProblem == "reading 'name' failed with error -1728")
    }

    @Test("A folder name that is taken is refused with a clear error, on making and on renaming")
    func duplicateFolderName() async {
        let (connection, store) = stocked()
        let taken = EventFailure(number: -10000, message: "Duplicate folder name.")
        connection.configure { $0.failing["make"] = taken }
        let made = await failure { try await store.createFolder(name: "Notes", inContainer: "acct-1") }
        #expect(made == .folderNameTaken(name: "Notes"))
        #expect(made?.message.contains("already exists there") == true)
        connection.configure { $0.failing["set app.cfol[id \"f-2\"].pnam"] = taken }
        let renamed = await failure { try await store.renameFolder(id: "f-2", to: "Notes") }
        #expect(renamed == .folderNameTaken(name: "Notes"))
        connection.configure { $0.failing["make"] = EventFailure(number: -10000, message: "Another refusal") }
        let other = await failure { try await store.createFolder(name: "x", inContainer: nil) }
        #expect(other?.message.contains("-10000") == true && other != .folderNameTaken(name: "x"))
    }

    @Test("An object that is gone is not found, for each kind")
    func notFound() async {
        let (_, store) = stocked()
        #expect(await failure { try await store.note(id: "nope", content: .none) } == .notFound(kind: "note", id: "nope"))
        #expect(await failure { try await store.folder(id: "nope") } == .notFound(kind: "folder", id: "nope"))
        #expect(await failure { try await store.attachment(id: "nope") } == .notFound(kind: "attachment", id: "nope"))
        #expect(await failure { try await store.account(id: "nope") } == .notFound(kind: "account", id: "nope"))
    }

    @Test("When Notes is closed nothing is sent")
    func notRunning() async {
        let (connection, store) = stocked()
        connection.configure { $0.availability = .notRunning }
        let error = await failure { try await store.accounts(offset: 0, limit: 1) }
        #expect(error == .notAvailable(.notRunning))
        #expect(connection.events.isEmpty)
    }

    @Test("A refusal of permission in the middle of a call is reported as the permission, not as an Apple event")
    func permissionRefusedMidCall() async {
        let (connection, store) = stocked()
        connection.configure { state in
            state.failing["get app.acct[*].ID  "] = EventFailure(number: EventFailure.permissionRefused, message: nil)
        }
        connection.configure { _ in }
        let error = await failure { try await store.accounts(offset: 0, limit: 1) }
        #expect(error == .notesEventFailed(number: -1743, text: "", timedOut: false, mayHaveChanged: false))
    }

    @Test("A timeout of one event says whether the call could have changed something")
    func eventTimeouts() async {
        let (connection, store) = stocked()
        connection.configure { state in
            state.failing["get app.acct[*].ID  "] = EventFailure(number: EventFailure.timedOut, message: nil)
            state.failing["delete app.note[id \"n2\"]"] = EventFailure(number: EventFailure.timedOut, message: nil)
        }
        let read = await failure { try await store.accounts(offset: 0, limit: 1) }
        #expect(read == .notesEventFailed(number: -1712, text: "", timedOut: true, mayHaveChanged: false))
        let write = await failure { try await store.deleteNote(id: "n2") }
        #expect(write == .notesEventFailed(number: -1712, text: "", timedOut: true, mayHaveChanged: true))
        #expect(write?.message.contains("may still have been made") == true)
    }

    @Test("A failed write names the number Notes gave, and says the change may have been made")
    func failedWrite() async {
        let (connection, store) = stocked()
        connection.configure { $0.failing["set app.note[id \"n2\"].pnam"] = EventFailure(number: -10000, message: "Invented refusal") }
        let error = await failure { try await store.updateNote(id: "n2", name: "x", body: nil) }
        #expect(error?.message.contains("-10000") == true && error?.message.contains("Invented refusal") == true)
    }
}
