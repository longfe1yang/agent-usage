// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AgentUsage",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "AgentUsage", targets: ["AgentUsage"])
    ],
    targets: [
        .executableTarget(
            name: "AgentUsage",
            path: "Sources/AgentUsage",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "AgentUsageTests",
            dependencies: ["AgentUsage"],
            path: "Tests/AgentUsageTests"
        )
    ]
)
