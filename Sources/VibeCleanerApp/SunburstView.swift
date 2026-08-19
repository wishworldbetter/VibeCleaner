import SwiftUI
import CleanerCore

// MARK: - 分段模型(文件内共享)

private enum SegmentKind {
    case category(CleanRule.Category)
    case rule(String)
    case entry(ruleID: String, entryID: String)
    case other
}

private struct Segment: Identifiable {
    let id: String
    let kind: SegmentKind
    let start: Double     // 弧度,自顶部顺时针
    let end: Double
    let band: (inner: Double, outer: Double)
    /// 圆周位置色相(nil = 灰色「较小/其他」)
    let hue: Double?
    /// 层深:0 内环 1 中环 2 外环(越外越浅)
    let depth: Int
    let title: String
    let bytes: Int64
    let active: Bool
    let hint: String?
}

private enum SunburstDraw {
    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    /// 钻取时条目簇(deco:)与条目正片同源,按去前缀 id 配对做补间。
    static func normalize(_ id: String) -> String {
        id.hasPrefix("deco:") ? String(id.dropFirst(5)) : id
    }

    static func arcPath(center: CGPoint, rInner: CGFloat, rOuter: CGFloat,
                        start: Double, end: Double) -> Path {
        var path = Path()
        path.addArc(center: center, radius: rOuter,
                    startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        path.addArc(center: center, radius: rInner,
                    startAngle: .radians(end), endAngle: .radians(start), clockwise: true)
        path.closeSubpath()
        return path
    }

    /// DaisyDisk 式配色:内环最饱和鲜亮,越外越浅;选中变鲜艳,灰色留给「较小/其他」。
    /// Canvas 里的颜色是即时算的,不走 NSColor 动态解析,亮/暗两套在这里分叉:
    /// 暗底靠提亮突出(brightness → 1.0),亮底反过来靠加深压住白底。
    static func fillColor(for seg: Segment, hovered: Bool, light: Bool) -> Color {
        guard let hue = seg.hue else {
            if light { return Color(white: hovered ? 0.55 : 0.68) }
            return Color(white: hovered ? 0.62 : 0.42)
        }
        if light {
            if seg.active {
                return Color(hue: hue, saturation: 0.85, brightness: 0.72)
            }
            if hovered {
                return Color(hue: hue, saturation: 0.72, brightness: 0.80)
            }
            let saturation = [0.60, 0.52, 0.46][seg.depth]
            let brightness = [0.80, 0.84, 0.88][seg.depth]
            return Color(hue: hue, saturation: saturation, brightness: brightness)
        }
        if seg.active {
            return Color(hue: hue, saturation: 0.78, brightness: 1.0)
        }
        if hovered {
            return Color(hue: hue, saturation: 0.62, brightness: 1.0)
        }
        let saturation = [0.52, 0.46, 0.40][seg.depth]
        let brightness = [0.94, 0.97, 1.0][seg.depth]
        return Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    /// 外环塔状纹理的砖缝色:贴近各自背景,像被背景「切开」。
    static func notchColor(light: Bool) -> Color {
        light ? Color(red: 0.91, green: 0.93, blue: 0.96)
              : Color(red: 0.10, green: 0.10, blue: 0.11)
    }
}

// MARK: - 带补间的画布(Animatable 驱动角度/半径插值)

private struct MorphCanvas: View, Animatable {
    var progress: Double
    let from: [Segment]
    let to: [Segment]
    let hoverID: String?
    let light: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 24
            let t = min(max(progress, 0), 1)
            let settled = t > 0.98

            func draw(_ seg: Segment, start: Double, end: Double,
                      bandIn: Double, bandOut: Double, alpha: Double) {
                guard end - start > 0.0008, alpha > 0.03 else { return }
                let hovered = settled && seg.id == hoverID
                let rIn = radius * bandIn
                var rOut = radius * bandOut
                if settled && (seg.active || hovered) { rOut += 4 }

                let inset = min(0.010, (end - start) / 4)
                let path = SunburstDraw.arcPath(
                    center: center, rInner: rIn, rOuter: rOut,
                    start: start + inset, end: end - inset)
                let fill = SunburstDraw.fillColor(for: seg, hovered: hovered, light: light)

                if settled && (seg.active || hovered) {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 8))
                        layer.fill(path, with: .color(fill.opacity(0.5)))
                    }
                }
                context.opacity = alpha
                // 纯平色填充(DaisyDisk 式):扇区内部无渐变,避免"鼓起"的立体错觉
                context.fill(path, with: .color(fill))

