import SwiftUI
import CleanerCore

/// 深空旭日图,DaisyDisk 式多层同屏 + 钻取 + 位置彩虹配色:
/// - 色相跟随扇区在圆周上的位置(红→橙→黄→绿→蓝→紫),外层比内层更浅
/// - 未选中为高亮度粉彩;选中变鲜艳并发光外扩;「较小/其他」为灰
/// - 总览三层:分类 → 工具 → 条目簇;点分类聚焦、点工具进入、点条目勾选、点中心返回
struct SunburstView: View {
    let model: AppModel

    @State private var hoverSegmentID: String?
    @State private var hoverLocation: CGPoint = .zero

    private enum Kind {
        case category(CleanRule.Category)
        case rule(String)
        case entry(ruleID: String, entryID: String)
        case other
    }

    private struct Segment: Identifiable {
        let id: String
        let kind: Kind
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

    /// 色相 = 圆周位置(顶部起 0.83 圈色轮,避免首尾都是红)。
    private func positionHue(_ start: Double, _ end: Double) -> Double {
        let mid = (start + end) / 2
        let normalized = (mid + Double.pi / 2) / (2 * Double.pi)
        return (normalized * 0.83).truncatingRemainder(dividingBy: 1)
    }

    // MARK: - 分段构建

    private var segments: [Segment] {
        switch model.route {
        case .overview: overviewSegments
        case .category(let category): categorySegments(category)
        case .rule(let id): entrySegments(ruleID: id)
        }
    }

