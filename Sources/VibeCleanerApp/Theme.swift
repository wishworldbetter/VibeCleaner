import SwiftUI
import CleanerCore

/// 全局视觉常量:暗 = 锌石墨(Cursor/VSCode 式)、亮 = 淡青冷白,
/// 经 NSColor 动态提供器随当前外观自动解析,视图层照旧只引用 Theme.xxx。
enum Theme {
    // 暗 = Cursor/VSCode 式锌石墨(#232326 → #161618),不带蓝偏;
    // 亮 = 淡青冷白(用户在三版对比后选定的第一版),白卡浮在青灰上。
    static let bgTop = dynamic(
        light: NSColor(red: 0.94, green: 0.96, blue: 0.985, alpha: 1),
        dark: NSColor(red: 0.137, green: 0.137, blue: 0.149, alpha: 1))
    static let bgBottom = dynamic(
        light: NSColor(red: 0.86, green: 0.895, blue: 0.95, alpha: 1),
        dark: NSColor(red: 0.086, green: 0.086, blue: 0.094, alpha: 1))

    /// 卡片底色与描边:两端都是白色薄纱,暗色提亮、亮色磨砂白卡,
    /// 同一 token 兼任列表行悬停底(淡青背景上白浮层足够显形)。
    static let card = dynamic(
        light: NSColor(white: 1, alpha: 0.60),
        dark: NSColor(white: 1, alpha: 0.055))
    static let cardHover = dynamic(
        light: NSColor(white: 1, alpha: 0.85),
        dark: NSColor(white: 1, alpha: 0.09))
    static let cardStroke = dynamic(
        light: NSColor(white: 0, alpha: 0.09),
        dark: NSColor(white: 1, alpha: 0.08))

    /// 「清理」按钮无勾选时的底色。
    static let disabledPill = dynamic(
        light: NSColor(white: 0, alpha: 0.08),
        dark: NSColor(white: 1, alpha: 0.10))
    /// worktree 分支徽章一类的小胶囊底。
    static let badgeFill = dynamic(
        light: NSColor(white: 0, alpha: 0.06),
        dark: NSColor(white: 1, alpha: 0.08))
    /// 详情条目行悬停底(卡片内,亮色下压深一点点而不是再叠白)。
    static let rowHover = dynamic(
        light: NSColor(white: 0, alpha: 0.035),
        dark: NSColor(white: 1, alpha: 0.04))
    /// 磁盘四段条:其他已用 / 剩余空档。
    static let barUsed = dynamic(
        light: NSColor(white: 0, alpha: 0.28),
        dark: NSColor(white: 1, alpha: 0.14))
    static let barFree = dynamic(
        light: NSColor(white: 0, alpha: 0.07),
        dark: NSColor(white: 1, alpha: 0.05))

    /// 强调色渐变。暗色即系统 teal→mint 的深色值;亮色取鲜亮青绿——
    /// 压得太深会在淡青界面上显闷,这一档白字对比仍有 3:1+(粗体大字够用),
    /// 胶囊按钮、渐变数字、勾选态共用。
    static let accentA = dynamic(
        light: NSColor(red: 0.00, green: 0.52, blue: 0.60, alpha: 1),
        dark: NSColor(red: 64 / 255, green: 200 / 255, blue: 224 / 255, alpha: 1))
    static let accentB = dynamic(
        light: NSColor(red: 0.00, green: 0.63, blue: 0.47, alpha: 1),
        dark: NSColor(red: 99 / 255, green: 230 / 255, blue: 226 / 255, alpha: 1))
    static let accentGradient = LinearGradient(
        colors: [accentA, accentB], startPoint: .leading, endPoint: .trailing)

    /// 压在强调色渐变上的文字:暗色渐变亮 → 黑字,亮色渐变深 → 白字。
    static let onAccent = dynamic(light: .white, dark: .black)

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

/// 外观三档:跟随系统 / 深色 / 浅色,rawValue 存 UserDefaults(@AppStorage)。
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, dark, light

    var id: Self { self }

    var displayName: String {
        switch self {
        case .system: L("跟随系统")
        case .dark: L("深色")
        case .light: L("浅色")
        }
    }

    /// nil = 跟随系统(不覆盖)。
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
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

/// 全屏背景:纵向渐变(暗=石墨锌灰,亮=淡青冷白),不加彩色光晕,避免污染扇区颜色感知。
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
