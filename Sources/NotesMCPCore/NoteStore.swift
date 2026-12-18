import Foundation

public protocol NoteStore: Sendable {
    func availability() -> NotesAvailability

    func application(selectionOffset: Int, selectionLimit: Int) async throws -> ApplicationRecord
    func setDefault(accountID: String, makeDefaultAccount: Bool, defaultFolderID: String?) async throws

    func accounts(offset: Int, limit: Int) async throws -> Page<AccountRecord>
    func account(id: String) async throws -> AccountRecord

    func folders(inContainer containerID: String?, offset: Int, limit: Int) async throws -> Page<FolderRecord>
    func folder(id: String) async throws -> FolderRecord
    func createFolder(name: String, inContainer containerID: String?) async throws -> String
    func renameFolder(id: String, to name: String) async throws
    func deleteFolder(id: String) async throws

    func notes(
        inContainer containerID: String?, matching filter: NoteFilter, offset: Int, limit: Int
    ) async throws -> Page<NoteRow>
    func note(id: String, content: NoteContent) async throws -> NoteRecord
    func createNote(name: String?, body: String, inContainer containerID: String?) async throws -> String
    func updateNote(id: String, name: String?, body: String?) async throws
    func moveNote(id: String, toContainer containerID: String) async throws
    func deleteNote(id: String) async throws

    func attachments(ofNote id: String, offset: Int, limit: Int) async throws -> Page<AttachmentRecord>
    func attachment(id: String) async throws -> AttachmentRecord
    func saveAttachment(id: String, toPath path: String) async throws
    func createAttachment(inNote id: String, fromFileAtPath path: String) async throws -> String
    func deleteAttachment(id: String) async throws

    func show(kind: ShowKind, id: String, separately: Bool) async throws
    func openNoteLocation(_ location: String) async throws
}
