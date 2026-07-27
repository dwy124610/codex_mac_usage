// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodexIsland",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "CodexIslandCore", targets: ["CodexIslandCore"]),
        .executable(name: "CodexIsland", targets: ["CodexIslandApp"]),
        .executable(name: "CodexIslandSmoke", targets: ["CodexIslandSmoke"]),
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            pkgConfig: "sqlite3",
            providers: [
                .brew(["sqlite3"])
            ]
        ),
        .target(
            name: "CodexIslandCore",
            dependencies: ["CSQLite"],
            path: "Sources/CodexIslandCore"
        ),
        .executableTarget(
            name: "CodexIslandApp",
            dependencies: ["CodexIslandCore"],
            path: "Sources/CodexIslandApp",
            resources: [
                .copy("Resources/zhumi"),
            ]
        ),
        .executableTarget(
            name: "CodexIslandSmoke",
            dependencies: ["CodexIslandCore"],
            path: "Sources/CodexIslandSmoke"
        ),
    ]
)