                // DaisyDisk 式塔状纹理:长尖刺按环高切成砖块
                if seg.depth == 2, bandOut - bandIn > 0.15 {
                    var notch = bandIn + 0.14
                    while notch < bandOut - 0.03 {
                        var line = Path()
                        line.addArc(center: center, radius: radius * notch,
                                    startAngle: .radians(start + inset),
                                    endAngle: .radians(end - inset), clockwise: false)
                        context.stroke(line, with: .color(SunburstDraw.notchColor(light: light)),
                                       lineWidth: 2)
                        notch += 0.14
                    }
                }
                context.opacity = 1
            }

            if t >= 1 || from.isEmpty {
                for seg in to {
                    draw(seg, start: seg.start, end: seg.end,
                         bandIn: seg.band.inner, bandOut: seg.band.outer, alpha: 1)
                }
                return
            }

            let fromByID = Dictionary(
                from.map { (SunburstDraw.normalize($0.id), $0) },
                uniquingKeysWith: { a, _ in a })
            let toIDs = Set(to.map { SunburstDraw.normalize($0.id) })

            // 消失的扇区:向自身中线收拢并淡出
            for seg in from where !toIDs.contains(SunburstDraw.normalize(seg.id)) {
                let mid = (seg.start + seg.end) / 2
                draw(seg,
                     start: SunburstDraw.lerp(seg.start, mid, t),
                     end: SunburstDraw.lerp(seg.end, mid, t),
                     bandIn: seg.band.inner, bandOut: seg.band.outer,
                     alpha: 1 - t)
            }

            // 保留的扇区:角度与半径同时补间(旋转展开);新扇区从中线绽放
            for seg in to {
                if let old = fromByID[SunburstDraw.normalize(seg.id)] {
                    draw(seg,
                         start: SunburstDraw.lerp(old.start, seg.start, t),
                         end: SunburstDraw.lerp(old.end, seg.end, t),
                         bandIn: SunburstDraw.lerp(old.band.inner, seg.band.inner, t),
                         bandOut: SunburstDraw.lerp(old.band.outer, seg.band.outer, t),
                         alpha: 1)
                } else {
                    let mid = (seg.start + seg.end) / 2
                    draw(seg,
                         start: SunburstDraw.lerp(mid, seg.start, t),
                         end: SunburstDraw.lerp(mid, seg.end, t),
                         bandIn: seg.band.inner, bandOut: seg.band.outer,
                         alpha: t)
                }
            }
        }
    }
}

// MARK: - 位置调色板(旭日图与分组列表圆点共用)

/// 位置 → 颜色的数学,抽出来是为了让左侧分组圆点取到分类扇区的真实颜色:
/// 圆点因此成为货真价实的图例(DaisyDisk 式),列表顺序 = 环上角度顺序,
/// 色相沿列表自然递进。
enum SunburstPalette {
    /// 位置 → 色相的分段曲线(DaisyDisk 排布):顶部从春绿起,
    /// 顺时针 黄 → 橙 → 红 → 粉 → 紫 → 蓝,发灰的青色只在收尾快速掠过。
    /// 数值递减穿过 0 表示沿色轮反向走,取模回 [0,1)。
    private static let hueStops: [(u: Double, hue: Double)] = [
        (0.00, 0.385), (0.25, 0.23), (0.38, 0.13), (0.50, 0.02),
        (0.62, -0.08), (0.75, -0.20), (0.88, -0.32), (1.00, -0.415),
    ]

