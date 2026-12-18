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

    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        for tool in listed { #expect((tool["description"] as? String)?.isEmpty == false) }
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

    @Test("The entitlements are the App Sandbox, Downloads, the log folder and Apple events to Notes alone")
    func entitlementsAreExact() throws {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/entitlements.plist"))
        let entitlements = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(entitlements.keys) == [
            "com.apple.security.app-sandbox", "com.apple.security.automation.apple-events",
            "com.apple.security.temporary-exception.apple-events",
            "com.apple.security.files.downloads.read-write",
            "com.apple.security.temporary-exception.files.home-relative-path.read-write",
        ])
        #expect(entitlements["com.apple.security.temporary-exception.apple-events"] as? [String] == ["com.apple.Notes"])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("Packing prepares the icon, and checks the sandbox, the tools and Scripting Bridge")
    func packingChecks() throws {
        let script = try String(contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        for step in [
            "APPLICATION=\"/System/Applications/Notes.app\"",
            "scripts/prepare-icon.sh\" Resources/icon.png extension/icon.png \"$APPLICATION\"",
            "scripts/check-no-scripting-bridge.sh", "scripts/check-sandbox.sh", "scripts/check-tools.sh",
        ] {
            #expect(script.contains(step), "\(step)")
        }
    }

    @Test("The version is 1.0.0 and no text names an earlier one")
    func firstVersion() throws {
        #expect(NotesMCPServer.version == "1.0.0")
        let readme = try String(contentsOf: Self.repositoryRoot.appending(path: "README.md"), encoding: .utf8)
        let long = try #require(try manifest()["long_description"] as? String)
        for text in [readme, long, NotesMCPServer.instructions] + ToolCatalog.all().compactMap(\.description) {
            #expect(!text.lowercased().contains("previous version") && !text.lowercased().contains("earlier version"))
        }
    }

    @Test("The package requires macOS 27.0")
    func minimumSystem() throws {
        let package = try String(contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(package.contains(".macOS(\"27.0\")"))
    }

    @Test("The package declares no third-party dependency and no setting")
    func noDependencies() throws {
        let package = try String(contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("))
        #expect(!package.contains(".product("))
        #expect(try manifest()["user_config"] == nil)
    }
}
