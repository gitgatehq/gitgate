// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GitGate",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "GitGate"),
        .testTarget(name: "GitGateTests", dependencies: ["GitGate"])
    ]
)
