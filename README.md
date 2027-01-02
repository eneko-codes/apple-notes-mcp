# apple-notes-mcp

A local MCP server, written in Swift, that gives Claude the macOS **Notes** app through Apple events. It ships as a Claude extension.

Notes has no framework a separate process can use, so this server builds Apple events in its own process and sends them to Notes.app, with the names of Notes' scripting dictionary (`sdef /System/Applications/Notes.app`): accounts, folders, notes and attachments, their `id`, `name`, `container`, `creation date`, `modification date`, `password protected`, `shared`, and the commands `make`, `move`, `delete`, `save` and `show`. A search is a native filter ("whose") that Notes evaluates. Notes must be running, and this server never launches it. There is no network, no credential and no cloud API.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `notes_status` | Check whether Notes is running, whether this server may control it, and the chosen folders. |
| `notes_choose_folder` | Opens the macOS folder panel, where the person picks the folders this server may use. |
| `notes_get_application` | Read the notes selected in the Notes window and the application's default account. |
| `notes_set_default` | Set the default account of Notes, or the default folder of an account. |
| `notes_list_accounts` | List the Notes accounts. |
| `notes_list_folders` | List the folders of Notes, or those directly inside an account or folder. |
| `notes_create_folder` | Create an empty folder in an account or inside another folder. |
| `notes_rename_folder` | Rename a folder. |
| `notes_delete_folder` | Delete a folder together with the notes and folders it holds. |
| `notes_search` | Search notes by name, text, sharing, protection or date, in all of Notes or in one account or folder. |
| `notes_get` | Read one note's properties and its text, or its HTML. |
| `notes_create` | Create a note from an HTML body, in a folder. |
| `notes_rename` | Rename a note. |
| `notes_replace_body` | Replace the whole content of a note with a new HTML body. |
| `notes_move` | Move a note to another folder. |
| `notes_delete` | Delete a note. |
| `notes_list_attachments` | List the attachments of a note. |
| `notes_save_attachment` | Save an attachment of a note to a new file. |
| `notes_create_attachment` | Attach a copy of a file to a note. |
| `notes_delete_attachment` | Delete an attachment from its note. |
| `notes_show` | Show an account, folder, note or attachment, or open a note URL, in the Notes window. |

Each tool is its own permission switch in Claude, so reading, writing and deleting are chosen separately. Deleting a note, a folder or an attachment requires `confirm=true`. Deleting, moving or renaming one also requires `expected_name`, the name it has now, and is refused with both names when it differs. Renaming a note or a folder, and replacing a note's body with `notes_replace_body`, require `expected_name` too, and the replacement requires `confirm=true`. Every result shows the name of each object beside its id.

## What it can reach

It controls Notes.app and no other application. The first call that sends Notes an Apple event makes macOS ask "apple-notes-mcp wants to control Notes"; the grant is kept under System Settings → Privacy & Security → Automation. `notes_status` reports the state without sending an event and without asking.

It reaches only the folders you choose, in the macOS folder panel that `notes_choose_folder` opens; no folder is written into its code or its entitlements. A chosen folder is open to the server with everything inside it, for reading and for new files, so choose the narrowest one that holds what you need. The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-notes-mcp/Data/Library/Application Support` and restart Claude.

It uses them only to hand Notes a path: the server checks that a file exists and that Notes wrote one, and never reads or writes a note's attachment itself. An attachment saved without `file` goes into the folder chosen last. A call for a file outside the chosen folders (links and `..` resolved) is refused before an event is sent, and says to call `notes_choose_folder`, which opens the panel at that file's folder. A Finder alias in such a path is followed to its original, which has to be in a chosen folder too, and the result says so.

It cannot use the network. It runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`.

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

- **Seen working against Notes on macOS 27.3 with invented notes:** creating a folder at the top of an account and inside another folder, creating a note, searching by text ignoring case, listing the folders inside a folder, refusing a wrong `expected_name`, replacing a body, attaching a file, listing and saving an attachment to the Downloads folder, when the server held a fixed access to it, moving a note, renaming and deleting a folder, and reading the application's selection.
- **Not run against Notes yet:** `notes_set_default`, `notes_show`, writing a note's name, deleting a note or an attachment, password-protected and shared notes, how Notes answers a `whose` that matches nothing, whether Notes accepts `save` with the native format, and what Notes does with a URL that is not a note URL.
- **A folder cannot be moved from here.** There is no tool for it: moving a folder by an Apple event removes it from the sidebar, and the notes in it are still shown under All iCloud but no script finds them any more, even after Notes is reopened.
- **An attachment is shown twice.** An attachment added with `notes_create_attachment` appears twice in the note on screen, with one id, and the note's plain text holds two object characters for it. The server keeps one row per id.
- **A folder name that is taken** is refused by Notes (error -10000, Duplicate folder name), and the tool says so.
- **A folder whose name cannot be read** is left out of `notes_list_folders` and counted in the notice, and the other folders are listed.
- **Facts measured with invented notes**, which the code and the fake rely on: reading a property of a property in one specifier (`id of container of note`) fails with -1728, so the object is read first and its properties after; an attachment is deleted through its note, because deleting it through the application fails with -10000; Notes lists an attachment of a note twice; `duplicate` is refused with -1717 "Notes can not be copied", so there is no tool for it; and a file whose access this server cannot pass on becomes an empty attachment, so only a file in a chosen folder is handed over.
- **Text is matched by Notes, which ignores case but not accents:** `CANCIÓN` finds `canción` and `CANCION` does not.
- **Attachments go through the chosen folders only.** A file is never overwritten. Attaching from and saving to a folder chosen in the panel was not run against Notes.
- **Searches can be slow.** Notes evaluates the filter over its whole library; a call is abandoned after 120 seconds. Narrow with `container_id` or a date range. `container_id` covers the notes directly in that account or folder.
- **Order.** Accounts, folders, attachments and selected notes come in the order Notes gives them. Notes come most recently modified first, then by id.
- **`notes_get` returns plain text by default.** The same note as HTML is several times larger.
- **A note's name.** Notes normally derives it from the first line of the body; `notes_rename` sets `name` itself. A listing cuts a name to 60 characters, so `expected_name` takes the whole name that `notes_get` returns.
- **`notes_replace_body` replaces the whole note, and Notes offers no way to add to one.** To change part of a note, read it, edit it, and send the whole new body. Notes keeps no version history a script can reach, so the previous content cannot be brought back.
- **Tags, pinning and checklist state are not exposed**, and cannot be: Notes' scripting dictionary has no property for any of them.
- **Password-protected notes are listed but unreadable.** No tool here reads their text or attachments, `notes_search` never matches their text, and no tool renames, replaces, moves or deletes one.
- **Deleting.** A deleted note goes to Notes' Recently Deleted folder, where `notes_search` still finds it. A note deleted along with its folder was no longer found by this server. This server cannot restore anything.
- **A change Notes shows late.** After a write the server reads the object again for up to 3 seconds; if Notes still shows the old state it says so and claims no state.
- **Identifiers are not durable across a resync.** List again rather than reuse an id from an earlier conversation.

## Licence

MIT.
