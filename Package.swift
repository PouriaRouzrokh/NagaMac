// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NagaMac",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "NagaCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "nagactl", dependencies: ["NagaCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "NagaMac", dependencies: ["NagaCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "NagaCoreTests", dependencies: ["NagaCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
