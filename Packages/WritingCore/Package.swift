// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WritingCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "WritingCore", targets: ["WritingCore"]),
    ],
    targets: [
        .target(name: "WritingCore"),
        .testTarget(name: "WritingCoreTests", dependencies: ["WritingCore"]),
    ]
)