    static func positionHue(_ start: Double, _ end: Double, offset: Double = 0) -> Double {
        let mid = (start + end) / 2
        var u = (mid + Double.pi / 2) / (2 * Double.pi) - offset
        u = (u.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
        let stops = hueStops
        var hue = stops[stops.count - 1].hue
        for i in 1..<stops.count where u <= stops[i].u {
            let (u0, h0) = stops[i - 1]
            let (u1, h1) = stops[i]
            hue = h0 + (h1 - h0) * ((u - u0) / (u1 - u0))
            break
        }
        return (hue.truncatingRemainder(dividingBy: 1) + 1)
            .truncatingRemainder(dividingBy: 1)
    }

    /// 最大工具的圆周位置,用作色轮偏移:主导项固定落在起点的春绿上。
    static func dominantHueOffset(groups: [VisibleGroup], total: Int64) -> Double {
        var angle = -Double.pi / 2
        var best: (bytes: Int64, u: Double) = (0, 0)
        for group in groups {
            let categorySweep = Double(group.total) / Double(total) * 2 * .pi
            var ruleAngle = angle
            for res in group.results {
                let sweep = Double(res.totalSize) / Double(total) * 2 * .pi
                let u = ((ruleAngle + sweep / 2) + Double.pi / 2) / (2 * Double.pi)
                if res.totalSize > best.bytes { best = (res.totalSize, u) }
                ruleAngle += sweep
            }
            angle += categorySweep
        }
        return best.u
    }

    /// 工具聚焦页条目环最多画多少段,之后并入灰色「其他」。
    /// entrySegments 与 entryColors 共用,保证图和列表图例同一口径。
    static let detailSegmentLimit = 40

    /// 工具聚焦页各条目扇区的真实填充色(entryID → 颜色),给右栏列表当逐行图例。
    /// 角度→色相与 entrySegments 同一套推导,饱和/亮度取 SunburstDraw.fillColor
    /// 的 depth 1 数值(亮/暗各一套),改那两处要同步这里。
    static func entryColors(for result: RuleScanResult, light: Bool) -> [String: Color] {
        guard result.totalSize > 0 else { return [:] }
        let shown = result.entries.prefix(detailSegmentLimit)
        let largest = shown.first?.size ?? 1
        let hueOffset = (Double(largest) / Double(result.totalSize) * 2 * .pi / 2) / (2 * Double.pi)
        var colors: [String: Color] = [:]
        var angle = -Double.pi / 2
        for entry in shown {
            let sweep = Double(entry.size) / Double(result.totalSize) * 2 * .pi
            colors[entry.id] = Color(
                hue: positionHue(angle, angle + sweep, offset: hueOffset),
                saturation: light ? 0.52 : 0.46,
                brightness: light ? 0.84 : 0.97)
            angle += sweep
        }
        return colors
    }

    /// 分类在总览环上的实际扇区色。饱和度/亮度取
    /// SunburstDraw.fillColor 的 depth 0 数值(亮/暗各一套),改那边要同步这里。
    static func categoryColor(_ category: CleanRule.Category,
                              groups: [VisibleGroup],
                              light: Bool) -> Color {
        let total = groups.reduce(Int64(0)) { $0 + $1.total }
        guard total > 0 else { return .teal }
        let offset = dominantHueOffset(groups: groups, total: total)
        var angle = -Double.pi / 2
        for group in groups {
            let sweep = Double(group.total) / Double(total) * 2 * .pi
            if group.category == category {
                return Color(hue: positionHue(angle, angle + sweep, offset: offset),
                             saturation: light ? 0.60 : 0.52,
                             brightness: light ? 0.80 : 0.94)
            }
            angle += sweep
        }
        return .teal
    }
}

// MARK: - 旭日图主视图

/// 深空旭日图,DaisyDisk 式多层同屏 + 钻取 + 位置彩虹配色 + 补间动画。
struct SunburstView: View {
    let model: AppModel

    @State private var hoverSegmentID: String?
    @State private var hoverLocation: CGPoint = .zero
    @State private var morphFrom: [Segment] = []
    @State private var morphProgress: Double = 1.0
    @State private var centerLabelNaturalWidth: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private func positionHue(_ start: Double, _ end: Double, offset: Double = 0) -> Double {
        SunburstPalette.positionHue(start, end, offset: offset)
    }

    private func dominantHueOffset(groups: [VisibleGroup], total: Int64) -> Double {
        SunburstPalette.dominantHueOffset(groups: groups, total: total)
    }

    // MARK: 分段构建

    private var segments: [Segment] { buildSegments(for: model.route) }

    private func buildSegments(for route: Route) -> [Segment] {
        switch route {
        case .overview: overviewSegments()
        case .category(let category): categorySegments(category)
        case .rule(let id): entrySegments(ruleID: id)
        }
    }

