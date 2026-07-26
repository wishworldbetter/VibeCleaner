// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VibeCleaner",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CleanerCore", targets: ["CleanerCore"]),
        .executable(name: "VibeCleaner", targets: ["VibeCleanerApp"]),
    ],
    targets: [
        .target(name: "CleanerCore"),
        .executableTarget(
            name: "VibeCleanerApp",
            dependencies: ["CleanerCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
