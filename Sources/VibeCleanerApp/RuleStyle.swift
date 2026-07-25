import SwiftUI
import CleanerCore

extension ScanEntry {
    /// 人类可读的条目名:
    /// - 模拟器设备目录(含 device.plist)→ "iPhone 16 Pro · iOS 26.0"
    /// - DerivedData 式哈希后缀目录 → 去掉后缀("Seedex-crbmrq…" → "Seedex")
    var displayName: String {
        if let simulatorName = Self.simulatorDeviceName(for: url) {
            return simulatorName
        }
        // Ollama manifest 路径 …/manifests/<registry>/<ns>/<模型>/<tag> → "模型:tag"
        if url.path.contains("/.ollama/"), url.path.contains("/manifests/") {
            return "\(url.deletingLastPathComponent().lastPathComponent):\(url.lastPathComponent)"
        }
        // OrbStack 未运行时只能看到整个虚拟磁盘镜像,提示用户如何细分
        if url.lastPathComponent == "data.img.raw" {
            return "虚拟磁盘镜像 · 启动 OrbStack 后重扫可细分"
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
    ]
}
