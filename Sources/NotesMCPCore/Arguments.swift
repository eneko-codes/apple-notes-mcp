import Foundation
public final class Arguments {
    private let values: [String: Value]
    private let calendar: Calendar
    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?, calendar: Calendar) {
        self.values = values ?? [:]
        self.calendar = calendar
    }
    public func isGiven(_ name: String) -> Bool { given(name) != nil }

    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func requiredString(_ name: String) throws -> String {
        guard given(name) != nil else { throw ToolError.missingArgument(name) }
        guard let text = try optionalString(name) else {
            throw ToolError.badArgument(name: name, reason: "it is empty")
        }
        return text
    }
    public func expectedName(_ name: String = "expected_name") throws -> String {
        guard let raw = given(name) else { throw ToolError.missingArgument(name) }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        return text
    }

    public func requiredBody(_ name: String) throws -> String {
        guard let raw = given(name) else { throw ToolError.missingArgument(name) }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolError.badArgument(
                name: name,
                reason: "it is empty")
        }
        return text
    }

    public func bool(_ name: String) throws -> Bool {
        guard let raw = given(name) else { return false }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }
    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let raw = given(name) else { return fallback }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }
    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: ToolCatalog.offsetRange)
        )
    }
    func choice(_ name: String, among allowed: [String]) throws -> String? {
        guard let raw = try optionalString(name) else { return nil }
        let word = raw.lowercased()
        guard allowed.contains(word) else {
            throw ToolError.badArgument(
                name: name,
                reason: "expected one of: " + allowed.joined(separator: ", ")
                    + "; got '\(ToolStandard.echo(raw))'")
        }
        return word
    }
    public func dateField(_ name: String) throws -> NoteDateField {
        guard let word = try choice(name, among: NoteDateField.allCases.map(\.rawValue)),
            let field = NoteDateField(rawValue: word)
        else { return .modificationDate }
        return field
    }

    public func showKind(_ name: String) throws -> ShowKind {
        guard let word = try choice(name, among: ShowKind.allCases.map(\.rawValue)),
            let kind = ShowKind(rawValue: word)
        else { throw ToolError.missingArgument(name) }
        return kind
    }

    public func optionalBool(_ name: String) throws -> Bool? {
        guard let raw = given(name) else { return nil }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    public func optionalBody(_ name: String) throws -> String? {
        guard given(name) != nil else { return nil }
        return try requiredBody(name)
    }

    public func filePath(_ name: String) throws -> String {
        guard let raw = given(name)?.stringValue else { throw ToolError.missingArgument(name) }
        guard !raw.isEmpty else { throw ToolError.badArgument(name: name, reason: "it is empty") }
        guard !raw.contains("\0") else {
            throw ToolError.badArgument(name: name, reason: "a path cannot contain a null character")
        }
        let path = UserHome.expandingTilde(in: raw)
        guard path.hasPrefix("/") else {
            throw ToolError.badArgument(
                name: name, reason: "an absolute path or one starting with ~/ was expected")
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private func followed(_ path: String, in downloads: URL, forNewFile: Bool) throws -> String {
        let root = downloads.resolvingSymlinksInPath().path
        do {
            return try FinderAlias.following(path, includingLast: !forNewFile) { original in
                let file = URL(fileURLWithPath: original).resolvingSymlinksInPath().path
                return FinderAlias.processCanRead(original) && (file == root || file.hasPrefix(root + "/"))
            }
        } catch let problem as FinderAlias.Problem {
            throw ToolError.aliasNotFollowed(problem)
        }
    }

    public func downloadsPath(_ name: String, in downloads: URL, forNewFile: Bool = false) throws -> String {
        let path = try followed(try filePath(name), in: downloads, forNewFile: forNewFile)
        let file = URL(fileURLWithPath: path)
        let folder = file.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolved = folder.appendingPathComponent(file.lastPathComponent).resolvingSymlinksInPath().path
        guard resolved.hasPrefix(downloads.resolvingSymlinksInPath().path + "/") else {
            throw ToolError.outsideDownloads(path: path)
        }
        return path
    }

    public func optionalDate(_ name: String) throws -> (date: Date, through: Date)? {
        guard let raw = try optionalString(name) else { return nil }
        let refused = ToolError.badDate(argument: name, value: raw)

        let parts = raw.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count <= 2, let day = Self.numbers(parts[0], separatedBy: "-", count: 3...3)
        else { throw refused }
        var asked = DateComponents(year: day[0], month: day[1], day: day[2])
        var zone = calendar.timeZone
        var precision = Calendar.Component.day
        if parts.count == 2 {
            var clock = parts[1]
            if clock.hasSuffix("Z") {
                clock = clock.dropLast()
                zone = .gmt
            } else if let sign = clock.lastIndex(where: { $0 == "+" || $0 == "-" }) {
                guard let offset = Self.numbers(clock[clock.index(after: sign)...], separatedBy: ":", count: 2...2),
                    (0...14).contains(offset[0]), (0...59).contains(offset[1]),
                    let fixed = TimeZone(
                        secondsFromGMT: (clock[sign] == "-" ? -1 : 1) * (offset[0] * 3600 + offset[1] * 60))
                else { throw refused }
                clock = clock[..<sign]
                zone = fixed
            }
            guard let time = Self.numbers(clock, separatedBy: ":", count: 2...3),
                (0...23).contains(time[0]), (0...59).contains(time[1]),
                time.count == 2 || (0...59).contains(time[2])
            else { throw refused }
            asked.hour = time[0]
            asked.minute = time[1]
            asked.second = time.count == 3 ? time[2] : 0
            precision = time.count == 3 ? .second : .minute
        }

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = zone
        guard let date = gregorian.date(from: asked) else { throw refused }
        let found = gregorian.dateComponents([.year, .month, .day], from: date)
        guard found.year == day[0], found.month == day[1], found.day == day[2] else { throw refused }

        let next: Date?
        switch precision {
        case .day: next = gregorian.date(byAdding: .day, value: 1, to: date)
        case .minute: next = date.addingTimeInterval(60)
        default: next = date.addingTimeInterval(1)
        }
        return (date, (next ?? date).addingTimeInterval(-0.001))
    }
    private static func numbers(
        _ text: Substring, separatedBy separator: Character, count: ClosedRange<Int>
    ) -> [Int]? {
        let fields = text.split(separator: separator, omittingEmptySubsequences: false)
        guard count.contains(fields.count) else { return nil }
        var numbers: [Int] = []
        for field in fields {
            guard !field.isEmpty, field.count <= 4, field.allSatisfy({ $0.isASCII && $0.isNumber }),
                let number = Int(field)
            else { return nil }
            numbers.append(number)
        }
        return numbers
    }
}
