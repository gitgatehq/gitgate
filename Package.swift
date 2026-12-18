// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GitGate",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.5")
    ],
    targets: [
        .executableTarget(name: "GitGate", dependencies: [.product(name: "Sparkle", package: "Sparkle")]),
        .testTarget(name: "GitGateTests", dependencies: ["GitGate"])
    ]
)
