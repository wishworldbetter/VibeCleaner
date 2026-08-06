// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VibeCleaner",
    // 中文是源语言:代码里的中文串就是 key,英文在各 target 的
    // Resources/Localizable.xcstrings 里补翻译。
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CleanerCore", targets: ["CleanerCore"]),
        .executable(name: "VibeCleaner", targets: ["VibeCleanerApp"]),
    ],
    targets: [
        .target(name: "CleanerCore", resources: [.process("Resources")]),
        .executableTarget(
            name: "VibeCleanerApp",
            dependencies: ["CleanerCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
