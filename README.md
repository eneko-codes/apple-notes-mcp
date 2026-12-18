# apple-notes-mcp

A local MCP server, written in Swift, that gives Claude the macOS **Notes** app through Apple events. It ships as a Claude extension.

Notes has no framework a separate process can use, so this server builds Apple events in its own process and sends them to Notes.app, with the names of Notes' scripting dictionary (`sdef /System/Applications/Notes.app`): accounts, folders, notes and attachments, their `id`, `name`, `container`, `creation date`, `modification date`, `password protected`, `shared`, and the commands `make`, `move`, `delete`, `save` and `show`. A search is a native filter ("whose") that Notes evaluates. Notes must be running, and this server never launches it. There is no network, no credential and no cloud API.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `notes_status` | Checks whether Notes is running and whether this server may control it, without sending Notes an Apple event. |
| `notes_get_application` | Reads what the person has selected in the Notes window, the names of the selected notes included, and the application's default account. |
| `notes_set_default` | Changes where Notes puts a note made without a location. With make_default_account=true the account becomes the default account of the application; with default_folder_id the folder becomes the default folder of the account named by account_id. Both are Notes settings that last until changed again. |
| `notes_list_accounts` | Lists the Notes accounts, such as iCloud and On My Mac, which are separate stores. |
| `notes_list_folders` | Lists folders: with no container_id, the folders Notes returns for the application as a whole; with it, those directly inside that account or folder. |
| `notes_create_folder` | Adds a new, empty folder to an account or inside another folder. With no container_id Notes decides where it goes. |
| `notes_update_folder` | Sets a folder's name. Nothing else about the folder or its notes changes. A folder cannot be moved from here: moving a folder by an Apple event damages the library. |
| `notes_delete_folder` | Deletes a folder, and with it the notes and folders it holds, password-protected notes included. This server cannot bring them back; whether Notes keeps a copy is Notes' own behaviour. |
| `notes_search` | Finds notes with a filter that Notes itself evaluates (a "whose" clause). container_id limits it to the notes directly in one account or folder; without it every note is searched. query matches a note whose name or plain text contains it; name_contains and plaintext_contains match one property each. The text of a password-protected note is never matched, only its name. Matching is Notes' own: it ignores case but not accents. from_date and to_date bound the date date_field names, both included; one alone runs to the end. |
| `notes_get` | Reads one note: all its properties, and its content as plain text, or as HTML with html=true, which is several times larger. |
| `notes_create` | Adds a new note. With no container_id Notes puts it in its default folder. Notes normally takes the note's name from the first line of its body. |
| `notes_update` | Sets a note's body, its name, or both, setting the body first. A body replaces the whole content of the note, Notes offers no way to add to one, and the previous content cannot be brought back from here. A body given without a name also renames the note: Notes names it by the body's first line. |
| `notes_move` | Moves a note into another folder. Its content is untouched. |
| `notes_delete` | Deletes a note. This server cannot bring it back; whether Notes keeps a copy is Notes' own behaviour. |
| `notes_list_attachments` | Lists what is attached to one note. |
| `notes_save_attachment` | Asks Notes to write one attachment to a new file in ~/Downloads, under the attachment's own name with a number added when that name is taken, or at the path given in file. An existing file is never overwritten. |
| `notes_create_attachment` | Asks Notes to attach a copy of a file in ~/Downloads to a note. The file itself is not changed. Notes shows the attachment twice in the note, with one id, and the text of the note holds two object characters for it. |
| `notes_delete_attachment` | Removes one attachment from its note. This server cannot bring it back. |
| `notes_show` | Changes what the Notes window shows: selects an account, folder, note or attachment given by kind and id, or opens a note URL. With separately=true Notes may open it in a window of its own. Nothing is written to any note. |

Each tool is its own permission switch in Claude, so reading, writing and deleting are chosen separately. Deleting a note, a folder or an attachment requires `confirm=true`. Deleting or moving one also requires `expected_name`, the name it has now, and is refused with both names when it differs. Replacing a note's body with `notes_update` requires both. Every result shows the name of each object beside its id.

## What it can reach

It controls Notes.app and no other application. The first call that sends Notes an Apple event makes macOS ask "apple-notes-mcp wants to control Notes"; the grant is kept under System Settings → Privacy & Security → Automation. `notes_status` reports the state without sending an event and without asking.

It reads and writes `~/Downloads` and no other folder of yours, and only to hand Notes a path: the server checks that a file exists and that Notes wrote one, and never reads or writes a note's attachment itself. It cannot use the network. It runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`.

## Log

