import Foundation
import Testing

@testable import NotesMCPCore

@Suite("Version agreement")
struct VersionTests {

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/Info.plist"))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        #expect(try manifest()["version"] as? String == NotesMCPServer.version)
        #expect(try infoPlist()["CFBundleShortVersionString"] as? String == NotesMCPServer.version)
    }

    @Test("The manifest states the bounds the server enforces")
    func manifestStatesTheBounds() throws {
        let long = try #require(try manifest()["long_description"] as? String)
        #expect(long.contains("first \(Configuration.textLimit) characters"))
        #expect(long.contains("after \(Configuration.callTimeout.components.seconds) seconds"))
    }

    @Test("The manifest's long description names only tools the server offers")
    func longDescriptionNamesRealTools() throws {
        let long = try #require(try manifest()["long_description"] as? String)
        let offered = Set(ToolCatalog.all().map(\.name))
        let named = long.split(whereSeparator: { !($0.isLetter || $0 == "_") }).map(String.init)
            .filter { $0.hasPrefix("notes_") }
        for name in named { #expect(offered.contains(name), "\(name)") }
    }

    @Test("The README's tool table quotes the first paragraph of every tool's description")
    func readmeQuotesTheDescriptions() throws {
        let readme = try String(contentsOf: Self.repositoryRoot.appending(path: "README.md"), encoding: .utf8)
        for tool in ToolCatalog.all() {
            let first = try #require(tool.description?.components(separatedBy: "\n\n").first)
            #expect(readme.contains("| `\(tool.name)` | \(first) |\n"), "\(tool.name)")
        }
    }

    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifierIsPinned() throws {
        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(NotesMCPServer.name)")
        #expect(plist["CFBundleName"] as? String == NotesMCPServer.name)
        let script = try String(contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        #expect(script.contains("--identifier \"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(NotesMCPServer.name)\""))
    }

    @Test("The entitlements are the App Sandbox, the folders the person chooses, the log folder and Apple events to Notes alone")
    func entitlementsAreExact() throws {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/entitlements.plist"))
        let entitlements = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(entitlements.keys) == [
            "com.apple.security.app-sandbox", "com.apple.security.automation.apple-events",
            "com.apple.security.temporary-exception.apple-events",
            "com.apple.security.files.user-selected.read-write", "com.apple.security.files.bookmarks.app-scope",
            "com.apple.security.temporary-exception.files.home-relative-path.read-write",
        ])
        #expect(entitlements["com.apple.security.temporary-exception.apple-events"] as? [String] == ["com.apple.Notes"])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("Packing checks the sandbox, the tools and Scripting Bridge")
    func packingChecks() throws {
        let script = try String(contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        for step in [
            "scripts/check-no-scripting-bridge.sh", "scripts/check-sandbox.sh", "scripts/check-tools.sh",
        ] {
            #expect(script.contains(step), "\(step)")
        }
    }

    @Test("The package declares no third-party dependency and no setting")
    func noDependencies() throws {
        let package = try String(contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("))
        #expect(!package.contains(".product("))
        #expect(try manifest()["user_config"] == nil)
    }
}
