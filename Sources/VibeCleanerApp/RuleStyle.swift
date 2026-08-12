import SwiftUI
import AppKit
import CleanerCore

/// 品牌 logo(来自 Iconify 的 SVG Logos / Simple Icons,CC0),无则回退 SF Symbol。
@MainActor
enum BrandIcon {
    private static var cache: [String: NSImage] = [:]

    private static let assets: [String: String] = [
        "pm.npm": "npm", "pm.yarn": "yarn", "pm.pnpm": "pnpm", "pm.bun": "bun",
        "pm.pip": "pip", "pm.uv": "uv", "pm.cargo": "cargo", "pm.go-build": "go-build",
        "pm.gradle": "gradle", "pm.maven": "maven", "pm.homebrew": "homebrew",
        "pm.cocoapods": "cocoapods", "pm.swiftpm": "swiftpm",
        "tool.docker": "docker", "tool.electron": "electron",
        "tool.playwright": "playwright", "tool.puppeteer": "puppeteer",
        "tool.ollama": "ollama",
        "tool.codex-worktrees": "git",
        "code.claude-sessions": "claude", "code.codex-sessions": "codex",
        "rt.chrome-cache": "chrome", "rt.arc-cache": "arc",
        "rt.edge-cache": "edge", "rt.firefox-cache": "firefox",
    ]

    /// fetch-brand-icons.py 里颜色覆盖为白色的单色 logo(纯黑原版在深空底上
    /// 看不见才换的)。浅色外观下白 logo 贴白底同样隐形,要走模板着色。
    private static let monochromeAssets: Set<String> = [
        "uv", "cargo", "gradle", "maven", "puppeteer", "ollama", "codex", "arc",
    ]

    static func isMonochrome(_ rule: CleanRule) -> Bool {
        monochromeAssets.contains(assets[rule.id] ?? "")
    }

    static func image(for rule: CleanRule) -> NSImage? {
        guard let asset = assets[rule.id] else { return nil }
        if let cached = cache[asset] { return cached }
        guard let url = Bundle.module.url(forResource: asset, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache[asset] = image
        return image
    }
}

/// 统一的工具图标块:有品牌 logo 用白底 logo,否则彩色渐变 + SF Symbol。
struct RuleIconTile: View {
    let rule: CleanRule
    let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let style = RuleStyle.style(for: rule)
        if let brand = BrandIcon.image(for: rule) {
            // 品牌 logo 裸放,不加底板(深色 logo 已换白色单色版)。
            // 白色单色版在浅色外观下按模板着成标签色,否则白贴白隐形;
            // 彩色官方 logo 两种外观都保持原样。
            // PNG 由 scripts/fetch-brand-icons.py 生成:内容已居中且留好边距,
            // 这里不要再叠 padding,否则各 logo 视觉大小会被二次压缩。
            let tinted = BrandIcon.isMonochrome(rule) && colorScheme == .light
            Image(nsImage: brand)
                .renderingMode(tinted ? .template : .original)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .foregroundStyle(.primary)
                .frame(width: size, height: size)
        } else {
            // 系统类图标:统一系统蓝圆角块 + 白字形(macOS 系统设置的标准样式)
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(Color(nsColor: .systemBlue).gradient)
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: style.symbol)
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
        }
    }
}

extension ScanEntry {
    /// 人类可读的条目名:
    /// - 模拟器设备目录(含 device.plist)→ "iPhone 16 Pro · iOS 26.0"
    /// - DerivedData 式哈希后缀目录 → 去掉后缀("Seedex-crbmrq…" → "Seedex")
    var displayName: String {
        // 合成条目(docker 占用分解)名字里带本地化文案,现取现拼
        if let label { return label.text }
        // 只对模拟器相关路径尝试读 device.plist,避免几百个普通条目每次渲染都做文件 IO
        if url.path.contains("/CoreSimulator/") || url.path.contains("/XCTestDevices/")
            || url.path.contains("/Previews/"),
           let simulatorName = Self.simulatorDeviceName(for: url) {
            return simulatorName
        }
        // Ollama manifest 路径 …/manifests/<registry>/<ns>/<模型>/<tag> → "模型:tag"
        if url.path.contains("/.ollama/"), url.path.contains("/manifests/") {
            return "\(url.deletingLastPathComponent().lastPathComponent):\(url.lastPathComponent)"
        }
        // OrbStack 未运行时只能看到整个虚拟磁盘镜像,提示用户如何细分
        if url.lastPathComponent == "data.img.raw" {
            return L("虚拟磁盘镜像 · 启动 OrbStack 后重扫可细分")
        }
        // Codex 会话按月分目录 …/sessions/<年>/<月> → "2026-07"
        if url.path.contains("/.codex/sessions/") {
            let month = url.lastPathComponent
            let year = url.deletingLastPathComponent().lastPathComponent
            return "\(year)-\(month)"
        }
        let name = url.lastPathComponent
        if let dash = name.lastIndex(of: "-") {
            let suffix = name[name.index(after: dash)...]
            if suffix.count >= 20, suffix.allSatisfy({ $0.isLowercase && $0.isLetter || $0.isNumber }) {
                return String(name[..<dash])
            }
        }
        return name
    }

