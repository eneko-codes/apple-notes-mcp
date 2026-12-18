import Foundation
import Synchronization

@testable import NotesMCPCore

func describe(_ value: EventValue) -> String {
    switch value {
    case .text(let text): return "\"\(text)\""
    case .integer(let number): return "\(number)"
    case .real(let number): return "\(number)"
    case .boolean(let flag): return "\(flag)"
    case .enumerated(let code): return "\(code)"
    case .date(let moment): return "date \(Int(moment.timeIntervalSince1970))"
    case .specifier(let specifier): return describe(specifier)
    case .type(let code): return "type \(code)"
    case .file(let path): return "file \(path)"
    case .list(let items): return "{" + items.map(describe).joined(separator: ", ") + "}"
    case .record(let fields): return "{" + fields.map { "\($0.key): \(describe($0.value))" }.joined(separator: ", ") + "}"
    case .insertion(let position, let specifier): return "\(position) of \(describe(specifier))"
    case .missing: return "missing"
    case .data(let code, let bytes): return "\(bytes.count) bytes of \(code)"
    }
}

func describe(_ test: Test) -> String {
    switch test {
    case .compare(let property, let comparison, let value):
        let symbol: String
        switch comparison {
        case .equals: symbol = "="
        case .atLeast: symbol = ">="
        case .atMost: symbol = "<="
        case .contains: symbol = "~"
        }
        return "\(property)\(symbol)\(describe(value))"
    case .allOf(let terms): return terms.map(describe).joined(separator: " and ")
    case .anyOf(let terms): return terms.map(describe).joined(separator: " or ")
    }
}

func describe(_ specifier: Specifier) -> String {
    switch specifier {
    case .application:
        return "app"
    case .property(let code, let container):
        return "\(describe(container)).\(code)"
    case .element(let kind, let selector, let container):
        let chosen: String
        switch selector {
        case .index(let position): chosen = "[\(position)]"
        case .all: chosen = "[*]"
        case .name(let name): chosen = "[\"\(name)\"]"
        case .identifier(let value): chosen = "[id \(describe(value))]"
        case .test(let test): chosen = "[whose \(describe(test))]"
        }
        return "\(describe(container)).\(kind)\(chosen)"
    }
}

enum WhoseMiss: Sendable {
    case empty
    case missing
    case error
}

final class FakeNotesConnection: NotesConnection, @unchecked Sendable {

    struct Object {
        var kind: Code
        var id: String
        var parent: String?
        var values: [Code: EventValue]
    }

    struct State {
        var availability = NotesAvailability.ready
        var events: [ScriptEvent] = []
        var objects: [Object] = []
        var defaultAccount: String?
        var selection: [String] = []
        var counter = 0
        var refused: [Code: Int] = [:]
        var replaced: [String: EventValue] = [:]
        var failing: [String: EventFailure] = [:]
        var whoseMiss = WhoseMiss.error
        var repeatsAttachments = false
        var made: EventValue?
    }

    private let state = Mutex(State())

    var events: [ScriptEvent] { state.withLock { $0.events } }

    func availability() -> NotesAvailability { state.withLock { $0.availability } }

    func configure(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    func descriptions() -> [String] { events.map(key) }

    func key(_ event: ScriptEvent) -> String {
        let verb: String
        switch "\(event.eventClass)\(event.eventID)" {
        case "coregetd": verb = "get"
        case "coresetd": verb = "set"
        case "corecrel": verb = "make"
        case "coredelo": verb = "delete"
        case "coremove": verb = "move"
        case "coresave": verb = "save"
        case "noteshow": verb = "show"
        case "noteopen": verb = "open"
        default: verb = "\(event.eventClass)\(event.eventID)"
        }
        guard let direct = event.directObject else { return verb }
        return "\(verb) \(describe(direct))"
    }

    func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        let outcome: Result<EventValue, EventFailure> = state.withLock { state in
            state.events.append(event)
            let name = key(event)
            if let failure = state.failing[name] { return .failure(failure) }
            if let value = state.replaced[name] { return .success(value) }
            do { return .success(try Self.answer(event, &state)) } catch let failure as EventFailure { return .failure(failure) } catch {
                return .failure(EventFailure(number: -1, message: nil))
            }
        }
        return try outcome.get()
    }

