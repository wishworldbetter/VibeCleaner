import Foundation

/// 界面语言。中文是源语言(代码里的中文串就是 key),英文是翻译。
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    /// 跟随系统的语言偏好顺序。
    case system
    case chinese = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: L("跟随系统")
        // 各语言名用自己的语言写:在任何界面语言下都认得出自己那一项
        case .chinese: "简体中文"
        case .english: "English"
        }
    }

    /// 系统偏好里第一个我们支持的语言;都不匹配则用中文(源语言)。
    static var resolvedFromSystem: AppLanguage {
        for preferred in Locale.preferredLanguages {
            let code = Locale(identifier: preferred).language.languageCode?.identifier
            if code == "en" { return .english }
            if code == "zh" { return .chinese }
        }
        return .chinese
    }
}

/// 当前语言 + 按语言取 .lproj bundle。
///
/// 不走系统的 `AppleLanguages`:那个键是启动期才被 Foundation 读一次的,
/// 改了必须重启进程才生效;而且 SwiftPM 裸二进制没有 bundle id,
/// `UserDefaults.standard` 根本写不进自己的域。这里自己存一个键、
/// 自己挑 bundle,切换即时生效。
public enum Localization {
    private static let defaultsKey = "VibeCleanerLanguage"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var storage: AppLanguage = {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let language = AppLanguage(rawValue: raw)
        else { return .system }
        return language
    }()

    public static var language: AppLanguage {
        get { lock.withLock { storage } }
        set {
            lock.withLock { storage = newValue }
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            } else {
                UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
            }
        }
    }

    /// 实际生效的语言(把 .system 解析成具体语言)。
    public static var effectiveLanguage: AppLanguage {
        let current = language
        return current == .system ? AppLanguage.resolvedFromSystem : current
    }

    /// 取指定 target 资源 bundle 下、当前语言的 .lproj 子 bundle。
    /// 找不到就退回 target bundle 本身(Foundation 会按系统偏好挑)。
    public static func bundle(in resourceBundle: Bundle) -> Bundle {
        guard let path = resourceBundle.path(
                forResource: effectiveLanguage.rawValue, ofType: "lproj"),
              let localized = Bundle(path: path)
        else { return resourceBundle }
        return localized
    }
}

/// 取本地化串。中文原文即 key(含插值时是 "已选 %lld 项" 这样的格式 key),
/// 译文在 Resources/Localizable.xcstrings。
@inline(__always)
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Localization.bundle(in: .module))
}

/// 运行时 key 版本:key 由变量给出(如 CleanRule 存下来的规则名),
/// 编译期拿不到字面量,所以单独一个重载。
@inline(__always)
func L(_ key: String) -> String {
    String(localized: String.LocalizationValue(key), bundle: Localization.bundle(in: .module))
}
