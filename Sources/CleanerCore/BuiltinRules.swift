import Foundation

/// 内置清理规则。模式以 `/*` 结尾的按子项清理(保留父目录),
/// 其余整目录删除(相关工具会自动重建)。
public enum BuiltinRules {
    public static let all: [CleanRule] =
        xcode + packageManagers + tools + runtimeDownloads + code + system

    // MARK: - Xcode 与模拟器

    public static let xcode: [CleanRule] = [
        CleanRule(
            id: "xcode.derived-data",
            name: "DerivedData 编译产物",
            category: .xcode,
            paths: ["~/Library/Developer/Xcode/DerivedData/*"],
            safety: .safe,
            note: "各项目的中间编译产物与索引,重新编译即可再生"),
        CleanRule(
            id: "xcode.device-support",
            name: "设备支持文件 (DeviceSupport)",
            category: .xcode,
            paths: [
                "~/Library/Developer/Xcode/iOS DeviceSupport/*",
                "~/Library/Developer/Xcode/watchOS DeviceSupport/*",
                "~/Library/Developer/Xcode/tvOS DeviceSupport/*",
            ],
            safety: .safe,
            note: "按系统版本缓存的调试符号,连接设备时会自动重新生成"),
        CleanRule(
            id: "xcode.archives",
            name: "Archives 打包归档",
            category: .xcode,
            paths: ["~/Library/Developer/Xcode/Archives/*/*"],
            safety: .caution,
            note: "包含已发布版本的 dSYM,删了将无法符号化对应版本的崩溃日志"),
        CleanRule(
            id: "xcode.simulator-caches",
            name: "模拟器缓存",
            category: .xcode,
            paths: ["~/Library/Developer/CoreSimulator/Caches"],
            safety: .safe,
            note: "模拟器 dyld 缓存,自动重建"),
        CleanRule(
            id: "xcode.xcode-caches",
            name: "Xcode 自身缓存",
            category: .xcode,
            paths: ["~/Library/Caches/com.apple.dt.Xcode"],
            safety: .safe,
            note: "Xcode 的下载与索引缓存"),
        CleanRule(
            id: "xcode.previews",
            name: "SwiftUI 预览缓存",
            category: .xcode,
            paths: ["~/Library/Developer/Xcode/UserData/Previews/*/*"],
            safety: .safe,
            note: "SwiftUI Canvas 预览用的模拟器数据,按预览设备列出"),
        CleanRule(
            id: "xcode.xctest-devices",
            name: "XCTest 测试设备",
            category: .xcode,
            paths: ["~/Library/Developer/XCTestDevices/*"],
            safety: .safe,
            note: "跑 UI 测试时克隆出的临时模拟器"),
        CleanRule(
            id: "xcode.doc-cache",
            name: "文档缓存",
            category: .xcode,
            paths: ["~/Library/Developer/Xcode/DocumentationCache"],
            safety: .safe,
            note: "Xcode 文档索引缓存"),
        CleanRule(
            id: "xcode.simulator-devices",
            name: "模拟器设备数据",
            category: .xcode,
            paths: ["~/Library/Developer/CoreSimulator/Devices/????????-????-????-????-????????????"],
            safety: .reportOnly,
            note: "按设备列出,行尾垃圾桶单台删除(simctl delete);下方命令一键清理全部失效设备"),
    ]

    // MARK: - 包管理器缓存