    @discardableResult
    func add(
        _ kind: Code, id: String, in parent: String? = nil, _ values: [Code: EventValue] = [:]
    ) -> String {
        state.withLock { state in
            state.objects.append(Object(kind: kind, id: id, parent: parent, values: values))
            return id
        }
    }

    func values(of id: String) -> [Code: EventValue] {
        state.withLock { $0.objects.first { $0.id == id }?.values ?? [:] }
    }

    func exists(_ id: String) -> Bool { state.withLock { state in state.objects.contains { $0.id == id } } }

    func parent(of id: String) -> String? { state.withLock { $0.objects.first { $0.id == id }?.parent } }

    func reads(of property: Code) -> [String] {
        events.map(key).filter { $0.hasPrefix("get ") && $0.hasSuffix(".\(property)") }
    }

    static func reference(_ object: Object) -> EventValue {
        .specifier(.application.identified(object.kind, .text(object.id)))
    }

    struct Failure: Error {}

    private static func answer(_ event: ScriptEvent, _ state: inout State) throws -> EventValue {
        switch "\(event.eventClass)\(event.eventID)" {
        case "coregetd": return try get(event, state)
        case "coresetd": return try set(event, &state)
        case "corecrel": return try make(event, &state)
        case "coredelo": return try delete(event, &state)
        case "coremove": return try move(event, &state)
        case "coresave", "noteshow", "noteopen": return .missing
        default: throw EventFailure(number: -1708, message: nil)
        }
    }

    private enum Resolved {
        case application
        case one(Object)
        case many([Object])
        case value(EventValue)
        case values([EventValue])
    }

    private static let noSuchObject = EventFailure(number: EventFailure.noSuchObject, message: nil)

    private static func children(of container: Resolved, kind: Code, _ state: State) throws -> [Object] {
        switch container {
        case .application: return state.objects.filter { $0.kind == kind || (kind == NotesTerms.folder && $0.kind == NotesTerms.folderSynonym) }
        case .one(let parent):
            var found = state.objects.filter { $0.parent == parent.id && $0.kind == kind }
            if kind == NotesTerms.attachment, state.repeatsAttachments { found += found }
            return found
        default: throw noSuchObject
        }
    }

    private static func evaluate(_ test: Test, on object: Object) -> Bool {
        switch test {
        case .allOf(let terms): return terms.allSatisfy { evaluate($0, on: object) }
        case .anyOf(let terms): return terms.contains { evaluate($0, on: object) }
        case .compare(let property, let comparison, let wanted):
            let held = object.values[property] ?? .missing
            switch (comparison, held, wanted) {
            case (.equals, _, _): return held == wanted
            case (.contains, .text(let text), .text(let part)): return text.range(of: part, options: .caseInsensitive) != nil
            case (.atLeast, .date(let moment), .date(let bound)): return moment >= bound
            case (.atMost, .date(let moment), .date(let bound)): return moment <= bound
            default: return false
            }
        }
    }

    private static func resolve(_ specifier: Specifier, _ state: State) throws -> Resolved {
        switch specifier {
        case .application:
            return .application
        case .element(let kind, let selector, let container):
            let owner = try resolve(container, state)
            let candidates = try children(of: owner, kind: kind, state)
            switch selector {
            case .all:
                return .many(candidates)
            case .identifier(let identifier):
                guard case .text(let id) = identifier, let found = candidates.first(where: { $0.id == id }) else {
                    throw noSuchObject
                }
                return .one(found)
            case .index(let position):
                guard candidates.indices.contains(position - 1) else { throw EventFailure(number: -1719, message: nil) }
                return .one(candidates[position - 1])
            case .name(let name):
                guard let found = candidates.first(where: { $0.values["pnam"] == .text(name) }) else { throw noSuchObject }
                return .one(found)
            case .test(let test):
                let matched = candidates.filter { evaluate(test, on: $0) }
                if matched.isEmpty {
                    switch state.whoseMiss {
                    case .empty: return .many([])
                    case .missing: return .value(.missing)
                    case .error: throw noSuchObject
                    }
                }
                return .many(matched)
            }
        case .property(let code, let container):
            if case .property = container { throw noSuchObject }
            if let number = state.refused[code] { throw EventFailure(number: number, message: nil) }
            let owner = try resolve(container, state)
            switch owner {
            case .application:
                switch code {
                case "dfac":
                    return .value(
                        state.objects.first { $0.id == state.defaultAccount }.map(reference) ?? .missing)
                case "seln":
                    return .value(
                        .list(state.selection.compactMap { id in state.objects.first { $0.id == id }.map(reference) }))
                default: throw noSuchObject
                }
            case .one(let object): return .value(try value(of: code, in: object, state))
            case .many(let objects): return .values(try objects.map { try value(of: code, in: $0, state) })
            default: throw noSuchObject
            }
        }
    }

