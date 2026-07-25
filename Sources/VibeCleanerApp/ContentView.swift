import SwiftUI
import AppKit
import CleanerCore

struct ContentView: View {
    @State private var model = AppModel()
    @State private var showCleanConfirm = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailRoot
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        }
        .navigationTitle("VibeCleaner")
        .navigationSubtitle("开发者缓存清理")
        .toolbar { toolbarContent }
        .tint(.teal)
        .task { model.scan() }
        .frame(minWidth: 900, minHeight: 560)
    }

    // MARK: - 侧边栏:分类 Section + 每个工具一行

    private var sidebar: some View {
        List(selection: $model.sidebarSelection) {
            Label("全部", systemImage: "square.grid.2x2")
                .badge(Text(Formatting.bytes(model.totalBytes)).monospacedDigit())
                .tag(SidebarItem.all)

            ForEach(CleanRule.Category.allCases, id: \.self) { category in
                let rules = model.sidebarResults(for: category)
                if !rules.isEmpty {
                    Section {
                        ForEach(rules) { result in
                            sidebarRow(result)
                        }
                    } header: {
                        HStack {
                            Text(category.displayName)
                            Spacer()
                            Text(Formatting.bytes(model.categoryBytes(category)))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
    }

    // 侧边栏图标遵循 macOS 惯例统一着色(accent tint),不用每个工具一种颜色。
    private func sidebarRow(_ result: RuleScanResult) -> some View {
        Label {
            Text(result.rule.name)
                .lineLimit(1)
        } icon: {
            Image(systemName: RuleStyle.style(for: result.rule).symbol)
        }
        .badge(Text(Formatting.bytes(result.totalSize)).monospacedDigit())
        .tag(SidebarItem.rule(result.rule.id))
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.scan()
            } label: {
                Label("重新扫描", systemImage: "arrow.clockwise")
            }
            .disabled(model.isBusy)
            .keyboardShortcut("r", modifiers: .command)
            .help("重新扫描 (⌘R)")
        }
        ToolbarItem {
            Menu {
                Toggle("显示空项", isOn: $model.showEmptyRules)
            } label: {
                Label("选项", systemImage: "ellipsis.circle")
            }
        }
    }

    // MARK: - 右侧内容

    @ViewBuilder
    private var detailRoot: some View {
        switch model.sidebarSelection ?? .all {
        case .all:
            OverviewView(model: model)
        case .rule(let id):
            if let result = model.result(withID: id) {
                RuleDetailView(result: result, model: model)
            } else if model.isBusy {
                ProgressView("扫描中…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("该项已不存在", systemImage: "questionmark.folder")
            }
        }
    }

    // MARK: - 底部操作栏(全局)

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if let summary = model.lastSummary {
                Label(summary, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            }

            Spacer()

            Text("已选 \(model.selectedEntryCount) 项")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button {
                showCleanConfirm = true
            } label: {
                Label(
                    model.selectedBytes > 0 ? "清理 \(Formatting.bytes(model.selectedBytes))" : "清理",
                    systemImage: "sparkles"
                )
                .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(model.isBusy || model.selectedBytes == 0)
            .confirmationDialog(
                "清理选中的 \(model.selectedEntryCount) 项,共 \(Formatting.bytes(model.selectedBytes))?",
                isPresented: $showCleanConfirm
            ) {
                Button("移到废纸篓") { model.clean(method: .trash) }
                Button("直接删除(立即释放空间)", role: .destructive) { model.clean(method: .delete) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("标记为「安全」的缓存删除后会由对应工具自动重建。")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

// MARK: - 总览页

private struct OverviewView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                hero

                if model.visibleGroups.isEmpty && !model.isBusy {
                    ContentUnavailableView(
                        "已经很干净了",
                        systemImage: "sparkles",
                        description: Text("没有发现可清理的缓存;可在右上角选项里打开「显示空项」")
                    )
                    .padding(.top, 60)
                } else {
                    ForEach(model.visibleGroups, id: \.category) { group in
                        section(for: group)
                    }
                }
            }
            .padding(20)
        }
        .animation(.snappy, value: model.showEmptyRules)
    }

    private var hero: some View {
        let hasSelection = model.selectedBytes > 0
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hasSelection ? "已选待清理" : "共发现可清理")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(Formatting.bytes(hasSelection ? model.selectedBytes : model.totalBytes))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(hasSelection ? model.selectedBytes : model.totalBytes)))
                    .animation(.snappy, value: model.selectedBytes)
                    .animation(.snappy, value: model.totalBytes)
                    .foregroundStyle(
                        hasSelection
                            ? AnyShapeStyle(LinearGradient(
                                colors: [.teal, .mint],
                                startPoint: .leading, endPoint: .trailing))
                            : AnyShapeStyle(.primary)
                    )
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                if model.isBusy {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("扫描中 \(model.scanProgressText)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else if hasSelection {
                    Text("共发现 \(Formatting.bytes(model.totalBytes))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("勾选要清理的项目")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func section(for group: VisibleGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.category.displayName)
                    .font(.headline)
                Spacer()
                Text(Formatting.bytes(group.total))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 6)

            VStack(spacing: 0) {
                ForEach(group.results) { result in
                    OverviewRuleRow(result: result, model: model, maxSize: group.maxSize)
                    if result.id != group.results.last?.id {
                        Divider().padding(.leading, 64)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        }
    }
}

// MARK: - 总览页的规则行(点击行 = 全选/全不选;点箭头 = 进详情)

private struct OverviewRuleRow: View {
    let result: RuleScanResult
    let model: AppModel
    let maxSize: Int64

    @State private var hovering = false

    private var rule: CleanRule { result.rule }
    private var style: RuleStyle { RuleStyle.style(for: rule) }
    private var selection: RuleSelection { model.selection(for: result) }
    private var selectable: Bool { rule.safety != .reportOnly && result.totalSize > 0 }

    var body: some View {
        Button {
            guard selectable else { return }
            model.toggleRule(result)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: checkboxSymbol)
                    .font(.system(size: 16))
                    .foregroundStyle(
                        selection != .none
                            ? AnyShapeStyle(.tint)
                            : AnyShapeStyle(.secondary.opacity(0.6)))
                    .frame(width: 20)

                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(style.color.gradient)
                    .frame(width: 32, height: 32)
                    .overlay {
                        Image(systemName: style.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(rule.name)
                            .fontWeight(.medium)
                        if rule.safety != .safe {
                            SafetyBadge(safety: rule.safety)
                        }
                    }
                    Text(rule.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(rule.note + "\n\n" + rule.paths.joined(separator: "\n"))
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(Formatting.bytes(result.totalSize))
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(result.totalSize > 0 ? .primary : .tertiary)
                    if result.entries.count > 1 {
                        Text("\(result.entries.count) 项")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

                Button {
                    model.sidebarSelection = .rule(rule.id)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("查看详情")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .leading) {
            GeometryReader { geo in
                Rectangle()
                    .fill(style.color.opacity(0.08))
                    .frame(width: geo.size.width * fraction)
            }
            .allowsHitTesting(false)
        }
        .background(hovering ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovering = $0 }
    }

    private var fraction: CGFloat {
        guard maxSize > 0 else { return 0 }
        return CGFloat(result.totalSize) / CGFloat(maxSize)
    }

    private var checkboxSymbol: String {
        if rule.safety == .reportOnly { return "info.circle" }
        if result.totalSize == 0 { return "circle.dashed" }
        switch selection {
        case .all: return "checkmark.circle.fill"
        case .partial: return "minus.circle.fill"
        case .none: return "circle"
        }
    }
}

// MARK: - 规则详情页

private struct RuleDetailView: View {
    let result: RuleScanResult
    let model: AppModel

    @State private var confirmVolumePrune = false
    @State private var pendingDelete: DockerItem?
    @State private var pendingModelDelete: ScanEntry?
    @State private var imagesExpanded = true
    @State private var containersExpanded = false
    @State private var volumesExpanded = true

    private var rule: CleanRule { result.rule }
    private var style: RuleStyle { RuleStyle.style(for: rule) }
    private var selection: RuleSelection { model.selection(for: result) }

    /// 条目来自 docker system df 分解(而非真实路径)时,提供 App 内一键清理。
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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                // 有逐项删除能力的规则(Docker、Ollama)不再显示"仅报告"提示框
                if rule.safety == .reportOnly && !hasDockerBreakdown && rule.id != "tool.ollama" {
                    reportOnlyBox
                }

                if hasDockerBreakdown {
                    dockerActionsCard

                    if let inventory = model.dockerInventory {
                        inventorySection("镜像", items: inventory.images, expanded: $imagesExpanded)
                        inventorySection("容器", items: inventory.containers, expanded: $containersExpanded)
                        inventorySection("数据卷", items: inventory.volumes, expanded: $volumesExpanded)
                    } else if model.isLoadingInventory {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读取镜像/容器/数据卷清单…")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 8)
                    }
                } else if result.entries.isEmpty {
                    ContentUnavailableView(
                        "此项没有缓存",
                        systemImage: "sparkles",
                        description: Text("目录不存在或已被清理")
                    )
                    .padding(.top, 40)
                } else {
                    if rule.safety != .reportOnly {
                        selectionBar
                    }
                    entriesCard
                }
            }
            .padding(20)
        }
        .task(id: rule.id) {
            if hasDockerBreakdown {
                model.loadDockerInventory()
            }
        }
        .confirmationDialog(
            "删除 \(pendingDelete?.name ?? "")?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("删除", role: .destructive) {
                if let item = pendingDelete {
                    model.deleteDockerItem(item)
                }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.kind == .volume
                ? "数据卷内的数据将永久丢失,无法恢复。"
                : "正在被使用的资源 docker 会拒绝删除并提示失败。")
        }
    }

    /// OrbStack 逐项清单分组:镜像 / 容器 / 数据卷,每行可单独删除。
    private func inventorySection(
        _ title: String, items: [DockerItem], expanded: Binding<Bool>
    ) -> some View {
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        return DisclosureGroup(isExpanded: expanded) {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1)
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.pruningTarget != nil)
                        .help("删除 \(item.name)")
                    }
                    .padding(.vertical, 6)
                    if item.id != items.last?.id {
                        Divider()
                    }
                }
            }
            .padding(.top, 4)
        } label: {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text("\(items.count) 个 · \(Formatting.bytes(total))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(style.color.gradient)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: style.symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(rule.name)
                        .font(.title2.weight(.semibold))
                    SafetyBadge(safety: rule.safety)
                }
                Text(rule.note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(rule.paths.map { $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
                        .joined(separator: "   "))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .help(rule.paths.joined(separator: "\n"))
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(Formatting.bytes(result.totalSize))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        result.totalSize > 0
                            ? AnyShapeStyle(LinearGradient(
                                colors: [.teal, .mint],
                                startPoint: .leading, endPoint: .trailing))
                            : AnyShapeStyle(.tertiary))
                Text("\(result.entries.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var selectionBar: some View {
        HStack {
            Button(selection == .all ? "取消全选" : "全选") {
                model.toggleRule(result)
            }
            .disabled(result.totalSize == 0)

            Spacer()

            Text("已选 \(selectedCount)/\(result.entries.count) 项 · \(Formatting.bytes(selectedBytes))")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    /// Docker 深度清理:直接在 App 内执行 prune,不用去命令行。
    private var dockerActionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("深度清理")
                .font(.headline)
                .padding(.horizontal, 6)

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
                                .foregroundStyle(.secondary)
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
                            Button("清理") {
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
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        }
        .confirmationDialog(
            "删除所有未被容器挂载的数据卷?",
            isPresented: $confirmVolumePrune
        ) {
            Button("删除未使用数据卷", role: .destructive) { model.prune(.volumes) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("数据卷里可能保存着数据库等重要数据,删除后无法恢复。")
        }
    }

    /// 从 df 分解条目名里提取"可回收 X"提示。
    private func reclaimHint(for target: DockerPruneTarget) -> String? {
        guard let entry = result.entries.first(where: {
            $0.displayName.hasPrefix(target.entryLabelPrefix)
        }), let range = entry.displayName.range(of: "可回收 ") else { return nil }
        return String(entry.displayName[range.lowerBound...])
    }

    private var reportOnlyBox: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text("此项只统计大小,不直接删除")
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
                    Label("复制命令", systemImage: "doc.on.doc")
                }
            }
        }
        .padding(12)
        .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// 从 note 里提取反引号包住的命令。
    private var embeddedCommand: String? {
        let parts = rule.note.split(separator: "`")
        return parts.count >= 2 ? String(parts[1]) : nil
    }

    private var entriesCard: some View {
        VStack(spacing: 0) {
            ForEach(result.entries) { entry in
                DetailEntryRow(
                    entry: entry,
                    result: result,
                    model: model,
                    maxSize: result.entries.first?.size ?? 0,
                    onDelete: rule.id == "tool.ollama" ? { pendingModelDelete = entry } : nil
                )
                if entry.id != result.entries.last?.id {
                    Divider().padding(.leading, 44)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        .confirmationDialog(
            "删除模型 \(pendingModelDelete.flatMap { OllamaModelRemover.modelName(for: $0.url) } ?? "")?",
            isPresented: Binding(
                get: { pendingModelDelete != nil },
                set: { if !$0 { pendingModelDelete = nil } }
            )
        ) {
            Button("删除", role: .destructive) {
                if let entry = pendingModelDelete {
                    model.deleteOllamaModel(entry)
                }
                pendingModelDelete = nil
            }
            Button("取消", role: .cancel) { pendingModelDelete = nil }
        } message: {
            Text("将执行 ollama rm,需要时须重新下载模型。")
        }
    }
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
                                ? AnyShapeStyle(.tint)
                                : AnyShapeStyle(.secondary.opacity(0.5)))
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

                // 悬停时出现的「在 Finder 中显示」;占位常驻,避免布局跳动
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示")
                .opacity(hovering ? 1 : 0)

                Text(Formatting.bytes(entry.size))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                if let onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除 \(entry.displayName)")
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
                    .fill(style.color.opacity(0.07))
                    .frame(width: geo.size.width * fraction)
            }
            .allowsHitTesting(false)
        }
        .background(hovering ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("在 Finder 中显示") {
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

private struct SafetyBadge: View {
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
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
