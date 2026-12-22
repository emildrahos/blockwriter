// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AILink",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "AILink", targets: ["AILink"]),
    ],
    targets: [
        .target(name: "AILink"),
        .testTarget(name: "AILinkTests", dependencies: ["AILink"]),
    ]
)
