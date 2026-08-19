import SwiftUI
import AppKit
import CleanerCore

/// 语言切换的宿主。
///
/// 换语言靠给内容视图换 identity 来整树重建(所有文案都是渲染时现取的)。
/// model 必须持在重建范围之外——否则切一次语言就把扫描结果和勾选状态清空、
/// 白扫一遍。
struct RootView: View {
    @State private var model = AppModel()
    @State private var language = Localization.language

    var body: some View {
        ContentView(model: model, language: $language)
            // 取词由 L() 自己挑 bundle 完成;这里同步 env locale 是为了另外两件事:
            // 日期/数字等格式化跟着走,以及给任何直接用 LocalizedStringKey 的
            // SwiftUI 字面量兜底(那条路径不经过 L())。
            .environment(\.locale, Locale(identifier: Localization.effectiveLanguage.rawValue))
            .id(language)
    }
}

struct ContentView: View {
    let model: AppModel
    @Binding var language: AppLanguage
    @State private var showCleanConfirm = false
    // 首次打开默认深色(品牌主视觉);用户在菜单里切过之后就跟随所存偏好
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .dark
    // 首次取用即启动 Sparkle(发布版会顺带排定后台检查)
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        ZStack {
            NebulaBackground()
            VStack(spacing: 0) {
                topBar
                HStack(alignment: .top, spacing: 28) {
                    SunburstView(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    rightPanel
                        .frame(width: 540)
                }
                .padding(.horizontal, 28)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .preferredColorScheme(appearanceMode.colorScheme)
        // 品牌 tint:亮色下用加深的 accentA,系统 teal 在白底上会发虚
        .tint(Theme.accentA)
        // 换语言会重建本视图,task 也跟着重跑一次——已经扫过就别再扫
        .task { if model.results.isEmpty { model.scan() } }
        .frame(minWidth: 1080, minHeight: 680)
    }

    // MARK: - 顶栏(隐藏系统标题栏后的自定义栏)

    private var topBar: some View {
        // model 由 RootView 持有(见那里的注释),这里取 binding 用 @Bindable
        @Bindable var model = model
        return HStack(spacing: 12) {
            BrandMark(size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "VibeCleaner")
                    .font(.title3.weight(.bold))
                Text(L("开发者缓存清理"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                model.scan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.cardStroke))
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .keyboardShortcut("r", modifiers: .command)
            .help(L("重新扫描 (⌘R)"))

            Menu {
                Toggle(L("显示空项"), isOn: $model.showEmptyRules)
                Divider()
                Picker(L("外观"), selection: $appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Picker(L("语言"), selection: Binding(
                    get: { language },
                    set: {
                        Localization.language = $0
                        language = $0        // 触发整树重建,立刻换语言
                    }
                )) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                Divider()
                Button(L("检查更新…")) { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    // borderlessButton 菜单默认染 tint 色,和旁边刷新按钮不成对
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 30)
                    .background(Theme.card, in: Circle())
                    .overlay(Circle().stroke(Theme.cardStroke))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 30)
        }
        .padding(.leading, 84)   // 给左上角红绿灯留位
        .padding(.trailing, 24)
        .frame(height: 58)
        // macOS 把窗口的初始键盘焦点给第一个可聚焦控件,而这里除了顶栏两个按钮
        // 没有别的能把焦点接走,刷新按钮就一直挂着蓝色焦点环。⌘R 不受影响。
        .focusEffectDisabled()
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    // MARK: - 右侧面板(总览卡片 / 规则详情)

    @ViewBuilder
    private var rightPanel: some View {
        switch model.route {
        case .overview:
            overviewList(filter: nil)
        case .category(let category):
            overviewList(filter: category)
        case .rule(let id):
            if let result = model.result(withID: id) {
                RuleDetailPanel(result: result, model: model)
            } else {
                ContentUnavailableView(L("该项已不存在"), systemImage: "questionmark.folder")
            }
        }
    }

    private func overviewList(filter: CleanRule.Category?) -> some View {
        let groups = model.visibleGroups.filter { filter == nil || $0.category == filter }
        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 22) {
                if filter != nil {
                    Button {
                        withAnimation(.snappy) { model.route = .overview }
                    } label: {
                        Label(L("全部分类"), systemImage: "chevron.left")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                }

                if groups.isEmpty && !model.isBusy {
                    ContentUnavailableView(
                        L("已经很干净了"),
                        systemImage: "sparkles",
                        description: Text(L("没有发现可清理的缓存;可在右上角选项里打开「显示空项」"))
                    )
                    .padding(.top, 80)
                } else {
                    ForEach(groups, id: \.category) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            GroupHeader(group: group, model: model)

                            if model.isExpanded(group.category) {
                                VStack(spacing: 6) {
                                    ForEach(group.results) { result in
                                        RuleCard(result: result, model: model)
                                    }
                                }
                                // 缩进到分组标题的文字起点,层级一眼可见
                                .padding(.leading, 18)
                                // 只淡入淡出:展开的「打开」感由 LazyVStack 自己的高度
                                // 动画交代。加 .move 会让这一坨额外平移自身高度,和下方
                                // 行的重排叠在一起,看着就是整篇在上下窜。
                                .transition(.opacity)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .padding(.bottom, 16)
        }
        .animation(.snappy, value: model.showEmptyRules)
    }

    // MARK: - 底部状态 + 操作条

    /// 磁盘余量是全局状态,「清理」是全局操作,住同一条通栏(类似访达底栏),
    /// 任何页面都可见——之前磁盘卡钉在右栏底部,跟贴顶的列表隔着大半个面板的
    /// 真空,一进分类/详情还会消失。左边是现状(剩余多少),右边是决定
    /// (勾了多少、清完剩多少),完整分解收进悬停弹层。
    private var bottomBar: some View {
        HStack(spacing: 14) {
            if let disk = model.diskSpace {
                DiskStatusSegment(
                    disk: disk,
                    cleanable: model.directlyCleanableBytes,
                    reportOnly: model.reportOnlyBytes)
                .layoutPriority(1)
            }

            if let summary = model.lastSummary {
                Label(summary.text, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .lineLimit(1)   // 空间不够先截它,状态和按钮不让步
            }

            Spacer(minLength: 24)

            Text(selectionStatus)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)

            Button {
                showCleanConfirm = true
            } label: {
                Label(
                    model.selectedBytes > 0
                        ? L("清理 \(Formatting.bytes(model.selectedBytes))") : L("清理"),
                    systemImage: "sparkles"
                )
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(
                        model.selectedBytes > 0
                            ? AnyShapeStyle(Theme.accentGradient)
                            : AnyShapeStyle(Theme.disabledPill)))
                .foregroundStyle(
                    model.selectedBytes > 0
                        ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.secondary))
                .shadow(
                    color: model.selectedBytes > 0 ? .teal.opacity(0.45) : .clear,
                    radius: 14, y: 2)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .disabled(model.isBusy || model.selectedBytes == 0)
            .confirmationDialog(
                L("清理选中的 \(model.selectedEntryCount) 项,共 \(Formatting.bytes(model.selectedBytes))?"),
                isPresented: $showCleanConfirm
            ) {
                Button(L("移到废纸篓")) { model.clean(method: .trash) }
                Button(L("直接删除(立即释放空间)"), role: .destructive) { model.clean(method: .delete) }
                Button(L("取消"), role: .cancel) {}
            } message: {
                Text(L("标记为「安全」的缓存删除后会由对应工具自动重建。"))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Theme.cardStroke))
        // 封个最大宽度居中:通栏在宽窗口下会拉满整个底边,中间一大段空,
        // 两头顶到角落。960 够左右两组内容各自呼吸,窗口再宽只多留白。
        .frame(maxWidth: 960)
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
    }

    /// 勾了东西就把「已选」换算成清理后的剩余空间——和左边磁盘段的
    /// 「剩余 X」构成 现在 → 清理后;按实际勾选量算,不是按全部可清理。
    private var selectionStatus: String {
        guard model.selectedBytes > 0, let disk = model.diskSpace else {
            return L("已选 \(model.selectedEntryCount) 项")
        }
        let after = min(disk.available + model.selectedBytes, disk.total)
        return L("已选 \(model.selectedEntryCount) 项 · 清理后剩余 \(Formatting.bytes(after))")
    }
}

// MARK: - 总览规则卡片

private struct RuleCard: View {
    let result: RuleScanResult
    let model: AppModel

    @State private var hovering = false

    private var rule: CleanRule { result.rule }
    private var style: RuleStyle { RuleStyle.style(for: rule) }
    private var selection: RuleSelection { model.selection(for: result) }
    private var selectable: Bool { rule.safety != .reportOnly && result.totalSize > 0 }

    var body: some View {
        Button {
            // 点卡片 = 进入详情;勾选走右侧圆圈
            withAnimation(.snappy) { model.route = .rule(rule.id) }
        } label: {
            HStack(spacing: 12) {
                RuleIconTile(rule: rule, size: 22)

                // 说明文字挪进详情页:总览一行 24 条,每条再顶一行静态文案就是一堵墙,
                // 而那句话既不影响删不删、也不影响删哪个。悬停仍能看到。
                HStack(spacing: 6) {
                    Text(rule.name)
                        .font(.callout.weight(.medium))
                    if rule.safety != .safe {
                        SafetyBadge(safety: rule.safety)
                    }
                }
                .help(([rule.note] + rule.paths).joined(separator: "\n"))

                Spacer(minLength: 10)

                Text(Formatting.bytes(result.totalSize))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(result.totalSize > 0 ? .primary : .tertiary)

                Button {
                    model.toggleRule(result)
                } label: {
                    checkbox
                }
                .buttonStyle(.borderless)
                .disabled(!selectable)
                .help(selectable ? L("勾选/取消整组") : "")

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 与分组标题行同款:平时无底,悬停浮出;整屏卡片会显得块块相逼
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? Theme.card : .clear))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(selection != .none ? style.color.opacity(0.45) : .clear))
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var checkbox: some View {
        // 这里都是 borderless 按钮:层级式 .secondary 会从 tint 派生出
        // 半透明品牌色,浅色底下发虚,统一用中性的 Color.secondary
        if rule.safety == .reportOnly {
            Image(systemName: "info.circle")
                .foregroundStyle(Color.secondary.opacity(0.7))
        } else if result.totalSize == 0 {
            Image(systemName: "circle.dashed")
                .foregroundStyle(Color.secondary.opacity(0.5))
        } else {
            Image(systemName: checkSymbol)
                .font(.system(size: 16))
                .foregroundStyle(
                    selection != .none
                        ? AnyShapeStyle(Theme.accentGradient)
                        : AnyShapeStyle(Color.secondary.opacity(0.55)))
        }
    }

    private var checkSymbol: String {
        switch selection {
        case .all: "checkmark.circle.fill"
        case .partial: "minus.circle.fill"
        case .none: "circle"
        }
    }
}

// MARK: - 磁盘状态(底部条左段 + 悬停分解弹层)

/// 扫描量按磁盘已用截断后的四段:其他已用 → 需专用操作 → 可清理 → 剩余。
/// 扫到的量不该超过已用空间,真超了(口径差异)就按已用截断,免得画出负数段。
private struct DiskBreakdown {
    let disk: DiskSpace
    let cleanable: Int64
    let reportOnly: Int64
    let otherUsed: Int64

    init(disk: DiskSpace, cleanable: Int64, reportOnly: Int64) {
        self.disk = disk
        self.cleanable = min(cleanable, disk.used)
        self.reportOnly = min(reportOnly, disk.used - self.cleanable)
        self.otherUsed = disk.used - self.cleanable - self.reportOnly
    }

    var afterClean: Int64 { disk.available + cleanable }
}

/// 四段占比条:底部条里 6pt,分解弹层里 8pt。
private struct DiskSegmentedBar: View {
    let breakdown: DiskBreakdown
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 1) {
                segment(breakdown.otherUsed, geo.size.width, AnyShapeStyle(Theme.barUsed))
                segment(breakdown.reportOnly, geo.size.width, AnyShapeStyle(Color.orange.opacity(0.55)))
                segment(breakdown.cleanable, geo.size.width, AnyShapeStyle(Theme.accentGradient))
                segment(breakdown.disk.available, geo.size.width, AnyShapeStyle(Theme.barFree))
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
    }

    private func segment(_ bytes: Int64, _ width: CGFloat, _ style: AnyShapeStyle) -> some View {
        Rectangle()
            .fill(style)
            .frame(width: max(0, width * CGFloat(bytes) / CGFloat(max(breakdown.disk.total, 1))))
    }
}

/// 底部条左段:卷名 + 迷你四段条 + 剩余量,悬停弹出完整分解。
private struct DiskStatusSegment: View {
    let disk: DiskSpace
    let cleanable: Int64
    let reportOnly: Int64

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "internaldrive")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(disk.volumeName)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            DiskSegmentedBar(
                breakdown: DiskBreakdown(disk: disk, cleanable: cleanable, reportOnly: reportOnly),
                height: 6)
                .frame(width: 150)
            Text(L("剩余 \(Formatting.bytes(disk.available))"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .popover(isPresented: $hovering, arrowEdge: .top) {
            DiskBar(disk: disk, cleanable: cleanable, reportOnly: reportOnly)
                .frame(width: 340)
        }
    }
}

/// 完整分解(悬停弹层):把「可清理 97 GB」放回「盘只剩 44 GB」的背景里。
///
/// 条形从左到右:其他已用 → 需专用操作 → 可清理 → 剩余。后两段单独着色,
/// 因为点一下「清理」只能拿走「可清理」那一段——总量的六成得逐个进详情页
/// 用专用命令处理(docker prune / simctl delete / worktree remove ...),
/// 合在一起报就是夸大。
private struct DiskBar: View {
    let disk: DiskSpace
    let cleanable: Int64
    let reportOnly: Int64

    var body: some View {
        let b = DiskBreakdown(disk: disk, cleanable: cleanable, reportOnly: reportOnly)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "internaldrive")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(disk.volumeName)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(L("剩余 \(Formatting.bytes(disk.available)) / \(Formatting.bytes(disk.total))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help(L("「剩余」与访达一致,含系统的可清除空间"))
            }

            DiskSegmentedBar(breakdown: b)

            HStack(spacing: 12) {
                legend(Theme.accentGradient, L("可清理"), b.cleanable)
                legend(Color.orange.opacity(0.55), L("需专用操作"), b.reportOnly)
                Spacer()
            }

            if b.cleanable > 0 {
                Text(L("清掉可清理的 \(Formatting.bytes(b.cleanable)) 后,剩余空间到 \(Formatting.bytes(b.afterClean))"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
    }

    private func legend(_ style: some ShapeStyle, _ label: String, _ bytes: Int64) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(style).frame(width: 10, height: 5)
            Text("\(label) \(Formatting.bytes(bytes))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

// MARK: - 分组标题(可展开收起)

/// 所有分组统一一种交互:点标题展开/收起,点规则进详情。
/// 差别只有两点——决策各不相同的分组默认展开、且不给整组勾选框
/// (一键全选 Xcode 那六项是危险的);整组一个决策的默认收起、可以一次勾完。
private struct GroupHeader: View {
    let group: VisibleGroup
    let model: AppModel

    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var category: CleanRule.Category { group.category }
    private var expanded: Bool { model.isExpanded(category) }

    var body: some View {
        Button {
            model.toggleExpansion(category)
        } label: {
            HStack(spacing: 10) {
                // 圆点 = 该分类在旭日图总览环上的真实扇区色(DaisyDisk 式图例):
                // 列表顺序就是环上角度顺序,色相沿列表自然递进
                Circle()
                    .fill(SunburstPalette.categoryColor(
                        category, groups: model.visibleGroups,
                        light: colorScheme == .light))
                    .frame(width: 8, height: 8)

                Text(category.displayName)
                    // 14pt 没有对应的系统文字样式(title3=15 / body=13),只能写死
                    .font(.system(size: 14))

                Text(L("\(group.results.count) 项"))
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()

                // 收起时用「谁占了大头」代替明细,而不是只留一个总数。
                // 默认全收起,这行就是首屏的主要信息。
                if !expanded {
                    Text(group.summary)
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                // 扫描时分组总量一批批往上涨,用和星图中心一样的翻牌效果
                AnimatedBytes(bytes: group.total, size: 14, weight: .regular, design: .default)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Theme.card : .clear))
        .onHover { hovering = $0 }
    }
}

// MARK: - 规则详情面板

private struct RuleDetailPanel: View {
    let result: RuleScanResult
    let model: AppModel

    @State private var confirmVolumePrune = false
    @State private var pendingDelete: DockerItem?
    @State private var pendingModelDelete: ScanEntry?
    @State private var pendingSessionDelete: ScanEntry?
    @State private var selectedSessionIDs: Set<String> = []
    @State private var confirmBatchSessionDelete = false
    @State private var entriesExpanded = false
    @State private var pendingWorktreeDelete: WorktreeInfo?
    @State private var imagesExpanded = true
    @State private var containersExpanded = false
    @State private var volumesExpanded = true
    // 星图扇区色要按亮/暗分别解析(Canvas 不走 NSColor 动态色),列表图例同理
    @Environment(\.colorScheme) private var colorScheme

    private var rule: CleanRule { result.rule }
    private var style: RuleStyle { RuleStyle.style(for: rule) }
    private var selection: RuleSelection { model.selection(for: result) }

    private var hasDockerBreakdown: Bool {
        result.entries.contains { $0.url.path.contains("/docker/") }
    }

    private var selectedCount: Int {
        result.entries.filter { model.isSelected($0) }.count
    }

    private var selectedBytes: Int64 {
        result.entries.filter { model.isSelected($0) }.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 16) {
                backRow
                header

                // 屏上已有分解时 refine 是原位对账,不再顶出加载横幅挤跳布局
                if rule.id == "tool.orbstack" && model.isRefiningOrbStack && !hasDockerBreakdown {
                    orbStackLoadingBanner
                } else if rule.id == "tool.orbstack" && !hasDockerBreakdown {
                    orbStackOffBanner
                } else if rule.safety == .reportOnly && !hasDockerBreakdown
                            && rule.id != "tool.ollama"
                            && rule.id != "tool.codex-worktrees"
                            && rule.id != "code.claude-sessions"
                            && MaintenanceCommands.command(for: rule.id) == nil {
                    reportOnlyBox
                }

                if let command = MaintenanceCommands.command(for: rule.id) {
                    maintenanceCard(command)
                }

                if rule.id == "tool.codex-worktrees" {
                    worktreeSection
                } else if hasDockerBreakdown {
                    dockerActionsCard

                    if let inventory = model.dockerInventory {
                        inventorySection(L("镜像"), items: inventory.images, expanded: $imagesExpanded)
                        inventorySection(L("容器"), items: inventory.containers, expanded: $containersExpanded)
                        inventorySection(L("数据卷"), items: inventory.volumes, expanded: $volumesExpanded)
                    } else if model.isLoadingInventory {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L("正在读取镜像/容器/数据卷清单…"))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 8)
                    }
                } else if result.entries.isEmpty {
                    ContentUnavailableView(
                        L("此项没有缓存"),
                        systemImage: "sparkles",
                        description: Text(L("目录不存在或已被清理"))
                    )
                    .padding(.top, 40)
                } else {
                    if rule.safety != .reportOnly {
                        selectionBar
                    }
                    entriesCard(proxy: proxy)
                }

                if isSessionRule && !result.entries.isEmpty {
                    topSessionsCard
                }
            }
            .padding(.vertical, 6)
            .padding(.bottom, 16)
            }
        }
        .task(id: rule.id) {
            entriesExpanded = false
            selectedSessionIDs = []
            // docker system df 要好几秒,扫描时不跑;进这一页才拉分解和清单
            if rule.id == "tool.orbstack" {
                model.refineOrbStackIfNeeded()
                model.loadDockerInventory()
            } else if hasDockerBreakdown {
                model.loadDockerInventory()
            }
            if rule.id == "tool.codex-worktrees" {
                model.loadWorktrees()
            }
            if isSessionRule {
                model.loadTopSessions(for: rule.id)
            }
        }
        .confirmationDialog(
            L("删除 \(pendingDelete?.name ?? "")?"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button(L("删除"), role: .destructive) {
                if let item = pendingDelete {
                    model.deleteDockerItem(item)
                }
                pendingDelete = nil
            }
            Button(L("取消"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.kind == .volume
                ? L("数据卷内的数据将永久丢失,无法恢复。")
                : L("正在被使用的资源 docker 会拒绝删除并提示失败。"))
        }
    }

    private var backRow: some View {
        Button {
            withAnimation(.snappy) { model.route = .category(rule.category) }
        } label: {
            Label(rule.category.displayName, systemImage: "chevron.left")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.escape, modifiers: [])
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            RuleIconTile(rule: rule, size: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(rule.name)
                        .font(.title3.weight(.semibold))
                    SafetyBadge(safety: rule.safety)
                }
                Text(rule.note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !rule.paths.isEmpty {
                    Text(rule.paths.joined(separator: "   "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .help(rule.paths.joined(separator: "\n"))
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(Formatting.bytes(result.totalSize))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        result.totalSize > 0
                            ? AnyShapeStyle(Theme.accentGradient)
                            : AnyShapeStyle(.tertiary))
                Text(L("\(result.entries.count) 项"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var selectionBar: some View {
        HStack {
            Button(selection == .all ? L("取消全选") : L("全选")) {
                model.toggleRule(result)
            }
            .disabled(result.totalSize == 0)

            Spacer()

            Text(L("已选 \(selectedCount)/\(result.entries.count) 项 · \(Formatting.bytes(selectedBytes))"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    /// Docker 深度清理:直接在 App 内执行 prune。
    private var dockerActionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("深度清理"))
                .font(.headline)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(DockerPruneTarget.allCases) { target in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(target.title)
                                    .fontWeight(.medium)
                                if target.isDestructive {
                                    SafetyBadge(safety: .caution)
                                }
                            }
                            Text(target.detail)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }

                        Spacer()

                        if let hint = reclaimHint(for: target) {
                            Text(hint)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        if model.pruningTarget == target {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(L("清理")) {
                                if target.isDestructive {
                                    confirmVolumePrune = true
                                } else {
                                    model.prune(target)
                                }
                            }
                            .disabled(model.pruningTarget != nil || model.isBusy)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if target != DockerPruneTarget.allCases.last {
                        Divider().padding(.leading, 14)
                    }
                }
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.cardStroke))
        }
        .confirmationDialog(
            L("删除所有未被容器挂载的数据卷?"),
            isPresented: $confirmVolumePrune
        ) {
            Button(L("删除未使用数据卷"), role: .destructive) { model.prune(.volumes) }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("数据卷里可能保存着数据库等重要数据,删除后无法恢复。"))
        }
    }

    /// 这一清理项在 df 分解里报的「可回收 X」。以前是按名字前缀 + 切串取的,
    /// 名字一翻译就对不上;现在直接读结构化 label。
    private func reclaimHint(for target: DockerPruneTarget) -> String? {
        for entry in result.entries {
            guard case .dockerUsage(let kind, _, let reclaimable) = entry.label,
                  kind == target.usageKind, let reclaimable else { continue }
            return L("可回收 \(reclaimable)")
        }
        return nil
    }

    private func inventorySection(
        _ title: String, items: [DockerItem], expanded: Binding<Bool>
    ) -> some View {
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        return VStack(spacing: 0) {
            // 整行都是展开/收起热区,不只小三角
            Button {
                withAnimation(.snappy) { expanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(expanded.wrappedValue ? .degrees(90) : .zero)
                    Text(title).font(.headline)
                    Spacer()
                    Text(L("\(items.count) 个 · \(Formatting.bytes(total))"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded.wrappedValue {
                sectionRows(items)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.cardStroke))
    }

    private func sectionRows(_ items: [DockerItem]) -> some View {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1)
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        Text(Formatting.bytes(item.size))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button {
                            pendingDelete = item
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.pruningTarget != nil)
                        .help(L("删除 \(item.name)"))
                    }
                    .padding(.vertical, 6)
                    if item.id != items.last?.id {
                        Divider()
                    }
                }
            }
            .padding(.top, 4)
    }

    private var isSessionRule: Bool {
        rule.id == "code.claude-sessions" || rule.id == "code.codex-sessions"
    }

    /// 「最大的会话」里已勾选的条目(顺带过滤掉刷新后不复存在的 id)。
    private var selectedTopSessions: [ScanEntry] {
        (model.topSessions ?? []).filter { selectedSessionIDs.contains($0.id) }
    }

    private var selectedTopSessionBytes: Int64 {
        selectedTopSessions.reduce(0) { $0 + $1.size }
    }

    /// 最大的会话 Top 10:会话规则的二级视角(单份 jsonl 粒度),
    /// 可逐份删,也可勾选批量删。选择条独立一行悬在卡片上方,
    /// 与上方条目卡的选择条同款(默认全不选)。
    private var topSessionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sessions = model.topSessions, !sessions.isEmpty {
                let allSelected = sessions.allSatisfy { selectedSessionIDs.contains($0.id) }
                HStack {
                    Button(allSelected ? L("取消全选") : L("全选")) {
                        selectedSessionIDs = allSelected ? [] : Set(sessions.map(\.id))
                    }
                    if !selectedTopSessions.isEmpty {
                        Button(L("删除所选"), role: .destructive) {
                            confirmBatchSessionDelete = true
                        }
                    }
                    Spacer()
                    Text(L("已选 \(selectedTopSessions.count)/\(sessions.count) 项 · \(Formatting.bytes(selectedTopSessionBytes))"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .confirmationDialog(
                    L("删除所选 \(selectedTopSessions.count) 个会话,共 \(Formatting.bytes(selectedTopSessionBytes))?"),
                    isPresented: $confirmBatchSessionDelete
                ) {
                    Button(L("删除"), role: .destructive) {
                        model.deleteSessionFiles(selectedTopSessions, ruleID: rule.id)
                        selectedSessionIDs = []
                    }
                    Button(L("取消"), role: .cancel) {}
                } message: {
                    Text(L("将所选会话文件移到废纸篓;之后无法在对应工具里 resume 这些对话。"))
                }
            }

            VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(L("最大的会话")).font(.headline)
                Spacer()
                if model.isLoadingTopSessions {
                    ProgressView().controlSize(.small)
                }
            }

            if let sessions = model.topSessions, !sessions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(sessions) { entry in
                        TopSessionRow(
                            entry: entry,
                            selected: selectedSessionIDs.contains(entry.id),
                            onToggle: {
                                if selectedSessionIDs.contains(entry.id) {
                                    selectedSessionIDs.remove(entry.id)
                                } else {
                                    selectedSessionIDs.insert(entry.id)
                                }
                            },
                            onDelete: { pendingSessionDelete = entry })
                        if entry.id != sessions.last?.id {
                            Divider().padding(.leading, 30)
                        }
                    }
                }
                .padding(.top, 8)
            }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.cardStroke))
            .confirmationDialog(
                L("删除 \(pendingSessionDelete?.displayName ?? "")?"),
                isPresented: Binding(
                    get: { pendingSessionDelete != nil },
                    set: { if !$0 { pendingSessionDelete = nil } }
                )
            ) {
                Button(L("删除"), role: .destructive) {
                    if let entry = pendingSessionDelete {
                        model.deleteSessionFile(entry, ruleID: rule.id)
                    }
                    pendingSessionDelete = nil
                }
                Button(L("取消"), role: .cancel) { pendingSessionDelete = nil }
            } message: {
                Text(L("将该会话文件移到废纸篓;之后无法在对应工具里 resume 这份对话。"))
            }
        }
    }

    /// 「最大的会话」单行:点行勾选,悬停浮现 Finder 放大镜,垃圾桶删单份。
    private struct TopSessionRow: View {
        let entry: ScanEntry
        let selected: Bool
        let onToggle: () -> Void
        let onDelete: () -> Void

        @State private var hovering = false

        var body: some View {
            Button(action: onToggle) {
                HStack(spacing: 12) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(
                            selected
                                ? AnyShapeStyle(Theme.accentGradient)
                                : AnyShapeStyle(Color.secondary.opacity(0.5)))
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.displayName).lineLimit(1)
                        Text(entry.url.lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .help(entry.url.path)

                    Spacer(minLength: 12)

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(L("在 Finder 中显示"))
                    .opacity(hovering ? 1 : 0)

                    Text(Formatting.bytes(entry.size))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(L("删除 \(entry.displayName)"))
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }

    /// Codex worktree 清单:未提交/未推送状态来自 worktree 本地 git,删除走 git worktree remove。
    @ViewBuilder
    private var worktreeSection: some View {
        if model.isLoadingWorktrees && model.worktrees == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("正在检查各 worktree 的 git 状态…"))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        } else if let list = model.worktrees {
            if list.isEmpty {
                ContentUnavailableView(
                    L("没有派生 worktree"), systemImage: "sparkles",
                    description: Text(L("会话库里的主仓都没有登记 worktree")))
                    .padding(.top, 40)
            } else {
                // 树形:主仓为 base,其派生 worktree 缩进列出。
                // 行首圆点/行底占比条取左侧星图对应扇区的真实颜色(DaisyDisk 式逐行图例)
                let groups = worktreeGroups(list)
                let colors = SunburstPalette.entryColors(
                    for: result, light: colorScheme == .light)
                let maxSize = list.compactMap(\.size).max() ?? 0
                VStack(alignment: .leading, spacing: 12) {
                    worktreeSummary(list)
                    ForEach(groups, id: \.repoPath) { group in
                        worktreeRepoCard(
                            repoPath: group.repoPath, items: group.items,
                            colors: colors, maxSize: maxSize)
                    }
                }
                .confirmationDialog(
                    L("删除 worktree \(pendingWorktreeDelete?.repoName ?? "")?"),
                    isPresented: Binding(
                        get: { pendingWorktreeDelete != nil },
                        set: { if !$0 { pendingWorktreeDelete = nil } }
                    )
                ) {
                    Button(pendingWorktreeDelete?.isRisky == true
                            ? L("强制删除(丢弃未保存工作)") : L("删除"),
                           role: .destructive) {
                        if let info = pendingWorktreeDelete {
                            model.removeWorktree(info)
                        }
                        pendingWorktreeDelete = nil
                    }
                    Button(L("取消"), role: .cancel) { pendingWorktreeDelete = nil }
                } message: {
                    if let info = pendingWorktreeDelete {
                        Text(worktreeDeleteWarning(info))
                    }
                }
            }
        }
    }

    /// 按主仓分组,大的在前。尺寸还没算完的按 0 计,不影响它先上屏。
    private func worktreeGroups(_ list: [WorktreeInfo]) -> [(repoPath: String, items: [WorktreeInfo])] {
        Dictionary(grouping: list, by: { $0.parentRepo.path })
            .map { (repoPath: $0.key, items: $0.value) }
            .sorted { worktreeTotal($0.items) > worktreeTotal($1.items) }
    }

    private func worktreeTotal(_ items: [WorktreeInfo]) -> Int64 {
        items.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
    }

    /// 统计条:安全 / 有风险各多少个多大——「现在就能拿回多少」不用逐行数。
    private func worktreeSummary(_ list: [WorktreeInfo]) -> some View {
        let safe = list.filter { !$0.isRisky }
        let risky = list.filter(\.isRisky)
        return HStack(spacing: 8) {
            if !safe.isEmpty {
                summaryChip(
                    L("可安全删除 \(safe.count) 个 · \(Formatting.bytes(worktreeTotal(safe)))"),
                    .green)
            }
            if !risky.isEmpty {
                summaryChip(
                    L("有丢失风险 \(risky.count) 个 · \(Formatting.bytes(worktreeTotal(risky)))"),
                    .orange)
            }
        }
    }

    private func summaryChip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    /// 主仓卡片:base 目录做头,派生 worktree 树形缩进列出。
    private func worktreeRepoCard(
        repoPath: String, items: [WorktreeInfo],
        colors: [String: Color], maxSize: Int64
    ) -> some View {
        let total = worktreeTotal(items)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(URL(fileURLWithPath: repoPath).lastPathComponent)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(abbreviatePath(repoPath))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(repoPath)
                Spacer(minLength: 10)
                Text(L("\(items.count) 个 · \(Formatting.bytes(total))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu {
                Button(L("在 Finder 中显示主仓")) {
                    NSWorkspace.shared.activateFileViewerSelecting(
                        [URL(fileURLWithPath: repoPath)])
                }
            }

            ForEach(items.sorted { ($0.size ?? -1) > ($1.size ?? -1) }) { info in
                Divider().padding(.leading, 34)
                WorktreeRow(
                    info: info,
                    color: colors[info.id] ?? Color.gray.opacity(0.55),
                    barColor: style.color,
                    fraction: maxSize > 0 ? CGFloat(info.size ?? 0) / CGFloat(maxSize) : 0,
                    removing: model.removingWorktreeID == info.id,
                    deleteDisabled: model.removingWorktreeID != nil,
                    onDelete: { pendingWorktreeDelete = info })
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.cardStroke))
    }

    /// 单个 worktree 行:上行「名字 + 分支 + 删了会丢什么」,下行「路径 · 改动时间」。
    /// 行首圆点取左侧星图该条目的扇区色(列表即图例);行底占比条统一用
    /// 规则主题色——逐行异色再叠不同宽度会花成一片,试过,不行。
    /// 名字/分支/徽章严格单行——徽章文字一换行整卡就挤成三层楼,
    /// 空间不够时分支名从中间省略,徽章 fixedSize 永不折行。
    private struct WorktreeRow: View {
        let info: WorktreeInfo
        let color: Color
        let barColor: Color
        let fraction: CGFloat
        let removing: Bool
        let deleteDisabled: Bool
        let onDelete: () -> Void

        @State private var hovering = false

        var body: some View {
            HStack(spacing: 12) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(info.repoName)
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .layoutPriority(2)
                        branchChip
                            .layoutPriority(1)
                        if info.dirtyFiles > 0 {
                            badge(L("\(info.dirtyFiles) 个改动没提交"), .orange)
                                .help(L("这些文件改了还没 commit,删掉 worktree 就没了"))
                        }
                        if info.orphanCommits > 0 {
                            badge(L("\(info.orphanCommits) 个提交只在这里"), .orange)
                                .help(L("这些提交不在任何分支和远端上,删掉之后没有任何东西指向它们,找不回来"))
                        }
                        if !info.isRisky {
                            badge(L("可安全删除"), .green)
                                .help(L("没有没提交的改动,提交也都在分支上——分支不会被删,所以什么都不会丢"))
                        }
                    }
                    HStack(spacing: 5) {
                        Text(abbreviatePath(info.path.path))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(info.path.path)
                        if let modified = info.lastModified {
                            Text(verbatim: "·")
                            Text(Formatting.age(since: modified))
                                .fixedSize()
                                .help(L("最后一次有文件改动的时间"))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 12)

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([info.path])
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(L("在 Finder 中显示"))
                .opacity(hovering ? 1 : 0)

                // 尺寸还在算:留个占位,别显示 0 B 骗人
                Text(info.size.map(Formatting.bytes) ?? L("计算中…"))
                    .monospacedDigit()
                    .foregroundStyle(info.size == nil ? .tertiary : .secondary)
                    .fixedSize()

                if removing {
                    ProgressView().controlSize(.small)
                } else {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(deleteDisabled)
                    .help("git worktree remove")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())   // 整行可命中,右键任意位置都能出菜单
            .background(alignment: .leading) {
                // 与详情条目行同款的占比条,一眼看出谁是大头
                GeometryReader { geo in
                    Rectangle()
                        .fill(barColor.opacity(0.10))
                        .frame(width: geo.size.width * fraction)
                }
                .allowsHitTesting(false)
            }
            .background(hovering ? Theme.rowHover : .clear)
            .onHover { hovering = $0 }
            .contextMenu {
                Button(L("在 Finder 中显示")) {
                    NSWorkspace.shared.activateFileViewerSelecting([info.path])
                }
            }
        }

        /// 分支胶囊:回答「拴着它的分支还在不在」,游离检出(无分支)橙字提醒。
        private var branchChip: some View {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 8, weight: .semibold))
                Text(info.branch ?? L("无分支"))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Theme.badgeFill, in: Capsule())
            .foregroundStyle(info.branch == nil ? Color.orange : Color.secondary)
            .help(info.branch == nil
                  ? L("游离检出:HEAD 直接指着某个提交,没有分支拴着它")
                  : L("分支 \(info.branch!) 不会被删除,它上面的提交都还在"))
        }

        /// 徽章只回答一件事:删了会丢什么。
        private func badge(_ text: String, _ color: Color) -> some View {
            Text(text)
                .font(.caption2)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(color.opacity(0.18), in: Capsule())
                .foregroundStyle(color)
        }
    }

    /// 删除确认里的话:直接说会丢什么,不提 git 术语。
    private func worktreeDeleteWarning(_ info: WorktreeInfo) -> String {
        guard info.isRisky else {
            return L("没有没提交的改动,提交也都在分支上。删掉这个工作副本不会丢任何东西——分支本身不会被删。")
        }
        var losses: [String] = []
        if info.dirtyFiles > 0 {
            losses.append(L("\(info.dirtyFiles) 个改了还没提交的文件"))
        }
        if info.orphanCommits > 0 {
            losses.append(L("\(info.orphanCommits) 个只存在于这里的提交(不在任何分支上)"))
        }
        var text = L("删掉之后这些东西找不回来:\(losses.joined(separator: L("、")))。")
        if !info.hasRemote {
            text += L("\n这个仓库没有配远端,也就没有别处的备份。")
        }
        return text
    }

    /// 推荐维护命令卡片:显示命令原文,App 内一键执行。
    private func maintenanceCard(_ command: MaintenanceCommand) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "terminal.fill")
                .foregroundStyle(Theme.accentA)
            VStack(alignment: .leading, spacing: 2) {
                Text(command.command)
                    .font(.system(.callout, design: .monospaced).weight(.medium))
                Text(command.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.runningCommandRuleID == command.id {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("执行中…")).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Button(L("运行")) { model.runMaintenance(command) }
                    .disabled(model.isBusy || model.runningCommandRuleID != nil)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.cardStroke))
    }

    /// OrbStack 未运行时的提示:虚拟磁盘无法从外部解析,给出明确的启动入口。
    /// 分解要问 docker system df,进页面才开始拉——先说清楚在等什么,
    /// 免得跟「OrbStack 未在运行」看起来一样。
    private var orbStackLoadingBanner: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("正在读取 Docker 占用分解…"))
                    .fontWeight(.medium)
                Text(L("docker system df 需要几秒,镜像/容器/数据卷越多越慢"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var orbStackOffBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "moon.zzz.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("OrbStack 未在运行"))
                    .fontWeight(.medium)
                Text(L("虚拟磁盘是 Linux 文件系统镜像,macOS 无法直接解析内部构成;启动后会自动细分并可执行清理"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isStartingOrbStack {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("启动中…")).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Button(L("启动 OrbStack")) { model.startOrbStack() }
            }
        }
        .padding(12)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var reportOnlyBox: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("此项只统计大小,不直接删除"))
                    .fontWeight(.medium)
                Text(rule.note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let command = embeddedCommand {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                } label: {
                    Label(L("复制命令"), systemImage: "doc.on.doc")
                }
            }
        }
        .padding(12)
        .background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var embeddedCommand: String? {
        let parts = rule.note.split(separator: "`")
        return parts.count >= 2 ? String(parts[1]) : nil
    }

    /// 仅系统临时文件(几百个匿名小缓存目录)只展示大头(≥100 MB);
    /// 其他规则(如下载安装包)条目各有意义,全部列出。
    private var visibleEntries: [ScanEntry] {
        guard rule.id == "sys.tmp-folders", result.entries.count > 60 else { return result.entries }
        return result.entries.filter { $0.size >= 100 * 1024 * 1024 }
    }

    /// 条目已按大小降序,长清单默认只给前 10 条(超过 15 才折叠,
    /// 免得出现「展开其余 2 项」这种小家子气),尾行点击展开/收起。
    private static let collapseThreshold = 15
    private static let collapsedVisible = 10
    private static let entriesCardTopID = "entries-card-top"

    private func entriesCard(proxy: ScrollViewProxy) -> some View {
        let visible = visibleEntries
        let collapsed = !entriesExpanded && visible.count > Self.collapseThreshold
        let displayed = collapsed ? Array(visible.prefix(Self.collapsedVisible)) : visible
        let filteredCount = result.entries.count - visible.count
        let filteredBytes = result.totalSize - visible.reduce(Int64(0)) { $0 + $1.size }

        // 不用 LazyVStack:惰性布局在「深处收起、行数骤减」时会跟滚动偏移打架,
        // 整卡渲染成空白。这卡默认只有 10 行、展开也就几十上百行,不值得惰性。
        return VStack(spacing: 0) {
            ForEach(displayed) { entry in
                DetailEntryRow(
                    entry: entry,
                    result: result,
                    model: model,
                    maxSize: result.entries.first?.size ?? 0,
                    onDelete: entryDeleteSupported ? { pendingModelDelete = entry } : nil
                )
                if entry.id != displayed.last?.id {
                    Divider().padding(.leading, 44)
                }
            }
            if collapsed {
                let restBytes = visible.dropFirst(Self.collapsedVisible)
                    .reduce(Int64(0)) { $0 + $1.size }
                Divider().padding(.leading, 44)
                Button {
                    withAnimation(.snappy) { entriesExpanded = true }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                        Text(L("展开其余 \(visible.count - displayed.count) 项 · \(Formatting.bytes(restBytes))"))
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if entriesExpanded && visible.count > Self.collapseThreshold {
                Divider().padding(.leading, 44)
                Button {
                    // 先瞬移回卡顶、再动画收合。两件事放同一笔动画会互相追:
                    // 收合让内容每帧变矮,scrollTo 的目标位置也就每帧在跑。
                    // 拆开后收合都发生在视口下方,观感只是卡片底部顺滑升起。
                    proxy.scrollTo(Self.entriesCardTopID, anchor: .top)
                    withAnimation(.snappy) { entriesExpanded = false }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                        Text(L("收起")).font(.caption)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if filteredCount > 0 {
                Divider().padding(.leading, 44)
                Text(L("其余 \(filteredCount) 项共 \(Formatting.bytes(filteredBytes))(单个 < 100 MB),可用上方「全选」整组勾选"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.cardStroke))
        .id(Self.entriesCardTopID)
        .confirmationDialog(
            L("删除 \(pendingModelDelete?.displayName ?? "")?"),
            isPresented: Binding(
                get: { pendingModelDelete != nil },
                set: { if !$0 { pendingModelDelete = nil } }
            )
        ) {
            Button(L("删除"), role: .destructive) {
                if let entry = pendingModelDelete {
                    if rule.id == "tool.ollama" {
                        model.deleteOllamaModel(entry)
                    } else if rule.id == "xcode.simulator-devices" {
                        model.deleteSimulator(entry)
                    } else if rule.id == "code.claude-sessions" {
                        model.deleteClaudeSessions(entry)
                    }
                }
                pendingModelDelete = nil
            }
            Button(L("取消"), role: .cancel) { pendingModelDelete = nil }
        } message: {
            Text(entryDeleteMessage)
        }
    }

    private var entryDeleteMessage: String {
        switch rule.id {
        case "tool.ollama":
            L("将执行 ollama rm,需要时须重新下载模型。")
        case "code.claude-sessions":
            L("将该项目的会话 jsonl 移到废纸篓;memory/ 记忆保留。删除后无法在 Claude Code 里 resume 这些对话。")
        default:
            L("将执行 xcrun simctl delete,删除该模拟器及其全部数据(App、设置、照片等)。")
        }
    }

    /// 支持逐条删除的规则(有官方单条删除命令,或需要绕开整目录删除的)。
    private var entryDeleteSupported: Bool {
        rule.id == "tool.ollama" || rule.id == "xcode.simulator-devices"
            || rule.id == "code.claude-sessions"
    }
}

private func abbreviatePath(_ path: String) -> String {
    path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
}

// MARK: - 详情页条目行

private struct DetailEntryRow: View {
    let entry: ScanEntry
    let result: RuleScanResult
    let model: AppModel
    let maxSize: Int64
    /// 提供则在行尾显示垃圾桶(如 Ollama 逐模型删除)。
    var onDelete: (() -> Void)?

    @State private var hovering = false

    private var selectable: Bool { result.rule.safety != .reportOnly }
    private var selected: Bool { model.isSelected(entry) }
    private var style: RuleStyle { RuleStyle.style(for: result.rule) }

    var body: some View {
        Button {
            guard selectable else { return }
            model.toggleEntry(result, entry.id)
        } label: {
            HStack(spacing: 12) {
                if selectable {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(
                            selected
                                ? AnyShapeStyle(Theme.accentGradient)
                                : AnyShapeStyle(Color.secondary.opacity(0.5)))
                        .frame(width: 18)
                } else {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 4))
                        .foregroundStyle(.tertiary)
                        .frame(width: 18)
                }

                Text(entry.displayName)
                    .lineLimit(1)
                    .help(entry.url.path)

                Spacer(minLength: 12)

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(L("在 Finder 中显示"))
                .opacity(hovering ? 1 : 0)

                Text(Formatting.bytes(entry.size))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                if let onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(L("删除 \(entry.displayName)"))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .leading) {
            GeometryReader { geo in
                Rectangle()
                    .fill(style.color.opacity(0.10))
                    .frame(width: geo.size.width * fraction)
            }
            .allowsHitTesting(false)
        }
        .background(hovering ? Theme.rowHover : .clear)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("在 Finder 中显示")) {
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            }
        }
    }

    private var fraction: CGFloat {
        guard maxSize > 0 else { return 0 }
        return CGFloat(entry.size) / CGFloat(maxSize)
    }
}

// MARK: - 安全等级徽章

struct SafetyBadge: View {
    let safety: SafetyLevel

    private var color: Color {
        switch safety {
        case .safe: .green
        case .caution: .orange
        case .reportOnly: .gray
        }
    }

    var body: some View {
        Text(safety.displayName)
            .font(.caption2)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
