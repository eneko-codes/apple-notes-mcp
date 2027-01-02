import Foundation

public enum ToolError: Error, Equatable {
    case notAvailable(NotesAvailability)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case badDate(argument: String, value: String)
    case unknownTool(String)
    case unknownArgument(name: String, tool: String, taken: [String])
    case argumentOfAnotherTool(name: String, tool: String, other: String)
    case notFound(kind: String, id: String)
    case notePasswordProtected(name: String, action: String)
    case confirmationRequired(action: String, consequence: String)
    case fileExists(path: String)
    case fileMissing(path: String)
    case folderMissing(path: String)
    case outsideChosenFolders(String)
    case noFolderChosen
    case noFreeName(name: String)
    case notApplied(what: String)
    case nameMismatch(kind: String, expected: String, present: String)
    case folderNameTaken(name: String)
    case notesEventFailed(number: Int, text: String, timedOut: Bool, mayHaveChanged: Bool)
    case readFailed(property: String, number: Int, detail: String?)
    case unexpectedReply(property: String, found: String)
    case emptyIdentifier(what: String)
    case madeWithoutIdentifier(what: String)
    case changedWhileReading
    case storeFailure(String)
    case aliasNotFollowed(FinderAlias.Problem)
    case timedOut(seconds: Int, readOnly: Bool)

    static let detailWidth = 300

    static func clipped(_ detail: String) -> String {
        detail.count > detailWidth ? String(detail.prefix(detailWidth)) + "…" : detail
    }

    public var message: String {
        switch self {
        case .notAvailable(let state):
            return Self.availabilityMessage(state)

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .badDate(let argument, let value):
            return """
                Argument '\(argument)' is not a date this server accepts: '\(ToolStandard.echo(value))'

                Use a day that exists, written 2026-08-12, 2026-08-12T09:00, or 2026-08-12T09:00:00+02:00.
                """

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArgument(let name, let tool, let taken):
            let list = taken.isEmpty ? "It takes no arguments." : "It takes: \(taken.joined(separator: ", "))."
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool). \(list)"

        case .argumentOfAnotherTool(let name, let tool, let other):
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool): that act is done by \(other). Nothing was changed."

        case .notFound(let kind, let id):
            return """
                No \(kind) has the id '\(ToolStandard.echo(id))'.

                Identifiers can change when an account is resynchronised, and an object deleted since it was listed no longer resolves. List again rather than reusing an earlier id.
                """

        case .notePasswordProtected(let name, let action):
            return """
                '\(ToolStandard.echo(name))' is a password-protected note, so \(action) is refused.

                Notes lists locked notes but will not hand their content to a script. Nothing was changed.
                """

        case .confirmationRequired(let action, let consequence):
            return """
                \(action) requires confirm=true.

                \(consequence) Call again with confirm=true only if that is what is meant.
                """

        case .fileExists(let path):
            return "'\(ToolStandard.echo(path))' already exists. A file is never overwritten: pass a path that does not exist."

        case .fileMissing(let path):
            return "'\(ToolStandard.echo(path))' is not a readable file."

        case .folderMissing(let path):
            return "The folder '\(ToolStandard.echo(path))' does not exist."

        case .outsideChosenFolders(let refusal):
            return refusal + " Notes can use only a file whose access this server can pass on, so nothing was sent to Notes."

        case .noFolderChosen:
            return ChosenFolders.noneChosen(prefix: "notes")

        case .noFreeName(let name):
            return "Every numbered name of '\(ToolStandard.echo(name))' in the chosen folder is taken. Pass file with a name that is free."

        case .notApplied(let what):
            return """
                Notes accepted the request, but \(what) within \(Int(Configuration.settleLimit.components.seconds)) seconds of reading it back.

                Nothing is claimed about the state: the change may still appear or may be partial. Read the object again before repeating the call.
                """

        case .nameMismatch(let kind, let expected, let present):
            return """
                The \(kind) is named '\(ToolStandard.echo(present))', not '\(ToolStandard.echo(expected))'. Nothing was changed.

                expected_name is compared ignoring letter case and surrounding spaces, and is the full name, which a listing may cut. If the id is the one meant, pass the name shown here; if not, look for the right object again.
                """