    private static func value(of code: Code, in object: Object, _ state: State) throws -> EventValue {
        if code == "cntr" {
            guard let parent = object.parent, let owner = state.objects.first(where: { $0.id == parent }) else { return .missing }
            return reference(owner)
        }
        if code == "dfol" { return object.values[code] ?? .missing }
        if object.kind == NotesTerms.note, object.values["pwpr"] == .boolean(true), code == "text" || code == "body" {
            throw EventFailure(number: -10000, message: "Notes will not give the text of a locked note")
        }
        return object.values[code] ?? .missing
    }

    private static func get(_ event: ScriptEvent, _ state: State) throws -> EventValue {
        guard case .specifier(let target)? = event.directObject else { throw EventFailure(number: -1708, message: nil) }
        switch try resolve(target, state) {
        case .application: return .missing
        case .one(let object): return reference(object)
        case .many(let objects): return .list(objects.map(reference))
        case .value(let value): return value
        case .values(let values): return .list(values)
        }
    }

    private static func set(_ event: ScriptEvent, _ state: inout State) throws -> EventValue {
        guard case .specifier(.property(let code, let container))? = event.directObject,
            let value = event.parameter("data")
        else { throw EventFailure(number: -1708, message: nil) }
        switch try resolve(container, state) {
        case .application:
            if code == "dfac", case .specifier(.element(_, .identifier(.text(let id)), _)) = value { state.defaultAccount = id }
            return .missing
        case .one(let object):
            guard let index = state.objects.firstIndex(where: { $0.id == object.id }) else { throw noSuchObject }
            state.objects[index].values[code] = value
            if code == "body", case .text(let html) = value {
                let text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                state.objects[index].values["text"] = .text(text)
                state.objects[index].values["pnam"] = .text(String(text.split(separator: "\n").first ?? ""))
            }
            return .missing
        default: throw noSuchObject
        }
    }

    private static func make(_ event: ScriptEvent, _ state: inout State) throws -> EventValue {
        guard case .type(let kind)? = event.parameter("kocl"), case .insertion(_, let place)? = event.parameter("insh"),
            case .element(_, _, let container) = place, event.subject != nil
        else { throw EventFailure(number: -10000, message: "make needs the new class, a place and a subject") }
        var parent: String?
        switch try resolve(container, state) {
        case .one(let owner): parent = owner.id
        case .application:
            let account = state.objects.first { $0.id == state.defaultAccount }
            parent = kind == NotesTerms.folder ? account?.id : state.objects.first { $0.parent == account?.id && $0.kind == NotesTerms.folder }?.id
        default: throw noSuchObject
        }
        state.counter += 1
        var values: [Code: EventValue] = [:]
        if case .record(let fields)? = event.parameter("prdt") { for field in fields { values[field.key] = field.value } }
        if case .file(let path)? = event.parameter("data") {
            values["pnam"] = .text(URL(fileURLWithPath: path).lastPathComponent)
            values["cid "] = .text("cid:\(state.counter)")
        }
        if case .text(let html)? = values["body"] {
            let text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            values["text"] = .text(text)
            if values["pnam"] == nil { values["pnam"] = .text(text) }
        }
        let identifier = "x-coredata://INVENTED/\(kind)/p\(900 + state.counter)"
        values["ID  "] = .text(identifier)
        values["pwpr"] = values["pwpr"] ?? .boolean(false)
        values["shrd"] = .boolean(false)
        let moment = EventValue.date(Date(timeIntervalSince1970: 1_800_000_000))
        values["ascd"] = moment
        values["asmo"] = moment
        let object = Object(kind: kind, id: identifier, parent: parent, values: values)
        if let made = state.made { return made }
        state.objects.append(object)
        return reference(object)
    }

