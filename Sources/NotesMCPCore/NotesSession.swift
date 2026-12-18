import Foundation

public struct NotesSession: Sendable {
    public let connection: any NotesConnection
    public let eventTimeout: Duration

    public init(connection: any NotesConnection, eventTimeout: Duration = Configuration.eventTimeout) {
        self.connection = connection
        self.eventTimeout = eventTimeout
    }

    func failure(_ failure: EventFailure, writes: Bool) -> ToolError {
        .notesEventFailed(
            number: failure.number, text: failure.message ?? "", timedOut: failure.number == EventFailure.timedOut,
            mayHaveChanged: writes)
    }

    @discardableResult
    func send(_ event: ScriptEvent) async throws -> EventValue {
        try await connection.send(event, timeout: eventTimeout)
    }

    func get(_ target: Specifier) async throws -> EventValue {
        try await send(NotesTerms.Commands.get.event(direct: .specifier(target)))
    }

    func read(_ name: String, _ code: Code, of target: Specifier) async throws -> EventValue {
        do {
            return try await get(target.property(code))
        } catch let failure as EventFailure where !failure.notesAreLost {
            throw ToolError.readFailed(property: name, number: failure.number, detail: failure.message)
        }
    }

    func read(_ term: PropertyTerm, of target: Specifier) async throws -> EventValue {
        try await read(term.name, term.code, of: target)
    }

    func column(_ term: PropertyTerm, of elements: Specifier) async throws -> [EventValue] {
        let reply = try await read(term, of: elements)
        return reply.listValue ?? (reply.isMissing ? [] : [reply])
    }

    func matchingColumn(_ term: PropertyTerm, of elements: Specifier) async throws -> [EventValue] {
        do {
            let reply = try await get(elements.property(term.code))
            return reply.listValue ?? (reply.isMissing ? [] : [reply])
        } catch let failure as EventFailure where failure.isLookupMiss {
            return []
        } catch let failure as EventFailure where !failure.notesAreLost {
            throw ToolError.readFailed(property: term.name, number: failure.number, detail: failure.message)
        }
    }

    func set(_ term: PropertyTerm, of target: Specifier, to value: EventValue) async throws {
        try await send(NotesTerms.Commands.set.event(direct: .specifier(target.property(term.code)), [("to", value)]))
    }

    func specifiers(of reply: EventValue) throws -> [Specifier] {
        switch reply {
        case .missing: return []
        case .specifier(let found): return [found]
        case .list(let items): return try items.flatMap { try specifiers(of: $0) }
        default: throw ToolError.unexpectedReply(property: "an object reference", found: reply.typeName)
        }
    }

    func matching(_ kind: Code, in container: Specifier, where test: Test) async throws -> [Specifier] {
        do {
            return try specifiers(of: try await get(container.whose(kind, test)))
        } catch let failure as EventFailure where failure.isLookupMiss {
            return []
        }
    }
}

extension EventValue {

    var typeName: String {
        switch self {
        case .missing: return "a missing value"
        case .boolean: return "a boolean"
        case .integer: return "an integer"
        case .real: return "a real number"
        case .text: return "text"
        case .date: return "a date"
        case .file: return "a file"
        case .type: return "a type"
        case .enumerated: return "an enumerator"
        case .list: return "a list"
        case .record: return "a record"
        case .specifier: return "an object"
        case .insertion: return "a location"
        case .data(let code, let bytes): return "\(bytes.count) bytes of type '\(code)'"
        }
    }
}

struct Reading: Sendable {
    let name: String
    let code: Code

    init(_ term: PropertyTerm) {
        name = term.name
        code = term.code
    }

    func unexpected(_ value: EventValue) -> ToolError {
        .unexpectedReply(property: name, found: value.typeName)
    }

    func text(_ value: EventValue) throws -> String {
        switch value {
        case .text(let text): return text
        case .missing: return ""
        default: throw unexpected(value)
        }
    }

    func optionalText(_ value: EventValue) throws -> String? {
        switch value {
        case .text(let text): return text.isEmpty ? nil : text
        case .missing: return nil
        default: throw unexpected(value)
        }
    }

    func boolean(_ value: EventValue) throws -> Bool {
        switch value {
        case .boolean(let flag): return flag
        case .missing: return false
        default: throw unexpected(value)
        }
    }

    func optionalDate(_ value: EventValue) throws -> Date? {
        switch value {
        case .date(let moment): return moment
        case .missing: return nil
        default: throw unexpected(value)
        }
    }

    func specifier(_ value: EventValue) throws -> Specifier? {
        switch value {
        case .specifier(let found): return found
        case .missing: return nil
        default: throw unexpected(value)
        }
    }
}