Every call is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-notes-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the tool, its effect, the kind of object, the name and id of each object touched (a name is cut to 60 characters), how many there were, the outcome, the kind of error and the duration. A call that deletes is written once before it acts and once after. It never holds the text of a note, a search text or any other argument.

## Install and build

Requirements: macOS 27.0 or later, Swift 6.0 or later (Xcode 27 ships it) and a code signing identity.

Run `./scripts/pack.sh` from the repository folder. It checks that Scripting Bridge is not used, builds the release binary for Apple silicon, takes the icon from the Notes.app installed on this Mac (the icon is never committed), signs the binary with the entitlements, checks the sandbox and the tools, and writes `dist/apple-notes-mcp.mcpb`. Set `MCPB_SIGN_IDENTITY` to the name or hash of your Developer ID Application certificate; unset, it signs ad hoc and macOS asks for permission again after every rebuild. Then open `dist/apple-notes-mcp.mcpb` with Claude Desktop.

Open Notes first, then call `notes_list_accounts` and approve the permission dialog.

```bash
swift build --build-tests
swift test
```

The tests run against an in-memory fake of Notes' replies and need no permission and no running Notes.

## Known limits

- **Seen working against Notes on macOS 27.3 with invented notes:** creating a folder at the top of an account and inside another folder, creating a note, searching by text ignoring case, listing the folders inside a folder, refusing a wrong `expected_name`, replacing a body, attaching a file, listing and saving an attachment to `~/Downloads`, moving a note, renaming and deleting a folder, and reading the application's selection.
- **Not run against Notes yet:** `notes_set_default`, `notes_show`, writing a note's name, deleting a note or an attachment, password-protected and shared notes, how Notes answers a `whose` that matches nothing, whether Notes accepts `save` with the native format, and what Notes does with a URL that is not a note URL.
- **A folder cannot be moved from here.** There is no tool for it: moving a folder by an Apple event removes it from the sidebar, and the notes in it are still shown under All iCloud but no script finds them any more, even after Notes is reopened.
- **An attachment is shown twice.** An attachment added with `notes_create_attachment` appears twice in the note on screen, with one id, and the note's plain text holds two object characters for it. The server keeps one row per id.
- **A folder name that is taken** is refused by Notes (error -10000, Duplicate folder name), and the tool says so.
- **A folder whose name cannot be read** is left out of `notes_list_folders` and counted in the notice, and the other folders are listed.
- **Facts measured with invented notes**, which the code and the fake rely on: reading a property of a property in one specifier (`id of container of note`) fails with -1728, so the object is read first and its properties after; an attachment is deleted through its note, because deleting it through the application fails with -10000; Notes lists an attachment of a note twice; `duplicate` is refused with -1717 "Notes can not be copied", so there is no tool for it; and a file outside `~/Downloads` that Notes cannot read becomes an empty attachment, so only `~/Downloads` is handed over.
- **Text is matched by Notes, which ignores case but not accents:** `CANCIÓN` finds `canción` and `CANCION` does not.
- **Attachments go through `~/Downloads` only.** A file is never overwritten.
- **Searches can be slow.** Notes evaluates the filter over its whole library; a call is abandoned after 120 seconds. Narrow with `container_id` or a date range. `container_id` covers the notes directly in that account or folder.
- **Order.** Accounts, folders, attachments and selected notes come in the order Notes gives them. Notes come most recently modified first, then by id.
- **`notes_get` returns plain text by default.** The same note as HTML is several times larger.
- **A note's name.** Notes normally derives it from the first line of the body; `notes_update` can set `name` itself. A listing cuts a name to 60 characters, so `expected_name` takes the whole name that `notes_get` returns.
- **`notes_update` with a body replaces the whole note, and Notes offers no way to add to one.** To change part of a note, read it, edit it, and send the whole new body. Notes keeps no version history a script can reach, so the previous content cannot be brought back.
- **Tags, pinning and checklist state are not exposed**, and cannot be: Notes' scripting dictionary has no property for any of them.
- **Password-protected notes are listed but unreadable.** No tool here reads their text or attachments, `notes_search` never matches their text, and no tool updates, moves or deletes one.
- **Deleting.** A deleted note goes to Notes' Recently Deleted folder, where `notes_search` still finds it. A note deleted along with its folder was no longer found by this server. This server cannot restore anything.
- **A change Notes shows late.** After a write the server reads the object again for up to 3 seconds; if Notes still shows the old state it says so and claims no state.
- **Identifiers are not durable across a resync.** List again rather than reuse an id from an earlier conversation.

## Licence

MIT.
