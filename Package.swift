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
    dependencies: [
        // 自动更新。二进制 XCFramework,artifact 里自带
        // generate_keys / generate_appcast / sign_update 工具链(发版脚本用)。
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .target(name: "CleanerCore", resources: [.process("Resources")]),
        .executableTarget(
            name: "VibeCleanerApp",
            dependencies: [
                "CleanerCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
