// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VibeCleaner",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CleanerCore", targets: ["CleanerCore"]),
        .executable(name: "VibeCleaner", targets: ["VibeCleanerApp"]),
    ],
    targets: [
        .target(name: "CleanerCore"),
        .executableTarget(
            name: "VibeCleanerApp",
            dependencies: ["CleanerCore"]
        ),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"]),
    ]
)
