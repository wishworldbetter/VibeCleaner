import Foundation
import CleanerCore

/// 取本地化串。中文原文即 key(含插值时是 "已选 %lld 项" 这样的格式 key),
/// 译文在 Resources/Localizable.xcstrings。语言由 CleanerCore 的
/// `Localization` 统管,两个 target 各用自己的资源 bundle。
@inline(__always)
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Localization.bundle(in: .module))
}
