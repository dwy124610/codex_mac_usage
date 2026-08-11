// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodexUsage",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "CodexUsageCore", targets: ["CodexUsageCore"]),
        .executable(name: "CodexUsage", targets: ["CodexUsageApp"]),
        .executable(name: "CodexUsageSmoke", targets: ["CodexUsageSmoke"]),
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            providers: [
                .brew(["sqlite3"])
            ]
        ),
        .target(
            name: "CodexUsageCore",
            dependencies: ["CSQLite"],
            path: "Sources/CodexUsageCore"
        ),
        .executableTarget(
            name: "CodexUsageApp",
            dependencies: ["CodexUsageCore"],
            path: "Sources/CodexUsageApp",
            resources: [
                .copy("Resources/zhumi"),
            ]
        ),
        .executableTarget(
            name: "CodexUsageSmoke",
            dependencies: ["CodexUsageCore"],
            path: "Sources/CodexUsageSmoke"
        ),
    ]
)