    public static let packageManagers: [CleanRule] = [
        CleanRule(
            id: "pm.swiftpm",
            name: "Swift Package Manager",
            category: .packageManager,
            paths: ["~/Library/Caches/org.swift.swiftpm"],
            safety: .safe,
            note: "SwiftPM 依赖仓库缓存,重新解析依赖时再下载"),
        CleanRule(
            id: "pm.cocoapods",
            name: "CocoaPods",
            category: .packageManager,
            paths: ["~/Library/Caches/CocoaPods"],
            safety: .safe,
            note: "Pods 下载缓存,pod install 时按需重新下载"),
        CleanRule(
            id: "pm.carthage",
            name: "Carthage",
            category: .packageManager,
            paths: ["~/Library/Caches/org.carthage.CarthageKit"],
            safety: .safe,
            note: "Carthage 编译与下载缓存"),
        CleanRule(
            id: "pm.homebrew",
            name: "Homebrew",
            category: .packageManager,
            paths: ["~/Library/Caches/Homebrew/*"],
            safety: .safe,
            note: "已下载的安装包缓存(按包列出),等价于 brew cleanup"),
        CleanRule(
            id: "pm.npm",
            name: "npm",
            category: .packageManager,
            paths: ["~/.npm/_cacache"],
            safety: .safe,
            note: "npm 内容寻址缓存,安装时按需重新下载"),
        CleanRule(
            id: "pm.yarn",
            name: "Yarn",
            category: .packageManager,
            paths: ["~/Library/Caches/Yarn", "~/.yarn/berry/cache"],
            safety: .safe,
            note: "Yarn 离线镜像缓存"),
        CleanRule(
            id: "pm.pnpm",
            name: "pnpm store",
            category: .packageManager,
            paths: ["~/Library/pnpm/store/*", "~/.pnpm-store/*"],
            safety: .caution,
            note: "只统计删除后真正释放的独占部分(与项目硬链接共享的不计);现用版本建议 pnpm store prune",
            exclusiveSizeOnly: true),
        CleanRule(
            id: "pm.bun",
            name: "Bun",
            category: .packageManager,
            paths: ["~/.bun/install/cache"],
            safety: .safe,
            note: "Bun 安装缓存"),
        CleanRule(
            id: "pm.pip",
            name: "pip",
            category: .packageManager,
            paths: ["~/Library/Caches/pip"],
            safety: .safe,
            note: "pip 下载缓存"),
        CleanRule(
            id: "pm.uv",
            name: "uv",
            category: .packageManager,
            paths: ["~/Library/Caches/uv", "~/.cache/uv"],
            safety: .safe,
            note: "uv 的 wheel 与源码缓存"),
        CleanRule(
            id: "pm.cargo",
            name: "Cargo (Rust)",
            category: .packageManager,
            paths: ["~/.cargo/registry/cache", "~/.cargo/registry/src"],
            safety: .safe,
            note: "已下载的 crate 与解压源码,构建时重新下载"),
        CleanRule(
            id: "pm.go-build",
            name: "Go 构建缓存",
            category: .packageManager,
            paths: ["~/Library/Caches/go-build"],
            safety: .safe,
            note: "go build 增量缓存,等价于 go clean -cache"),
        CleanRule(
            id: "pm.gradle",
            name: "Gradle",
            category: .packageManager,
            paths: ["~/.gradle/caches/*"],
            safety: .caution,
            note: "依赖与构建缓存,删除后首次构建会明显变慢"),
        CleanRule(
            id: "pm.maven",
            name: "Maven",
            category: .packageManager,
            paths: ["~/.m2/repository"],
            safety: .caution,
            note: "本地仓库,删除后所有依赖需重新下载"),
    ]

    // MARK: - 浏览器与运行时下载

    /// 与「容器与虚拟机」分开:这些是自动化框架自己下的二进制,删了会重新下;
    /// OrbStack/Ollama 那边装的是你的数据。
    public static let runtimeDownloads: [CleanRule] = [
        CleanRule(
            id: "tool.playwright",
            name: "Playwright 浏览器",
            category: .runtimeDownloads,
            paths: ["~/Library/Caches/ms-playwright/*"],
            safety: .safe,
            note: "测试用浏览器二进制(按内核版本列出),npx playwright install 可重装"),
        CleanRule(
            id: "tool.puppeteer",
            name: "Puppeteer 浏览器",
            category: .runtimeDownloads,
            paths: ["~/.cache/puppeteer/*"],
            safety: .safe,
            note: "Puppeteer 下载的 Chromium"),
        CleanRule(
            id: "tool.electron",
            name: "Electron",
            category: .runtimeDownloads,
            paths: ["~/Library/Caches/electron"],
            safety: .safe,
            note: "Electron 预编译包缓存"),
        // 日常浏览器的网页/代码缓存:Cookie 和登录态在 Application Support 下,不碰。
        // Safari 故意不做:真缓存锁在沙盒容器里,读它要「完全磁盘访问」权限,
        // 为几百 MB 不值得让 app 伸手要特权,Safari 菜单里自带清空缓存。
        CleanRule(
            id: "rt.chrome-cache",
            name: "Chrome 缓存",
            category: .runtimeDownloads,
            paths: ["~/Library/Caches/Google/Chrome"],
            safety: .safe,
            note: "网页与代码缓存,删后自动重建,不含 Cookie/登录态;浏览器开着时个别文件可能占用失败,建议先退出"),
        CleanRule(
            id: "rt.arc-cache",
            name: "Arc 缓存",
            category: .runtimeDownloads,
            paths: ["~/Library/Caches/Arc"],
            safety: .safe,
            note: "网页与代码缓存,删后自动重建,不含 Cookie/登录态;浏览器开着时个别文件可能占用失败,建议先退出"),
        CleanRule(
            id: "rt.edge-cache",
            name: "Edge 缓存",
            category: .runtimeDownloads,
            paths: ["~/Library/Caches/Microsoft Edge"],
            safety: .safe,
            note: "网页与代码缓存,删后自动重建,不含 Cookie/登录态;浏览器开着时个别文件可能占用失败,建议先退出"),
        CleanRule(
            id: "rt.firefox-cache",
            name: "Firefox 缓存",
            category: .runtimeDownloads,
            paths: ["~/Library/Caches/Firefox"],
            safety: .safe,
            note: "网页与代码缓存,删后自动重建,不含 Cookie/登录态;浏览器开着时个别文件可能占用失败,建议先退出"),
    ]