    private static func delete(_ event: ScriptEvent, _ state: inout State) throws -> EventValue {
        guard case .specifier(let target)? = event.directObject, case .one(let object) = try resolve(target, state)
        else { throw EventFailure(number: -1708, message: nil) }
        if object.kind == NotesTerms.attachment, target.kind == NotesTerms.attachment,
            case .element(_, _, .application) = target
        {
            throw EventFailure(number: -10000, message: "An attachment is deleted through its note")
        }
        var gone: Set = [object.id]
        var grew = true
        while grew {
            let before = gone.count
            for candidate in state.objects where candidate.parent.map(gone.contains) == true { gone.insert(candidate.id) }
            grew = gone.count > before
        }
        state.objects.removeAll { gone.contains($0.id) }
        return .missing
    }

    private static func move(_ event: ScriptEvent, _ state: inout State) throws -> EventValue {
        guard case .specifier(let target)? = event.directObject, case .one(let object) = try resolve(target, state),
            case .specifier(let destination)? = event.parameter("insh"), case .one(let owner) = try resolve(destination, state),
            let index = state.objects.firstIndex(where: { $0.id == object.id })
        else { throw EventFailure(number: -1708, message: nil) }
        state.objects[index].parent = owner.id
        return .missing
    }
}

enum Invented {
    static let account: Code = NotesTerms.account
    static let folder: Code = NotesTerms.folder
    static let note: Code = NotesTerms.note
    static let attachment: Code = NotesTerms.attachment

    static let moment = Date(timeIntervalSince1970: 1_700_000_000)

    static func library(_ connection: FakeNotesConnection) {
        connection.add(account, id: "acct-1", ["pnam": .text("iCloud"), "upgr": .boolean(true), "ID  ": .text("acct-1")])
        connection.add(
            folder, id: "f-1", in: "acct-1", ["pnam": .text("Notes"), "shrd": .boolean(false), "ID  ": .text("f-1")])
        connection.add(
            folder, id: "f-2", in: "acct-1", ["pnam": .text("Archive"), "shrd": .boolean(false), "ID  ": .text("f-2")])
        connection.add(
            folder, id: "f-3", in: "f-2", ["pnam": .text("Old"), "shrd": .boolean(true), "ID  ": .text("f-3")])
        connection.add(
            note, id: "n1", in: "f-1",
            [
                "pnam": .text("Tide tables"), "ID  ": .text("n1"), "text": .text("High water at 04:12"),
                "body": .text("<div>High water at 04:12</div>"), "ascd": .date(moment), "asmo": .date(moment),
                "pwpr": .boolean(false), "shrd": .boolean(false),
            ])
        connection.add(
            note, id: "n2", in: "f-1",
            [
                "pnam": .text("Shopping"), "ID  ": .text("n2"), "text": .text("bread, olives"),
                "body": .text("<div>bread, olives</div>"), "ascd": .date(moment),
                "asmo": .date(moment.addingTimeInterval(-3600)), "pwpr": .boolean(false), "shrd": .boolean(false),
            ])
        connection.add(
            note, id: "n3", in: "f-2",
            [
                "pnam": .text("Sealed"), "ID  ": .text("n3"), "text": .text("never read"), "body": .text("never read"),
                "ascd": .date(moment), "asmo": .date(moment.addingTimeInterval(-7200)), "pwpr": .boolean(true),
                "shrd": .boolean(false),
            ])
        connection.add(
            attachment, id: "a1", in: "n1",
            [
                "pnam": .text("map.png"), "ID  ": .text("a1"), "cid ": .text("cid:a1"), "ascd": .date(moment),
                "asmo": .date(moment), "URL ": .missing, "shrd": .boolean(false),
            ])
        connection.configure {
            $0.defaultAccount = "acct-1"
            $0.selection = ["n1"]
        }
        connection.configure { state in
            if let index = state.objects.firstIndex(where: { $0.id == "acct-1" }) {
                state.objects[index].values["dfol"] = .specifier(.application.identified(folder, .text("f-1")))
            }
        }
    }

    static func store(_ connection: FakeNotesConnection) -> EventNoteStore {
        EventNoteStore(connection: connection, eventTimeout: .seconds(1))
    }
}