    /// 总览:三层同屏。分类 (0.22-0.46) / 工具 (0.46-0.72) / 条目簇 (0.72-0.96)。
    private func overviewSegments() -> [Segment] {
        let groups = model.visibleGroups
        let total = groups.reduce(Int64(0)) { $0 + $1.total }
        guard total > 0 else { return [] }

        let catBand = (0.17, 0.31)
        let ruleBand = (0.31, 0.45)
        let minRuleSweep = 0.025   // 小于 ~1.4° 的工具并入「较小项目」
        let hueOffset = dominantHueOffset(groups: groups, total: total)

        var result: [Segment] = []
        var angle = -Double.pi / 2

        for group in groups {
            let categorySweep = Double(group.total) / Double(total) * 2 * .pi
            result.append(Segment(
                id: "cat:\(group.category.rawValue)",
                kind: .category(group.category),
                start: angle, end: angle + categorySweep,
                band: catBand,
                hue: positionHue(angle, angle + categorySweep, offset: hueOffset),
                depth: 0,
                title: group.category.displayName,
                bytes: group.total,
                active: group.results.contains { model.selection(for: $0) != .none },
                hint: L("点击聚焦该分类")))

            var bigRules: [RuleScanResult] = []
            var smallBytes: Int64 = 0
            for res in group.results {
                let sweep = Double(res.totalSize) / Double(total) * 2 * .pi
                if sweep >= minRuleSweep { bigRules.append(res) } else { smallBytes += res.totalSize }
            }

            var ruleAngle = angle
            for res in bigRules {
                let sweep = Double(res.totalSize) / Double(total) * 2 * .pi
                let hue = positionHue(ruleAngle, ruleAngle + sweep, offset: hueOffset)
                result.append(Segment(
                    id: res.rule.id,
                    kind: .rule(res.rule.id),
                    start: ruleAngle, end: ruleAngle + sweep,
                    band: ruleBand,
                    hue: hue,
                    depth: 1,
                    title: res.rule.name,
                    bytes: res.totalSize,
                    active: model.selection(for: res) != .none,
                    hint: L("点击进入")))
                result.append(contentsOf: entryDecorations(
                    for: res, span: (ruleAngle, ruleAngle + sweep),
                    inner: 0.45, baseOuter: 0.59, maxOuter: 0.92,
                    hueOffset: hueOffset, maxCount: 12))
                ruleAngle += sweep
            }

            if smallBytes > 0 {
                let sweep = Double(smallBytes) / Double(total) * 2 * .pi
                result.append(Segment(
                    id: "small:\(group.category.rawValue)",
                    kind: .category(group.category),
                    start: ruleAngle, end: ruleAngle + sweep,
                    band: ruleBand,
                    hue: nil,
                    depth: 1,
                    title: L("较小项目"),
                    bytes: smallBytes,
                    active: false,
                    hint: L("点击聚焦该分类查看")))
            }
            angle += categorySweep
        }
        return result
    }

    /// 分类聚焦:两层等厚。工具 (0.20-0.36) / 条目簇尖刺 (0.36 起)。
    private func categorySegments(_ category: CleanRule.Category) -> [Segment] {
        guard let group = model.visibleGroups.first(where: { $0.category == category }),
              group.total > 0 else { return [] }

        let ruleBand = (0.20, 0.36)

        // 组内最大工具为色轮锚点(主导项=春绿)
        var probe = -Double.pi / 2
        var best: (bytes: Int64, u: Double) = (0, 0)
        for res in group.results {
            let sweep = Double(res.totalSize) / Double(group.total) * 2 * .pi
            let u = ((probe + sweep / 2) + Double.pi / 2) / (2 * Double.pi)
            if res.totalSize > best.bytes { best = (res.totalSize, u) }
            probe += sweep
        }
        let hueOffset = best.u

        var result: [Segment] = []
        var angle = -Double.pi / 2
        for res in group.results {
            let sweep = Double(res.totalSize) / Double(group.total) * 2 * .pi
            let hue = positionHue(angle, angle + sweep, offset: hueOffset)
            result.append(Segment(
                id: res.rule.id,
                kind: .rule(res.rule.id),
                start: angle, end: angle + sweep,
                band: ruleBand,
                hue: hue,
                depth: 1,
                title: res.rule.name,
                bytes: res.totalSize,
                active: model.selection(for: res) != .none,
                hint: L("点击进入")))
            result.append(contentsOf: entryDecorations(
                for: res, span: (angle, angle + sweep),
                inner: 0.36, baseOuter: 0.50, maxOuter: 0.90,
                hueOffset: hueOffset, maxCount: 16))
            angle += sweep
        }
        return result
    }

