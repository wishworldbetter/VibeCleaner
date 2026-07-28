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
        case .runtimeDownloads: .green
        case .worktrees: .teal
        case .system: .pink
        }
    }
}

/// 品牌标记:与 App 图标同构的缺口圆环 + 飘散碎屑。
/// 图标里缺口只有十几度,顶栏这个尺寸下会看不见,所以放大到 40°。
struct BrandMark: View {
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.111, to: 1)
                .stroke(Theme.accentGradient,
                        style: StrokeStyle(lineWidth: size * 0.17))
                // trim 起点在 3 点钟方向,转 -55° 把缺口挪到右上 35°–75°
                .rotationEffect(.degrees(-55))
                .frame(width: size * 0.64, height: size * 0.64)

            ForEach(Array(Self.motes.enumerated()), id: \.offset) { _, mote in
                Circle()
                    .fill(Theme.accentGradient)
                    .frame(width: size * mote.diameter, height: size * mote.diameter)
                    .opacity(mote.opacity)
                    .offset(x: size * mote.x, y: size * mote.y)
            }
        }
        .frame(width: size, height: size)
    }

    /// 沿缺口方向由近及远,越远越小越淡。环外缘在半径 0.405,
    /// 最近的一颗留出空隙,否则小尺寸下会和环粘成一坨。
    private struct Mote { let x, y, diameter, opacity: Double }
    private static let motes = [
        Mote(x: 0.355, y: -0.277, diameter: 0.085, opacity: 0.95),
        Mote(x: 0.468, y: -0.249, diameter: 0.060, opacity: 0.60),
        Mote(x: 0.360, y: -0.429, diameter: 0.045, opacity: 0.42),
    ]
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

/// 字节数,数值变化时数字翻牌(与星图中心一致)。
struct AnimatedBytes: View {
    var bytes: Int64
    var size: CGFloat = 22
    var weight: Font.Weight = .bold
    var design: Font.Design = .rounded
    var gradient: Bool = false

    var body: some View {
        Text(Formatting.bytes(bytes))
            .font(.system(size: size, weight: weight, design: design))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(bytes)))
            .animation(.snappy, value: bytes)
            .foregroundStyle(
                gradient ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(.primary))
    }
}
