// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentPing",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AgentPing", targets: ["AgentPing"]),
    ],
    targets: [
        .target(
            name: "AgentPingCore",
            path: "Sources/AgentPingCore"
        ),
        .executableTarget(
            name: "AgentPing",
            dependencies: ["AgentPingCore"],
            path: "Sources/AgentPing"
        ),
        .testTarget(
            name: "AgentPingTests",
            dependencies: ["AgentPingCore"],
            path: "Tests/AgentPingTests"
        ),
    ]
)
