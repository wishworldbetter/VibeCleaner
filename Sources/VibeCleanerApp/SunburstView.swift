import SwiftUI
import CleanerCore

/// 深空旭日图,DaisyDisk 式钻取:
/// - 总览:内环分类、外环工具;点分类聚焦分类,点工具进入该工具
/// - 聚焦工具后:整圈变成它的条目,点条目 = 勾选/取消
/// - 点中心圆逐级返回
struct SunburstView: View {
    let model: AppModel

    @State private var hoverSegmentID: String?
    @State private var hoverLocation: CGPoint = .zero

    // 半径比例(相对可用半径)
    private let categoryInner = 0.50
    private let categoryOuter = 0.66
    private let ruleInner = 0.69
    private let ruleOuter = 0.97
    private let focusInner = 0.54
    private let focusOuter = 0.97
    private let centerHitRadius = 0.46
    private let maxEntrySegments = 40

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
        let color: Color
        let title: String
        let bytes: Int64
        let active: Bool
        let hint: String?
    }

    // MARK: - 分段构建

    private var segments: [Segment] {
        switch model.route {
        case .overview: overviewSegments
        case .category(let category): categorySegments(category)
        case .rule(let id): entrySegments(ruleID: id)
        }
    }

    private var overviewSegments: [Segment] {
        let groups = model.visibleGroups
        let total = groups.reduce(Int64(0)) { $0 + $1.total }
        guard total > 0 else { return [] }

        var result: [Segment] = []
        var angle = -Double.pi / 2

        for group in groups {
            let categorySweep = Double(group.total) / Double(total) * 2 * .pi
            result.append(Segment(
                id: "cat:\(group.category.rawValue)",
                kind: .category(group.category),
                start: angle, end: angle + categorySweep,
                band: (categoryInner, categoryOuter),
                color: Theme.categoryColor(group.category),
                title: group.category.displayName,
                bytes: group.total,
                active: group.results.contains { model.selection(for: $0) != .none },
                hint: "点击聚焦该分类"))

            var ruleAngle = angle
            for res in group.results {
                let sweep = Double(res.totalSize) / Double(total) * 2 * .pi
                result.append(Segment(
                    id: res.rule.id,
                    kind: .rule(res.rule.id),
                    start: ruleAngle, end: ruleAngle + sweep,
                    band: (ruleInner, ruleOuter),
                    color: RuleStyle.style(for: res.rule).color,
                    title: res.rule.name,
                    bytes: res.totalSize,
                    active: model.selection(for: res) != .none,
                    hint: "点击进入"))
                ruleAngle += sweep
            }
            angle += categorySweep
        }
        return result
    }

    private func categorySegments(_ category: CleanRule.Category) -> [Segment] {
        guard let group = model.visibleGroups.first(where: { $0.category == category }),
              group.total > 0 else { return [] }

        var result: [Segment] = []
        var angle = -Double.pi / 2
        for res in group.results {
            let sweep = Double(res.totalSize) / Double(group.total) * 2 * .pi
            result.append(Segment(
                id: res.rule.id,
                kind: .rule(res.rule.id),
                start: angle, end: angle + sweep,
                band: (focusInner, focusOuter),
                color: RuleStyle.style(for: res.rule).color,
                title: res.rule.name,
                bytes: res.totalSize,
                active: model.selection(for: res) != .none,
                hint: "点击进入"))
            angle += sweep
        }
        return result
    }

    private func entrySegments(ruleID: String) -> [Segment] {
        guard let res = model.result(withID: ruleID), res.totalSize > 0 else { return [] }
        let selectable = res.rule.safety != .reportOnly
        let color = RuleStyle.style(for: res.rule).color

        let shown = Array(res.entries.prefix(maxEntrySegments))
        let restBytes = res.entries.dropFirst(maxEntrySegments).reduce(Int64(0)) { $0 + $1.size }

        var result: [Segment] = []
        var angle = -Double.pi / 2
        for entry in shown {
            let sweep = Double(entry.size) / Double(res.totalSize) * 2 * .pi
            result.append(Segment(
                id: entry.id,
                kind: .entry(ruleID: ruleID, entryID: entry.id),
                start: angle, end: angle + sweep,
                band: (focusInner, focusOuter),
                color: color,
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
                band: (focusInner, focusOuter),
                color: .gray,
                title: "其他 \(res.entries.count - maxEntrySegments) 项",
                bytes: restBytes,
                active: false,
                hint: nil))
        }
        return result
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
                if seg.active || hovered { rOut += 5 }

                let sweep = seg.end - seg.start
                let inset = min(0.008, sweep / 4)
                let path = arcPath(
                    center: center, rInner: rIn, rOuter: rOut,
                    start: seg.start + inset, end: seg.end - inset)

                let opacity: Double =
                    if seg.active { 1.0 }
                    else if hovered { 0.9 }
                    else { 0.38 }

                if seg.active || hovered {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 9))
                        layer.fill(path, with: .color(seg.color.opacity(0.5)))
                    }
                }
                context.fill(path, with: .radialGradient(
                    Gradient(colors: [
                        seg.color.opacity(opacity * 0.72),
                        seg.color.opacity(opacity),
                    ]),
                    center: center, startRadius: rIn, endRadius: rOut))
            }
        }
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
                            .frame(maxWidth: 130)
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
            .font(.system(size: 28, weight: .bold, design: .rounded))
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
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = sqrt(dx * dx + dy * dy)
        guard radius > 0 else { return nil }
        let ratio = distance / radius

        var theta = atan2(dy, dx)                       // -π..π,自 3 点钟方向
        if theta < -Double.pi / 2 { theta += 2 * .pi }  // 对齐绘制起点(顶部)

        return segments.first { seg in
            ratio >= seg.band.inner && ratio <= seg.band.outer + 0.035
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