    // MARK: - 容器与虚拟机

    public static let tools: [CleanRule] = [
        CleanRule(
            id: "tool.docker",
            name: "Docker Desktop 虚拟磁盘",
            category: .tool,
            paths: ["~/Library/Containers/com.docker.docker/Data/vms"],
            safety: .reportOnly,
            note: "请用 `docker system prune` 清理镜像/容器,直接删会丢失全部数据"),
        CleanRule(
            id: "tool.orbstack",
            name: "OrbStack 虚拟磁盘",
            category: .tool,
            paths: [
                "~/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/*.raw",
                "~/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/swap.img",
                "~/.orbstack/data",
            ],
            safety: .reportOnly,
            note: "Docker/Linux 虚拟机磁盘镜像,请用 `docker system prune` 或在 OrbStack 里删镜像/容器来瘦身"),
        CleanRule(
            id: "tool.ollama",
            name: "Ollama 模型",
            category: .tool,
            paths: ["~/.ollama/models"],
            safety: .reportOnly,
            note: "本地大模型权重,按模型列出,点行尾垃圾桶单个删除(ollama rm)"),
    ]

    // MARK: - Code

    public static let code: [CleanRule] = [
        CleanRule(
            id: "tool.codex-worktrees",
            name: "Git Worktrees",
            category: .code,
            // 全量发现不按固定路径扫(worktree 可以建在任何地方),这里留空,
            // 详情页也就不显示那条会误导人的路径模式。
            paths: [],
            safety: .reportOnly,
            note: "从主仓派生的工作副本,按仓分组;删除走 git worktree remove,不动主仓"),
        CleanRule(
            id: "code.claude-sessions",
            name: "Claude Code 会话记录",
            category: .code,
            // 条目由 ClaudeProjects.sessionEntries 按项目列出,只统计会话 jsonl:
            // 同目录下的 memory/(跨会话记忆)体积小、价值高,不算也不删。
            paths: [],
            safety: .reportOnly,
            note: "按项目列出的对话历史(resume 用);逐项删除只清会话文件,保留 memory/ 记忆。删后 worktree 扫描会少一路发现种子"),
        CleanRule(
            id: "code.codex-sessions",
            name: "Codex 会话记录",
            category: .code,
            paths: ["~/.codex/sessions/*/*"],
            safety: .caution,
            note: "按月列出的 Codex 对话历史;删除后不能 resume 对应会话,resume 列表可能残留失效条目"),
    ]

    // MARK: - 系统与下载

    public static let system: [CleanRule] = [
        CleanRule(
            id: "sys.tmp-folders",
            name: "系统临时文件",
            category: .system,
            paths: ["$TMPDIR/*", "$DARWIN_CACHE/*"],
            safety: .caution,
            note: "/private/var/folders 下当前用户的临时与缓存目录;运行中的 App 可能占用(失败会提示),重启后系统也会自行清理"),
        CleanRule(
            id: "sys.downloads-installers",
            name: "下载目录安装包",
            category: .system,
            paths: [
                "~/Downloads/*.dmg", "~/Downloads/*.pkg",
                "~/Downloads/*.xip", "~/Downloads/*.iso",
            ],
            safety: .caution,
            note: "Downloads 里的 dmg/pkg/xip/iso 安装镜像,装完通常不再需要;建议用「移到废纸篓」"),
    ]
}
