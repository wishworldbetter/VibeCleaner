import SwiftUI
import CleanerCore

/// 深空星图主题:暗色优先的全局视觉常量。
enum Theme {
    static let bgTop = Color(red: 0.055, green: 0.075, blue: 0.13)
    static let bgBottom = Color(red: 0.012, green: 0.012, blue: 0.045)

    /// 玻璃卡片底色与描边。
    static let card = Color.white.opacity(0.055)
    static let cardHover = Color.white.opacity(0.09)
    static let cardStroke = Color.white.opacity(0.08)

    static let accentGradient = LinearGradient(
        colors: [.teal, .mint], startPoint: .leading, endPoint: .trailing)

    static func categoryColor(_ category: CleanRule.Category) -> Color {
        switch category {
        case .xcode: .blue
        case .packageManager: .orange
        case .tool: .purple
        case .worktrees: .teal
        case .system: .pink
        }
    }
}

/// 深空背景:仅保留深蓝纵向渐变,不加彩色光晕,避免污染扇区颜色感知。
struct NebulaBackground: View {
    var body: some View {
        LinearGradient(
            colors: [Theme.bgTop, Theme.bgBottom],
            startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
    }
}