    /// 总览:三层同屏。分类 (0.32-0.46) / 工具 (0.48-0.76) / 条目簇 (0.78-0.97)。
    private var overviewSegments: [Segment] {
        let groups = model.visibleGroups
        let total = groups.reduce(Int64(0)) { $0 + $1.total }
        guard total > 0 else { return [] }

        let catBand = (0.32, 0.46)
        let ruleBand = (0.48, 0.76)
        let entryBand = (0.78, 0.97)
        let minRuleSweep = 0.025   // 小于 ~1.4° 的工具并入「较小项目」

        var result: [Segment] = []
        var angle = -Double.pi / 2

        for group in groups {
            let categorySweep = Double(group.total) / Double(total) * 2 * .pi
            result.append(Segment(
                id: "cat:\(group.category.rawValue)",
                kind: .category(group.category),
                start: angle, end: angle + categorySweep,
                band: catBand,
                hue: positionHue(angle, angle + categorySweep),
                depth: 0,
                title: group.category.displayName,
                bytes: group.total,
                active: group.results.contains { model.selection(for: $0) != .none },
                hint: "点击聚焦该分类"))

            // 大工具单独成扇区,碎片合并
            var bigRules: [RuleScanResult] = []
            var smallBytes: Int64 = 0
            for res in group.results {
                let sweep = Double(res.totalSize) / Double(total) * 2 * .pi
                if sweep >= minRuleSweep { bigRules.append(res) } else { smallBytes += res.totalSize }
            }

            var ruleAngle = angle
            for res in bigRules {
                let sweep = Double(res.totalSize) / Double(total) * 2 * .pi
                let hue = positionHue(ruleAngle, ruleAngle + sweep)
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
                    hint: "点击进入"))

                // 条目簇:在工具的角度范围内向外爆发,继承工具色相
                result.append(contentsOf: entryDecorations(
                    for: res, span: (ruleAngle, ruleAngle + sweep),
                    band: entryBand, hue: hue, maxCount: 12))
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
                    title: "较小项目",
                    bytes: smallBytes,
                    active: false,
                    hint: "点击聚焦该分类查看"))
            }
            angle += categorySweep
        }
        return result
    }

    /// 分类聚焦:两层。工具 (0.38-0.68) / 条目簇 (0.70-0.95),彩虹重新铺满整圈。
    private func categorySegments(_ category: CleanRule.Category) -> [Segment] {
        guard let group = model.visibleGroups.first(where: { $0.category == category }),
              group.total > 0 else { return [] }

        let ruleBand = (0.38, 0.68)
        let entryBand = (0.70, 0.95)

        var result: [Segment] = []
        var angle = -Double.pi / 2
        for res in group.results {
            let sweep = Double(res.totalSize) / Double(group.total) * 2 * .pi
            let hue = positionHue(angle, angle + sweep)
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
                hint: "点击进入"))
            result.append(contentsOf: entryDecorations(
                for: res, span: (angle, angle + sweep),
                band: entryBand, hue: hue, maxCount: 16))
            angle += sweep
        }
        return result
    }

    /// 某工具的条目簇(展示层,点击等同进入该工具)。
    private func entryDecorations(
        for res: RuleScanResult, span: (Double, Double),
        band: (Double, Double), hue: Double, maxCount: Int
    ) -> [Segment] {
        let sweepTotal = span.1 - span.0
        guard res.entries.count > 1, sweepTotal > 0.05, res.totalSize > 0 else { return [] }

        var result: [Segment] = []
        var angle = span.0
        for entry in res.entries.prefix(maxCount) {
            let sweep = Double(entry.size) / Double(res.totalSize) * sweepTotal
            if sweep < 0.006 { break }  // 已按大小降序,后面只会更小
            result.append(Segment(
                id: "deco:\(entry.id)",
                kind: .rule(res.rule.id),
                start: angle, end: angle + sweep,
                band: band,
                hue: hue,
                depth: 2,
                title: entry.displayName,
                bytes: entry.size,
                active: model.isSelected(entry),
                hint: "点击进入 \(res.rule.name)"))
            angle += sweep
        }
        return result
    }

    /// 工具聚焦:整圈条目 (0.50-0.97),彩虹按条目位置铺开,点条目 = 勾选。
    private func entrySegments(ruleID: String) -> [Segment] {
        guard let res = model.result(withID: ruleID), res.totalSize > 0 else { return [] }
        let selectable = res.rule.safety != .reportOnly
        let band = (0.50, 0.97)
        let maxSegments = 40

        let shown = Array(res.entries.prefix(maxSegments))
        let restBytes = res.entries.dropFirst(maxSegments).reduce(Int64(0)) { $0 + $1.size }

        var result: [Segment] = []
        var angle = -Double.pi / 2
        for entry in shown {
            let sweep = Double(entry.size) / Double(res.totalSize) * 2 * .pi
            result.append(Segment(
                id: entry.id,
                kind: .entry(ruleID: ruleID, entryID: entry.id),
                start: angle, end: angle + sweep,
                band: band,
                hue: positionHue(angle, angle + sweep),
                depth: 1,
                title: entry.displayName,
                bytes: entry.size,
                active: model.isSelected(entry),
                hint: selectable ? "点击勾选/取消" : nil))
            angle += sweep
        }
        if restBytes > 0 {
            let sweep = Double(restBytes) / Double(res.totalSize) * 2 * .pi
            result.append(Segment(
                id: "other",
                kind: .other,
                start: angle, end: angle + sweep,
                band: band,
                hue: nil,
                depth: 1,
                title: "其他 \(res.entries.count - maxSegments) 项",
                bytes: restBytes,
                active: false,
                hint: nil))
        }
        return result
    }

    /// 中心返回区半径(随聚焦层级放大)。
    private var centerHitRadius: Double {
        switch model.route {
        case .overview: 0.28
        case .category: 0.34
        case .rule: 0.46
        }
    }

    // MARK: - 视图

    var body: some View {
        GeometryReader { geo in
            let segs = segments
            ZStack {
                canvas(segs)
                centerLabel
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
    }

    private func canvas(_ segs: [Segment]) -> some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 10

            for seg in segs {
                let hovered = seg.id == hoverSegmentID
                let rIn = radius * seg.band.inner
                var rOut = radius * seg.band.outer
                if seg.active || hovered { rOut += 4 }

                let sweep = seg.end - seg.start
                let inset = min(0.007, sweep / 4)
                let path = arcPath(
                    center: center, rInner: rIn, rOuter: rOut,
                    start: seg.start + inset, end: seg.end - inset)

                let fill = fillColor(for: seg, hovered: hovered)

                if seg.active || hovered {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 8))
                        layer.fill(path, with: .color(fill.opacity(0.5)))
                    }
                }
                context.fill(path, with: .radialGradient(
                    Gradient(colors: [fill.opacity(0.82), fill]),
                    center: center, startRadius: rIn, endRadius: rOut))
            }
        }
    }

    /// DaisyDisk 式配色:高亮度粉彩,外层更浅;选中变鲜艳,灰色留给「较小/其他」。
    private func fillColor(for seg: Segment, hovered: Bool) -> Color {
        guard let hue = seg.hue else {
            return Color(white: hovered ? 0.62 : 0.42)
        }
        if seg.active {
            return Color(hue: hue, saturation: 0.85, brightness: 1.0)
        }
        if hovered {
            return Color(hue: hue, saturation: 0.72, brightness: 1.0)
        }
        let saturation = [0.60, 0.50, 0.40][seg.depth]
        let brightness = [0.86, 0.94, 1.0][seg.depth]
        return Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    private func arcPath(center: CGPoint, rInner: CGFloat, rOuter: CGFloat,
                         start: Double, end: Double) -> Path {
        var path = Path()
        path.addArc(center: center, radius: rOuter,
                    startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        path.addArc(center: center, radius: rInner,
                    startAngle: .radians(end), endAngle: .radians(start), clockwise: true)
        path.closeSubpath()
        return path
    }

    // MARK: - 中心

    @ViewBuilder
    private var centerLabel: some View {
        VStack(spacing: 3) {
            if model.isBusy {
                ProgressView().controlSize(.small)
                Text("扫描中 \(model.scanProgressText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                switch model.route {
                case .overview:
                    if model.selectedBytes > 0 {
                        Text("已选待清理").font(.caption).foregroundStyle(.secondary)
                        bigNumber(model.selectedBytes, gradient: true)
                        Text("共 \(Formatting.bytes(model.totalBytes))")
                            .font(.caption2).foregroundStyle(.tertiary).monospacedDigit()
                    } else {
                        Text("共发现").font(.caption).foregroundStyle(.secondary)
                        bigNumber(model.totalBytes, gradient: false)
                        Text("点击扇区深入").font(.caption2).foregroundStyle(.tertiary)
                    }
                case .category(let category):
                    Text(category.displayName).font(.caption).foregroundStyle(.secondary)
                    bigNumber(model.categoryBytes(category), gradient: false)
                    backHint
                case .rule(let id):
                    if let res = model.result(withID: id) {
                        Text(res.rule.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 150)
                        bigNumber(res.totalSize, gradient: model.selection(for: res) != .none)
                        backHint
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func bigNumber(_ bytes: Int64, gradient: Bool) -> some View {
        Text(Formatting.bytes(bytes))
            .font(.system(size: 26, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(bytes)))
            .animation(.snappy, value: bytes)
            .foregroundStyle(
                gradient ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(.primary))
    }

    private var backHint: some View {
        Label("点中心返回", systemImage: "arrow.uturn.backward")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .labelStyle(.titleAndIcon)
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

    // MARK: - 交互

    private func hitTest(_ point: CGPoint, in size: CGSize, segments: [Segment]) -> Segment? {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 10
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
        let radius = min(size.width, size.height) / 2 - 10
        let distance = hypot(point.x - center.x, point.y - center.y)

        // 点中心圆:逐级返回
        if distance < radius * centerHitRadius {
            goBack()
            return
        }

        guard let seg = hitTest(point, in: size, segments: segments) else { return }
        switch seg.kind {
        case .category(let category):
            withAnimation(.snappy) { model.route = .category(category) }
        case .rule(let id):
            withAnimation(.snappy) { model.route = .rule(id) }
        case .entry(let ruleID, let entryID):
            guard let res = model.result(withID: ruleID) else { return }
            model.toggleEntry(res, entryID)
        case .other:
            break
        }
    }

    private func goBack() {
        withAnimation(.snappy) {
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
}