    /// 从模拟器设备目录的 device.plist 解析设备名与系统版本。
    private static func simulatorDeviceName(for url: URL) -> String? {
        let plistURL = url.appendingPathComponent("device.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
                  as? [String: Any],
              let name = plist["name"] as? String else { return nil }

        // "com.apple.CoreSimulator.SimRuntime.iOS-26-0" → "iOS 26.0"
        if let runtime = plist["runtime"] as? String,
           let identifier = runtime.components(separatedBy: ".").last {
            let parts = identifier.split(separator: "-")
            if parts.count >= 2 {
                let os = parts[0]
                let version = parts.dropFirst().joined(separator: ".")
                return "\(name) · \(os) \(version)"
            }
        }
        return name
    }
}

/// 每条规则的展示样式:SF Symbol 图标 + 主题色(仅 UI 层元数据)。
struct RuleStyle {
    let symbol: String
    let color: Color

    static func style(for rule: CleanRule) -> RuleStyle {
        if let style = byID[rule.id] { return style }
        switch rule.category {
        case .xcode: return RuleStyle(symbol: "hammer.fill", color: .blue)
        case .packageManager: return RuleStyle(symbol: "shippingbox.fill", color: .orange)
        case .tool: return RuleStyle(symbol: "wrench.and.screwdriver.fill", color: .purple)
        case .runtimeDownloads: return RuleStyle(symbol: "globe", color: .green)
        case .code: return RuleStyle(symbol: "arrow.triangle.branch", color: .teal)
        case .system: return RuleStyle(symbol: "internaldrive.fill", color: .pink)
        }
    }

    private static let byID: [String: RuleStyle] = [
        "xcode.derived-data": RuleStyle(symbol: "hammer.fill", color: .blue),
        "xcode.device-support": RuleStyle(symbol: "iphone", color: .indigo),
        "xcode.archives": RuleStyle(symbol: "archivebox.fill", color: .brown),
        "xcode.simulator-caches": RuleStyle(symbol: "square.stack.3d.up.fill", color: .cyan),
        "xcode.xcode-caches": RuleStyle(symbol: "wrench.and.screwdriver.fill", color: .blue),
        "xcode.previews": RuleStyle(symbol: "eye.fill", color: .teal),
        "xcode.xctest-devices": RuleStyle(symbol: "checkmark.seal.fill", color: .green),
        "xcode.doc-cache": RuleStyle(symbol: "book.fill", color: .gray),
        "xcode.simulator-devices": RuleStyle(symbol: "iphone.gen2", color: .gray),
        "pm.swiftpm": RuleStyle(symbol: "swift", color: .orange),
        "pm.cocoapods": RuleStyle(symbol: "shippingbox.fill", color: .red),
        "pm.carthage": RuleStyle(symbol: "shippingbox.fill", color: .indigo),
        "pm.homebrew": RuleStyle(symbol: "mug.fill", color: .brown),
        "pm.npm": RuleStyle(symbol: "shippingbox.fill", color: .red),
        "pm.yarn": RuleStyle(symbol: "shippingbox.fill", color: .blue),
        "pm.pnpm": RuleStyle(symbol: "shippingbox.fill", color: .yellow),
        "pm.bun": RuleStyle(symbol: "shippingbox.fill", color: .pink),
        "pm.pip": RuleStyle(symbol: "shippingbox.fill", color: .blue),
        "pm.uv": RuleStyle(symbol: "shippingbox.fill", color: .purple),
        "pm.cargo": RuleStyle(symbol: "shippingbox.fill", color: .orange),
        "pm.go-build": RuleStyle(symbol: "hammer.fill", color: .cyan),
        "pm.gradle": RuleStyle(symbol: "shippingbox.fill", color: .green),
        "pm.maven": RuleStyle(symbol: "shippingbox.fill", color: .red),
        "tool.playwright": RuleStyle(symbol: "globe", color: .green),
        "tool.puppeteer": RuleStyle(symbol: "globe", color: .orange),
        "tool.electron": RuleStyle(symbol: "atom", color: .cyan),
        "tool.docker": RuleStyle(symbol: "externaldrive.fill", color: .blue),
        "tool.orbstack": RuleStyle(symbol: "externaldrive.fill", color: .purple),
        "tool.ollama": RuleStyle(symbol: "cpu.fill", color: .indigo),
        "tool.codex-worktrees": RuleStyle(symbol: "arrow.triangle.branch", color: .teal),
        "code.claude-sessions": RuleStyle(symbol: "text.bubble.fill", color: .orange),
        "code.codex-sessions": RuleStyle(symbol: "clock.arrow.circlepath", color: .mint),
        "sys.tmp-folders": RuleStyle(symbol: "internaldrive.fill", color: .pink),
        "sys.downloads-installers": RuleStyle(symbol: "arrow.down.circle.fill", color: .cyan),
    ]
}
