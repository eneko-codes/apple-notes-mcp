import CoreServices
import Foundation
import Testing

@testable import NotesMCPCore

@Suite("Apple events")
struct AppleEventTests {

    private let folderOfAccount = Specifier.application.identified(NotesTerms.account, .text("acct-1"))
        .identified(NotesTerms.folder, .text("f-1"))

    @Test("A four-character code reads back as the text it was made from")
    func codes() {
        #expect(Code("cfol").description == "cfol")
        #expect(Code("cha ").raw == 0x6368_6120)
    }

    @Test("A specifier is encoded as an object specifier and decoded to the same specifier")
    func specifierRoundTrip() {
        let name = folderOfAccount.identified(NotesTerms.note, .text("n-1")).property(NotesTerms.noteName.code)
        let descriptor = Descriptors.descriptor(for: name)
        #expect(descriptor.descriptorType == DescType(typeObjectSpecifier))
        #expect(Descriptors.value(of: descriptor) == .specifier(name))
    }

    @Test("A whose clause is a test specifier whose comparison reads the property of the examined object")
    func whose() throws {
        let test = Test.allOf([
            .equals(property: NotesTerms.notePasswordProtected.code, value: .boolean(false)),
            .anyOf([
                .compare(property: NotesTerms.noteName.code, comparison: .contains, value: .text("tide")),
                .compare(
                    property: NotesTerms.noteModificationDate.code, comparison: .atMost,
                    value: .date(Date(timeIntervalSince1970: 1_700_000_000))),
            ]),
        ])
        let notes = Specifier.application.whose(NotesTerms.note, test)
        let descriptor = Descriptors.descriptor(for: notes)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("test").raw)
        let logical = try #require(descriptor.forKeyword(AEKeyword(keyAEKeyData)))
        #expect(logical.descriptorType == DescType(typeLogicalDescriptor))
        let terms = try #require(logical.forKeyword(AEKeyword(keyAELogicalTerms)))
        let comparison = try #require(terms.atIndex(1))
        #expect(comparison.descriptorType == DescType(typeCompDescriptor))
        #expect(comparison.forKeyword(AEKeyword(keyAECompOperator))?.enumCodeValue == UInt32(kAEEquals))
        let examined = try #require(comparison.forKeyword(AEKeyword(keyAEObject1)))
        #expect(examined.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeObjectBeingExamined))
        #expect(examined.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == NotesTerms.notePasswordProtected.code.raw)
        #expect(comparison.forKeyword(AEKeyword(keyAEObject2))?.booleanValue == false)
        #expect(Descriptors.value(of: descriptor) == .specifier(notes))
    }

    @Test("Every element of a class and a property of all of them survive the round trip")
    func everyElement() {
        let all = Specifier.application.every(NotesTerms.note).property(NotesTerms.noteID.code)
        let named = Specifier.element(NotesTerms.account, .name("iCloud"), .application)
        let indexed = Specifier.element(NotesTerms.folder, .index(2), .application)
        for specifier in [all, named, indexed] {
            #expect(Descriptors.value(of: Descriptors.descriptor(for: specifier)) == .specifier(specifier))
        }
    }

    @Test("A specifier of a form this server never builds is kept as data, with its type, and never read as a missing value")
    func unknownForm() throws {
        let odd = NSAppleEventDescriptor.record()
        odd.setDescriptor(NSAppleEventDescriptor(typeCode: NotesTerms.note.raw), forKeyword: AEKeyword(keyAEDesiredClass))
        odd.setDescriptor(NSAppleEventDescriptor.null(), forKeyword: AEKeyword(keyAEContainer))
        odd.setDescriptor(NSAppleEventDescriptor(enumCode: Code("rele").raw), forKeyword: AEKeyword(keyAEKeyForm))
        odd.setDescriptor(NSAppleEventDescriptor(int32: 1), forKeyword: AEKeyword(keyAEKeyData))
        let specifier = try #require(odd.coerce(toDescriptorType: DescType(typeObjectSpecifier)))
        guard case .data(let code, _) = Descriptors.value(of: specifier) else {
            Issue.record("an unknown form was read as something else")
            return
        }
        #expect(code == Code(raw: UInt32(typeObjectSpecifier)))
    }

    @Test("The subject travels as the event's subject attribute, the application included")
    func subject() {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.example.absent")
        let event = Descriptors.event(for: ScriptEvent("core", "crel", subject: .application), target: target)
        #expect(event.attributeDescriptor(forKeyword: Code("subj").raw)?.descriptorType == DescType(typeNull))
        let plain = Descriptors.event(for: ScriptEvent("core", "getd"), target: target)
        #expect(plain.attributeDescriptor(forKeyword: Code("subj").raw) == nil)
    }

    @Test("Values round-trip through descriptors, a boolean stays a boolean and an enumeration stays an enumeration", arguments: [
        EventValue.boolean(true), .boolean(false), .integer(42), .integer(-7), .integer(5_000_000_000), .real(1.5),
        .text("Äh ü «ñ»"), .type("note"), .enumerated("item"), .list([.integer(1), .text("x")]),
        .record([RecordField("pnam", .text("n"))]), .file("/Users/user/a.pdf"),
        .data("TIFF", Data([0x49, 0x49, 0x2A, 0x00])),
    ])
    func values(_ value: EventValue) {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: value)) == value)
    }

    @Test("A boolean is a boolean descriptor, and the true and false types read as booleans")
    func booleanDescriptor() {
        #expect(Descriptors.descriptor(for: .boolean(true)).descriptorType == DescType(typeBoolean))
        for (type, expected) in [(typeTrue, true), (typeFalse, false)] {
            let descriptor = NSAppleEventDescriptor(descriptorType: DescType(type), data: nil)
            #expect(descriptor.map(Descriptors.value(of:)) == .boolean(expected))
        }
    }

    @Test("A missing value is encoded as the missing-value type, decoded back, and kept in place inside a list")
    func missing() {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: .missing)) == .missing)
        let list = EventValue.list([.text("a"), .missing, .date(Date(timeIntervalSince1970: 1_800_000_000)), .missing])
        #expect(Descriptors.value(of: Descriptors.descriptor(for: list)) == list)
    }

    @Test("A date carries the moment it was made from")
    func dateDescriptor() {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let descriptor = Descriptors.descriptor(for: .date(moment))
        #expect(descriptor.descriptorType == DescType(typeLongDateTime))
        #expect(Descriptors.value(of: descriptor) == .date(moment))
    }

    @Test("A complete event holds its class, id, target, direct object and parameters")
    func event() {
        let event = NotesTerms.Commands.show.event(
            direct: .specifier(folderOfAccount), [("separately", .boolean(true))])
        let descriptor = Descriptors.event(for: event, target: NSAppleEventDescriptor(bundleIdentifier: "com.apple.Notes"))
        #expect(descriptor.eventClass == Code("note").raw)
        #expect(descriptor.eventID == Code("show").raw)
        #expect(descriptor.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.descriptorType == DescType(typeObjectSpecifier))
        #expect(descriptor.paramDescriptor(forKeyword: Code("sepa").raw)?.booleanValue == true)
    }

    @Test("A file is a file URL descriptor, which is what carries Notes' access to it across the sandbox")
    func fileDescriptor() {
        let descriptor = Descriptors.descriptor(for: .file("/Users/user/Downloads/a.png"))
        #expect(descriptor.descriptorType == DescType(typeFileURL))
        #expect(descriptor.fileURLValue?.path == "/Users/user/Downloads/a.png")
    }

    @Test("An insertion location carries its position and its object")
    func insertion() {
        let value = EventValue.insertion(position: NotesTerms.endOfContainer, of: Specifier.application.every(NotesTerms.note))
        let descriptor = Descriptors.descriptor(for: value)
        #expect(descriptor.descriptorType == DescType(typeInsertionLoc))
        #expect(descriptor.forKeyword(Code("kpos").raw)?.enumCodeValue == Code("end ").raw)
    }

    @Test("Text arrives in every form Notes uses: Unicode, UTF-8, plain, and UTF-16 with a byte order mark")
    func textTypes() throws {
        let words = "Äh ü «ñ»"
        let utf16 = Data(words.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        for (type, data, expected) in [("utxt", utf16, words), ("utf8", Data(words.utf8), words), ("TEXT", Data("plain".utf8), "plain")] {
            let descriptor = try #require(NSAppleEventDescriptor(descriptorType: Code(type).raw, data: data))
            #expect(Descriptors.value(of: descriptor) == .text(expected), "\(type)")
        }
        var bytes: [UInt8] = [0xFF, 0xFE]
        for unit in words.utf16 { bytes += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
        let marked = try #require(NSAppleEventDescriptor(descriptorType: Code("ut16").raw, data: Data(bytes)))
        #expect(Descriptors.value(of: marked) == .text(words))
    }

    @Test("A 64-bit integer keeps all its bits")
    func wideIntegers() {
        var signed: Int64 = 480_000_000_000
        let descriptor = NSAppleEventDescriptor(descriptorType: DescType(typeSInt64), bytes: &signed, length: 8)
        #expect(descriptor.map(Descriptors.value(of:)) == .integer(480_000_000_000))
    }

    @Test("A type nobody decodes keeps its code and its length, so that the caller can refuse it by name")
    func unknownType() throws {
        let descriptor = try #require(NSAppleEventDescriptor(descriptorType: Code("abcd").raw, data: Data(count: 7)))
        let value = Descriptors.value(of: descriptor)
        #expect(value == .data("abcd", Data(count: 7)))
        #expect(value.typeName == "7 bytes of type 'abcd'")
    }
}
