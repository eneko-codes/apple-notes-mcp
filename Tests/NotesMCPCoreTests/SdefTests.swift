import Foundation
import Testing

@testable import NotesMCPCore

@Suite("The dictionary of the installed Notes", .enabled(if: SdefModel.locate() != nil, "Notes is not installed here"))
struct SdefTests {

    private static let model: SdefModel? = {
        guard let url = SdefModel.locate() else { return nil }
        return try? SdefModel.load(url)
    }()

    private func dictionary() throws -> SdefModel {
        try #require(Self.model, "the scripting dictionary of Notes could not be read")
    }

    @Test("Every class this server names has the four-character code the dictionary gives it")
    func classCodes() throws {
        let sdef = try dictionary()
        for (name, code) in NotesTerms.classes {
            #expect(sdef.classes[name]?.code == code.description, "class \(name)")
        }
        #expect(NotesTerms.folderSynonym.description == "asdr")
    }

    @Test("Every command is in the dictionary with its event class, event id and each parameter's code")
    func commands() throws {
        let sdef = try dictionary()
        for command in NotesTerms.Commands.all {
            let code = command.eventClass.description + command.eventID.description
            if command.name == "get" || command.name == "set" {
                #expect(sdef.commands.allSatisfy { $0.name != command.name } && ["coregetd", "coresetd"].contains(code))
                continue
            }
            let found = try #require(
                sdef.commands.first { $0.name == command.name && $0.code == code }, "no command \(command.name) \(code)")
            for (name, parameterCode) in command.parameters {
                #expect(
                    found.parameters.contains { $0.name == name && $0.code == parameterCode.description },
                    "command \(command.name) parameter \(name)")
            }
        }
    }

    @Test("Every element this server reaches through a container is an element of that container")
    func elements() throws {
        let sdef = try dictionary()
        for (owner, element) in NotesTerms.elementTerms {
            #expect(sdef.holdsElement(element, in: owner), "\(owner) has no element \(element)")
        }
    }

    private func kind(_ term: PropertyTerm, matches found: SdefProperty) -> Bool {
        switch term.kind {
        case .text: return found.types == ["text"] && !found.isList
        case .boolean: return found.types == ["boolean"] && !found.isList
        case .date: return found.types == ["date"] && !found.isList
        case .reference(let name): return found.types == [name] && !found.isList
        case .referenceList(let name): return found.types == [name] && found.isList
        case .oneOf(let names): return found.types == names && !found.isList
        }
    }

    @Test("Every property the store reads or sets by code is on its class with the code, the type and the access of the dictionary")
    func propertyTerms() throws {
        let sdef = try dictionary()
        for term in NotesTerms.propertyTerms {
            guard let found = sdef.property(term.name, of: term.owner) else {
                Issue.record("\(term.owner) has no property \(term.name)")
                continue
            }
            #expect(found.code == term.code.description, "\(term.owner).\(term.name): code")
            #expect(!found.readOnly == term.writable, "\(term.owner).\(term.name): writable")
            #expect(kind(term, matches: found), "\(term.owner).\(term.name): type \(found.types) list \(found.isList)")
            #expect(!found.hidden, "\(term.owner).\(term.name) is hidden")
        }
        #expect(NotesTerms.propertyTerms.count == 27)
    }

    @Test("The save format enumeration and its one case are the dictionary's")
    func saveFormat() throws {
        let sdef = try dictionary()
        let format = try #require(sdef.enumerations["saveable file format"])
        #expect(format.code == "savf")
        #expect(format.cases.contains { $0.name == "native format" && $0.code == NotesTerms.nativeFormat.description })
    }

    private func shownFields() throws -> String {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/NotesMCPCore")
        return try ["Format.swift", "Dispatch.swift"].map {
            try String(contentsOf: sources.appending(path: $0), encoding: .utf8)
        }.joined(separator: "\n")
    }

    @Test("Every non-hidden property of the dictionary's classes is exposed by a tool, or named here as left out")
    func nothingIsLeftOut() throws {
        let sdef = try dictionary()
        let answered: [String: String] = ["plaintext": "text"]
        let text = ToolCatalog.all().map { tool -> String in
            let arguments = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.joined(separator: " ")
            return arguments
        }.joined(separator: "\n") + "\n" + (try shownFields())
        var missing: [String] = []
        for owner in ["application", "account", "folder", "note", "attachment"] {
            for declaring in sdef.chain(of: owner) {
                for property in declaring.properties where !property.hidden {
                    let label = "\(declaring.name).\(property.name)"
                    let leftOut: Set = ["application.name", "application.frontmost", "application.version"]
                    let word = answered[property.name] ?? property.name.replacingOccurrences(of: " ", with: "_")
                    if !leftOut.contains(label) && !text.contains(word) { missing.append(label) }
                }
            }
        }
        #expect(missing.isEmpty, "properties of the dictionary that no tool exposes: \(missing)")
    }

    @Test("The commands this server leaves out are known, and none has a tool")
    func commandsLeftOut() throws {
        let sdef = try dictionary()
        let used = Set(NotesTerms.Commands.all.map(\.name))
        let leftOut = Set(sdef.commands.map(\.name)).subtracting(used)
        #expect(leftOut == ["open", "close", "print", "quit", "count", "duplicate", "exists"])
        #expect(!ToolCatalog.all().contains { $0.name.contains("duplicate") })
    }
}
