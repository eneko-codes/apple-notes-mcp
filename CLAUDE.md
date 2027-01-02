# CLAUDE.md

## Data rule

The server can create, change, move and delete notes, folders and attachments, but no agent working on this repository sends an Apple event to the real Notes, or changes, moves or deletes anything the owner made.

Tests run against fakes: `FakeNoteStore` for the tools and `FakeNotesConnection` for the Apple events, with invented data. Debugging against live data is the owner's call: ask once, as an explicit choice, naming the tools, the data and what would be left behind, and take the gentlest route (read, then your own note named `TESTING: ...` in its first line, removed in the same session).

## The dictionary is the surface

`sdef /System/Applications/Notes.app` is the authority. The server exposes all of it that Notes carries out: the application's `default account` and `selection`, accounts (`default folder`), folders (`make`, writable `name`, `move`, `delete`), notes (`make`, writable `name` and `body`, `move`, `delete`), attachments (`make` with data, `save`, `delete`) and the commands `show` and `open note location`.

There is no tool that moves a folder, and none may be added: moving a folder by an Apple event damages the library, the folder leaves the sidebar and the notes in it are shown under All iCloud but no script finds them any more, even after Notes is reopened. Seen twice, with a nested folder moved to the account and a top-level folder moved into another.

`duplicate` is left out: Notes answers it with -1717 "Notes can not be copied" in every form. Tags, pinned state and checklist state are in no class, so no tool claims them.

`SdefTests` compares every class, property, access, type, enumerator and command code in `NotesDictionary.swift` with the installed dictionary, and fails when a property of the dictionary has no tool.

The server has no logic over Notes' data: search is a `whose` filter that Notes evaluates (`NoteFilter.test`), folders have no paths, and Notes offers no way to add to a note, so `notes_replace_body` replaces the whole body.

## Apple events

`AppleEvents.swift` and `AppleEventDescriptors.swift` build and decode events; `NotesDictionary.swift` holds every code; `NotesSession.swift` sends and reads; `EventNoteStore.swift` is the store behind `NoteStore`. A specifier has no range and no unknown form: the mistake cannot be written.

Every reply's error number is checked. A failed read is `ToolError.readFailed` naming the property and the number; only the missing value `msng` is empty.

An object is addressed by `whose id` first and by `identified` after, and a property of an object property is read in two events: `get container of note`, then `get id of` the reply. A single chained specifier fails with -1728.

An attachment is deleted through its note (`attachment id X of note id Y`); through the application it fails with -10000. Notes lists an attachment of a note twice, so ids are counted once.

Notes shows an attachment made by `make` twice on screen, with one id, and two object characters in the plain text; the server keeps one row per id and says so in the receipt.

A folder whose name cannot be read is left out of a listing and counted, never the cause of the whole page failing.

A locked note is never asked for its text, body or attachments.

`notes_save_attachment` and `notes_create_attachment` hand Notes a path. Notes reaches only a file whose access this server can pass on, which is a file in a folder of `ChosenFolders`; handed any other file it reports no error and makes an empty attachment, so `Arguments.chosenPath` refuses the path first. It follows Finder aliases (`FinderAlias.swift`) before that rule, never the name of a new file, and counts an original outside the chosen folders as unreadable. The server never reads or writes a file's content, only checks that it exists.

After a write the tools read the object again until it shows the change, for at most `Configuration.settleLimit`, and then say that nothing is claimed about its state.

## Changes

- Three files carry the version and must agree: `extension/manifest.json`, `NotesMCPServer.version` and `CFBundleShortVersionString` in `Resources/Info.plist`. `VersionTests` checks it.
- The README's tool table and the manifest's tool list quote the first paragraph of each tool's description, and `VersionTests` checks the README.
- Page and width bounds are constants in `ToolCatalog` and `Configuration`; schemas and notices quote them by interpolation, and `BoundsTests` holds every bound and notice.
