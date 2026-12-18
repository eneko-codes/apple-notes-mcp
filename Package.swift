// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-notes-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "NotesMCPCore"),
        .executableTarget(
            name: "apple-notes-mcp",
            dependencies: ["NotesMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "NotesMCPCoreTests", dependencies: ["NotesMCPCore"]),
    ]
)
