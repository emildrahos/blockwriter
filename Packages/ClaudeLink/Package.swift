// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClaudeLink",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "ClaudeLink", targets: ["ClaudeLink"]),
    ],
    targets: [
        .target(name: "ClaudeLink"),
        .testTarget(name: "ClaudeLinkTests", dependencies: ["ClaudeLink"]),
    ]
)