    /// 某工具的条目簇:DaisyDisk 式变长尖刺,越大伸得越远(点击等同进入该工具)。
    private func entryDecorations(
        for res: RuleScanResult, span: (Double, Double),
        inner: Double, baseOuter: Double, maxOuter: Double,
        hueOffset: Double, maxCount: Int
    ) -> [Segment] {
        let sweepTotal = span.1 - span.0
        guard res.entries.count > 1, sweepTotal > 0.05, res.totalSize > 0,
              let largest = res.entries.first?.size, largest > 0 else { return [] }

        var result: [Segment] = []
        var angle = span.0
        for entry in res.entries.prefix(maxCount) {
            let sweep = Double(entry.size) / Double(res.totalSize) * sweepTotal
            if sweep < 0.006 { break }  // 已按大小降序,后面只会更小
            let relative = pow(Double(entry.size) / Double(largest), 0.6)
            result.append(Segment(
                id: "deco:\(entry.id)",
                kind: .rule(res.rule.id),
                start: angle, end: angle + sweep,
                band: (inner, baseOuter + relative * (maxOuter - baseOuter)),
                hue: positionHue(angle, angle + sweep, offset: hueOffset),
                depth: 2,
                title: entry.displayName,
                bytes: entry.size,
                active: model.isSelected(entry),
                hint: L("点击进入 \(res.rule.name)")))
            angle += sweep
        }
        return result
    }

    /// 工具聚焦:整圈条目 (0.30-0.94),彩虹按条目位置铺开,点条目 = 勾选。
    private func entrySegments(ruleID: String) -> [Segment] {
        guard let res = model.result(withID: ruleID), res.totalSize > 0 else { return [] }
        let selectable = res.rule.safety != .reportOnly
        let maxSegments = SunburstPalette.detailSegmentLimit

        let shown = Array(res.entries.prefix(maxSegments))
        let restBytes = res.entries.dropFirst(maxSegments).reduce(Int64(0)) { $0 + $1.size }

        let largest = shown.first?.size ?? 1
        let hueOffset = (Double(largest) / Double(res.totalSize) * 2 * .pi / 2) / (2 * Double.pi)
        var result: [Segment] = []
        var angle = -Double.pi / 2
        for entry in shown {
            let sweep = Double(entry.size) / Double(res.totalSize) * 2 * .pi
            let relative = pow(Double(entry.size) / Double(max(largest, 1)), 0.6)
            result.append(Segment(
                id: entry.id,
                kind: .entry(ruleID: ruleID, entryID: entry.id),
                start: angle, end: angle + sweep,
                band: (0.26, 0.44 + relative * 0.44),
                hue: positionHue(angle, angle + sweep, offset: hueOffset),
                depth: 1,
                title: entry.displayName,
                bytes: entry.size,
                active: model.isSelected(entry),
                hint: selectable ? L("点击勾选/取消") : nil))
            angle += sweep
        }
        if restBytes > 0 {
            let sweep = Double(restBytes) / Double(res.totalSize) * 2 * .pi
            result.append(Segment(
                id: "other",
                kind: .other,
                start: angle, end: angle + sweep,
                band: (0.26, 0.44),
                hue: nil,
                depth: 1,
                title: L("其他 \(res.entries.count - maxSegments) 项"),
                bytes: restBytes,
                active: false,
                hint: nil))
        }
        return result
    }

    /// 中心返回区半径(随聚焦层级放大)。
    private var centerHitRadius: Double {
        switch model.route {
        case .overview: 0.16
        case .category: 0.18
        case .rule: 0.22
        }
    }

    // MARK: 视图

