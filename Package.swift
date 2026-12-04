// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentPing",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AgentPing", targets: ["AgentPing"]),
    ],
    targets: [
        .executableTarget(
            name: "AgentPing",
            path: "Sources/AgentPing"
        ),
    ]
)