        case .folderNameTaken(let name):
            return """
                A folder named '\(ToolStandard.echo(name))' already exists there, so Notes refused to make or rename another with that name (error -10000, Duplicate folder name).

                Nothing was changed. Choose another name, or list the folders of that account or folder with notes_list_folders.
                """

        case .notesEventFailed(let number, let text, let timedOut, let mayHaveChanged):
            let what =
                timedOut
                ? "Notes did not answer an Apple event in time (error \(number))."
                : "Notes failed an Apple event (error \(number)\(text.isEmpty ? "" : ": " + Self.clipped(text)))."
            let effect =
                mayHaveChanged
                ? "The change may still have been made: read the object again before repeating anything."
                : "Nothing was changed: this call only reads. Ask for less: pass container_id or a date range to a search, or a smaller limit."
            return "\(what)\n\n\(effect)"

        case .readFailed(let property, let number, let detail):
            let reason = detail.flatMap { $0.isEmpty ? nil : ": " + Self.clipped($0) } ?? ""
            return """
                Notes could not read '\(ToolStandard.echo(property))' (error \(number))\(reason).

                The read failed, so the value is neither empty nor missing: it is unknown. A read changes nothing; if this followed a change, the change may have been made, so read the object again before repeating it.
                """

        case .unexpectedReply(let property, let found):
            return """
                Notes answered '\(ToolStandard.echo(property))' with \(ToolStandard.echo(found)) where another type was expected, so the answer was refused instead of being guessed at.

                A read changes nothing; if this followed a change, the change may have been made, so read the object again before repeating it.
                """

        case .emptyIdentifier(let what):
            return """
                Notes returned no \(ToolStandard.echo(what)) where one must exist, so the answer was refused instead of being shown with an empty value.

                A read changes nothing; if this followed a change, the change may have been made, so read the object again before repeating it. Notes may be busy or the object may have gone: look with the list tools.
                """

        case .madeWithoutIdentifier(let what):
            return """
                Notes was asked to make the \(what) but did not return an identifier for it, so it may exist.

                Look for it before trying again, so a second one is not made.
                """

        case .changedWhileReading:
            return """
                The notes changed while they were being read.

                Nothing was changed by this call. Try again.
                """

        case .aliasNotFollowed(let problem):
            return FinderAlias.explanation(of: problem, chooser: "notes" + ChosenFolders.toolSuffix)

        case .storeFailure(let detail):
            return "Notes returned an error: \(Self.clipped(detail))"

        case .timedOut(let seconds, let readOnly):
            let abandoned = "The call did not finish within \(seconds) seconds and was abandoned."
            if !readOnly {
                return """
                    \(abandoned)

                    Notes had already been asked, and a request it has received cannot be taken back: the change may have been made, or may still be made. Do not repeat the call yet. Read the object again first, so the same change is not made twice.
                    """
            }
            return """
                \(abandoned) This tool only reads, so nothing was changed.

                Notes itself does the reading and may be busy or still synchronising. Ask for less: pass container_id or a date range to a search, or a smaller limit. notes_status says whether Notes still answers at all.
                """
        }
    }
}

extension ToolError {

    static func availabilityMessage(_ state: NotesAvailability) -> String {
        switch state {
        case .ready:
            return "Notes is running and automation is permitted."

        case .notInstalled:
            return """
                Notes.app was not found on this Mac.

                This server drives the Notes app through Apple events; without it there is nothing to talk to.
                """

        case .notRunning:
            return """
                Notes is not running.

                This server never launches it. If the tool workspace_open_application is available, call it with bundleIdentifier com.apple.Notes and repeat this call; otherwise ask the person to open Notes.
                """

        case .consentNotGranted:
            return """
                Automation permission for Notes has not been granted yet.

                macOS raises the dialog the first time this server sends an Apple event. Call a Notes tool and approve "apple-notes-mcp wants to control Notes".
                """

        case .automationDenied:
            return """
                Automation permission for Notes is denied.

                Grant it in System Settings → Privacy & Security → Automation → apple-notes-mcp → Notes, then restart Claude Desktop.
                """
        }
    }
}