    var body: some View {
        GeometryReader { geo in
            let segs = segments
            ZStack {
                MorphCanvas(
                    progress: morphProgress,
                    from: morphFrom,
                    to: segs,
                    hoverID: hoverSegmentID,
                    light: colorScheme == .light)
                centerLabel
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) {
                        centerLabelNaturalWidth = $0
                    }
                    .scaleEffect(centerLabelScale(in: geo.size))
                if let id = hoverSegmentID, let seg = segs.first(where: { $0.id == id }) {
                    tooltip(for: seg)
                        .position(
                            x: min(max(hoverLocation.x, 100), geo.size.width - 100),
                            y: max(hoverLocation.y - 36, 24))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point):
                    hoverLocation = point
                    hoverSegmentID = hitTest(point, in: geo.size, segments: segs)?.id
                case .ended:
                    hoverSegmentID = nil
                }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                handleTap(point, in: geo.size, segments: segs)
            }
        }
        .onChange(of: model.route) { oldRoute, _ in
            // 以旧路由重建旧布局作为补间起点,新布局旋转展开进场
            morphFrom = buildSegments(for: oldRoute)
            morphProgress = 0
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                morphProgress = 1
            }
        }
    }

    // MARK: 中心

    /// 圆心洞里能放文字的宽度。洞的内径 = 画布半径 × 最内层 band 起点
    /// (总览 catBand 0.17 / 分类 ruleBand 0.20 / 工具 0.26,改 band 时要同步)。
    private func centerHoleWidth(in size: CGSize) -> CGFloat {
        let radius = max(min(size.width, size.height) / 2 - 24, 0)
        let hole: Double = switch model.route {
        case .overview: 0.17
        case .category: 0.20
        case .rule: 0.26
        }
        return radius * hole * 2 * 0.92
    }

    /// 整块等比缩放,大数字和下面的小字始终保持同一比例,
    /// 不用 minimumScaleFactor——那是每行各缩各的,层级会变形。
    private func centerLabelScale(in size: CGSize) -> CGFloat {
        guard centerLabelNaturalWidth > 0 else { return 1 }
        return min(1, centerHoleWidth(in: size) / centerLabelNaturalWidth)
    }

    @ViewBuilder
    private var centerLabel: some View {
        VStack(spacing: 3) {
            if model.isBusy {
                // 扫描过程中数字随结果不断滚动上涨,进度放数字下方
                bigNumber(model.totalBytes, gradient: false)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("扫描中 \(model.scanProgressText)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else {
                switch model.route {
                case .overview:
                    if model.selectedBytes > 0 {
                        bigNumber(model.selectedBytes, gradient: true)
                        Text(L("已选待清理 · 共 \(Formatting.bytes(model.totalBytes))"))
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        bigNumber(model.totalBytes, gradient: false)
                        Text(L("点击扇区深入")).font(.caption2).foregroundStyle(.tertiary)
                    }
                case .category(let category):
                    bigNumber(model.categoryBytes(category), gradient: false)
                    Text(category.displayName).font(.caption2).foregroundStyle(.secondary)
                case .rule(let id):
                    if let res = model.result(withID: id) {
                        bigNumber(res.totalSize, gradient: model.selection(for: res) != .none)
                        Text(res.rule.name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func bigNumber(_ bytes: Int64, gradient: Bool) -> some View {
        AnimatedBytes(bytes: bytes, gradient: gradient)
    }

    private func tooltip(for seg: Segment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(seg.title).font(.caption.weight(.medium))
            Text(Formatting.bytes(seg.bytes))
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            if let hint = seg.hint {
                Text(hint).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.cardStroke))
    }

    // MARK: 交互

    private func hitTest(_ point: CGPoint, in size: CGSize, segments: [Segment]) -> Segment? {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 24
        guard radius > 0 else { return nil }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let ratio = sqrt(dx * dx + dy * dy) / radius

        var theta = atan2(dy, dx)                       // -π..π,自 3 点钟方向
        if theta < -Double.pi / 2 { theta += 2 * .pi }  // 对齐绘制起点(顶部)

        return segments.first { seg in
            ratio >= seg.band.inner && ratio <= seg.band.outer + 0.03
                && theta >= seg.start && theta < seg.end
        }
    }

    private func handleTap(_ point: CGPoint, in size: CGSize, segments: [Segment]) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 24
        let distance = hypot(point.x - center.x, point.y - center.y)

        // 点中心圆:逐级返回
        if distance < radius * centerHitRadius {
            goBack()
            return
        }

        guard let seg = hitTest(point, in: size, segments: segments) else { return }
        switch seg.kind {
        case .category(let category):
            model.route = .category(category)
        case .rule(let id):
            model.route = .rule(id)
        case .entry(let ruleID, let entryID):
            guard let res = model.result(withID: ruleID) else { return }
            model.toggleEntry(res, entryID)
        case .other:
            break
        }
    }

    private func goBack() {
        switch model.route {
        case .overview:
            break
        case .category:
            model.route = .overview
        case .rule(let id):
            if let res = model.result(withID: id) {
                model.route = .category(res.rule.category)
            } else {
                model.route = .overview
            }
        }
    }
}
