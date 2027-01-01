import Foundation

enum AttachmentFileName {
    static let longestBytes = 200
    static let mostNumbers = 1000

    static func safe(_ name: String) -> String {
        let replaced = String(
            name.unicodeScalars.map { scalar -> Character in
                scalar == "/" || scalar == ":" || CharacterSet.controlCharacters.contains(scalar) ? "-" : Character(scalar)
            })
        let cleaned = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = cleaned.isEmpty || cleaned.hasPrefix(".") ? "attachment" + cleaned : cleaned
        guard named.utf8.count > longestBytes else { return named }
        let url = URL(fileURLWithPath: named)
        let ending = url.pathExtension.utf8.count <= 16 && !url.pathExtension.isEmpty ? "." + url.pathExtension : ""
        var stem = url.deletingPathExtension().lastPathComponent
        while (stem + ending).utf8.count > longestBytes { stem.removeLast() }
        return stem + ending
    }

    static func numbered(_ name: String, _ number: Int) -> String {
        guard number > 1 else { return name }
        let url = URL(fileURLWithPath: name)
        let ending = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        return "\(url.deletingPathExtension().lastPathComponent) \(number)\(ending)"
    }

    static func freePath(for name: String, in directory: URL, taken: (String) -> Bool) throws -> String {
        let wanted = safe(name)
        for number in 1...mostNumbers {
            let path = directory.appendingPathComponent(numbered(wanted, number), isDirectory: false).path
            if !taken(path) { return path }
        }
        throw ToolError.noFreeName(name: wanted)
    }
}
