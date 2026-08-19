import SwiftUI
import Observation
import CleanerCore

enum Route: Hashable {
    /// 总览(星图两环,右侧全部规则卡片)。
    case overview
    /// 聚焦某个分类(星图只显示该分类的工具)。
    case category(CleanRule.Category)
    /// 聚焦某条规则(星图显示其条目,右侧详情面板)。
    case rule(String)
}

struct VisibleGroup {
    let category: CleanRule.Category
    let results: [RuleScanResult]
    var total: Int64 { results.reduce(0) { $0 + $1.totalSize } }
    var maxSize: Int64 { results.map(\.totalSize).max() ?? 0 }

    /// 收起时替代明细的一行:谁占了大头。
    var summary: String {
        let top = results.prefix(3)
            .filter { $0.totalSize > 0 }
            .map { "\($0.rule.name) \(Formatting.bytes($0.totalSize))" }
        let rest = results.count - top.count
        return rest > 0 ? (top + [L("其余 \(rest) 项")]).joined(separator: " · ")
                        : top.joined(separator: " · ")
    }
}

enum RuleSelection {
    case none, partial, all
}

@MainActor
@Observable
final class AppModel {
    var results: [RuleScanResult] = []
    /// 以「条目」为粒度的选择(ScanEntry.id 即路径)。
    var selectedEntryIDs: Set<String> = []
    var isBusy = false
    /// 底部操作反馈。存事件而非成品串,换语言时才能跟着重新取词。
    var lastSummary: ActionSummary?
    var route: Route = .overview
    var showEmptyRules = false
    /// 正在执行的 Docker 深度清理项。
    var pruningTarget: DockerPruneTarget?
    /// Docker 逐项清单(镜像/容器/数据卷)。
    var dockerInventory: DockerInventory?
    var isLoadingInventory = false

    /// worktree 规则不走通用路径扫描:WorktreeDiscovery 全量发现时已经算过尺寸,
    /// 再展开一次 ~/.codex/worktrees/*/* 就是把同一批几十万文件重算一遍。
    private let scanRules = BuiltinRules.all.filter { $0.id != "tool.codex-worktrees" }
    /// +1 = worktree 全量发现。它也贡献总量,不算进进度的话,进度条说"扫完了"之后
    /// 数字还会自己跳一下。
    private var totalRuleCount: Int { scanRules.count + 1 }
    private var scannedRuleCount = 0
    var scanProgressText: String { "\(scannedRuleCount)/\(totalRuleCount)" }

    var totalBytes: Int64 {
        results.reduce(0) { $0 + $1.totalSize }
    }

    /// 底部「清理」按钮真正能拿走的量。总量里有一大半是仅报告项
    /// (OrbStack / 模拟器 / worktree / Ollama),得逐个进详情页用专用命令处理,
    /// 混在一起报会让人以为点一下就能全清掉。
    var directlyCleanableBytes: Int64 {
        results.filter { $0.rule.safety != .reportOnly }.reduce(0) { $0 + $1.totalSize }
    }

    var reportOnlyBytes: Int64 { totalBytes - directlyCleanableBytes }

    /// 启动卷容量,给总量一个参照系。清理前后都刷新。
    var diskSpace: DiskSpace?

    func refreshDiskSpace() {
        diskSpace = DiskSpace.current()
    }

    var selectedBytes: Int64 {
        results.reduce(0) { sum, result in
            sum + result.entries
                .filter { selectedEntryIDs.contains($0.id) }
                .reduce(0) { $0 + $1.size }
        }
    }

    /// 只统计当前扫描结果里仍存在的已选条目。
    var selectedEntryCount: Int {
        results.reduce(0) { sum, result in
            sum + result.entries.filter { selectedEntryIDs.contains($0.id) }.count
        }
    }

    func categoryBytes(_ category: CleanRule.Category) -> Int64 {
        results
            .filter { $0.rule.category == category }
            .reduce(0) { $0 + $1.totalSize }
    }

    func result(withID id: String) -> RuleScanResult? {
        results.first { $0.rule.id == id }
    }

    /// 总览页的分组结果,按大小降序。
    var visibleGroups: [VisibleGroup] {
        CleanRule.Category.allCases.compactMap { category in
            var group = results.filter { $0.rule.category == category }
            if !showEmptyRules {
                group = group.filter { $0.totalSize > 0 }
            }
            group.sort { $0.totalSize > $1.totalSize }
            return group.isEmpty ? nil : VisibleGroup(category: category, results: group)
        }
    }

    // MARK: - 选择

    func selection(for result: RuleScanResult) -> RuleSelection {
        let selected = result.entries.filter { selectedEntryIDs.contains($0.id) }.count
        if selected == 0 { return .none }
        return selected == result.entries.count ? .all : .partial
    }

    func isSelected(_ entry: ScanEntry) -> Bool {
        selectedEntryIDs.contains(entry.id)
    }

    /// 规则级复选框:全选 ↔ 全不选(半选状态视为「再点一下全选」)。
    func toggleRule(_ result: RuleScanResult) {
        guard result.rule.safety != .reportOnly else { return }
        let ids = result.entries.map(\.id)
        withAnimation(.snappy) {
            if selection(for: result) == .all {
                selectedEntryIDs.subtract(ids)
            } else {
                selectedEntryIDs.formUnion(ids)
            }
        }
    }

    /// 收起的分组。默认全收起:首屏 6 行,每行带「谁占了大头」的摘要,
    /// 信息没丢,但不用滚就能看完全局,再决定展开哪一组。
    var collapsedCategories: Set<CleanRule.Category> = Set(CleanRule.Category.allCases)

    func isExpanded(_ category: CleanRule.Category) -> Bool {
        !collapsedCategories.contains(category)
    }

    func toggleExpansion(_ category: CleanRule.Category) {
        withAnimation(.snappy) {
            if collapsedCategories.contains(category) {
                collapsedCategories.remove(category)
            } else {
                collapsedCategories.insert(category)
            }
        }
    }

    /// 分类级切换:该分类下所有可选条目 全选 ↔ 全不选(旭日图内环点击)。
    func toggleCategory(_ category: CleanRule.Category) {
        let ids = results
            .filter { $0.rule.category == category && $0.rule.safety != .reportOnly }
            .flatMap { $0.entries.map(\.id) }
        guard !ids.isEmpty else { return }
        withAnimation(.snappy) {
            if Set(ids).isSubset(of: selectedEntryIDs) {
                selectedEntryIDs.subtract(ids)
            } else {
                selectedEntryIDs.formUnion(ids)
            }
        }
    }

    func toggleEntry(_ result: RuleScanResult, _ entryID: String) {
        guard result.rule.safety != .reportOnly else { return }
        withAnimation(.snappy) {
            if selectedEntryIDs.contains(entryID) {
                selectedEntryIDs.remove(entryID)
            } else {
                selectedEntryIDs.insert(entryID)
            }
        }
    }

    // MARK: - 扫描与清理

    /// 已选集合与现存条目取交集,避免堆积指向已消失路径的僵尸 id。
    private func pruneSelection() {
        let valid = Set(results.flatMap { $0.entries.map(\.id) })
        selectedEntryIDs.formIntersection(valid)
    }

    /// 扫描结果原位落位:已有该规则则替换,否则追加(避免整屏清空闪烁)。
    /// OrbStack 特例:重扫产出的只有裸盘文件,若屏上已是 docker 分解,直接替换
    /// 会让详情页塌回加载态几秒(分解卡片全卸再重建)。此时先暂存新盘面,
    /// 等 refine 拿到新分解后一次性原位替换,页面全程不塌。
    private func apply(_ result: RuleScanResult) {
        if result.rule.id == "tool.orbstack",
           let existing = results.first(where: { $0.rule.id == result.rule.id }),
           existing.entries.contains(where: { $0.url.path.contains("/docker/") }),
           !result.entries.contains(where: { $0.url.path.contains("/docker/") }) {
            pendingOrbStackDiskEntries = result.entries
            refineOrbStackIfNeeded()
            return
        }
        withAnimation(.snappy) {
            if let index = results.firstIndex(where: { $0.rule.id == result.rule.id }) {
                results[index] = result
            } else {
                results.append(result)
            }
        }
    }

    func scan() {
        guard !isBusy else { return }
        isBusy = true
        scannedRuleCount = 0
        refreshDiskSpace()
        Task {
            // 与规则扫描并行起步(它要几秒,排在后面等于进页面才开始转),
            // 但一起等到齐才收工——总量不该在进度条走完之后再跳。
            async let worktreeScan: Void = discoverWorktrees(force: true)
            for await result in CacheScanner.scan(rules: scanRules) {
                scannedRuleCount += 1
                apply(result)
            }
            await worktreeScan
            scannedRuleCount += 1
            // 不做任何默认勾选:删什么由用户自己决定。
            pruneSelection()
            isBusy = false
        }
    }

    /// 定向重扫:只刷新受影响的规则,其余数据纹丝不动。
    func rescanRules(_ ids: Set<String>) {
        let rules = scanRules.filter { ids.contains($0.id) }
        guard !rules.isEmpty else { return }
        Task {
            for await result in CacheScanner.scan(rules: rules) {
                apply(result)
            }
            pruneSelection()
            if ids.contains("tool.orbstack") {
                refineOrbStackIfNeeded()
            }
        }
    }

    /// Codex worktree 清单(含本地 git 状态判据)。
    var worktrees: [WorktreeInfo]?
    var isLoadingWorktrees = false
    var removingWorktreeID: String?

    func loadWorktrees(force: Bool = false) {
        Task { await discoverWorktrees(force: force) }
    }

    private func discoverWorktrees(force: Bool) async {
        guard force || worktrees == nil, !isLoadingWorktrees else { return }
        isLoadingWorktrees = true
        // git 状态几百毫秒就齐了,尺寸要几秒。分两段收:清单先上屏,
        // 大小算完一个补一个,总量跟着往上爬,而不是空等十秒再整份蹦出来。
        for await snapshot in worktreeUpdates() {
            worktrees = snapshot
            applyWorktreeEntries()
        }
        isLoadingWorktrees = false
    }

    private func worktreeUpdates() -> AsyncStream<[WorktreeInfo]> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                WorktreeDiscovery.discover { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// worktree 清单回填规则条目,星图/总量才能覆盖 ~/.codex 之外的那些。
    private func applyWorktreeEntries() {
        guard let worktrees,
              let rule = BuiltinRules.all.first(where: { $0.id == "tool.codex-worktrees" })
        else { return }
        apply(RuleScanResult(
            rule: rule,
            entries: worktrees.map { ScanEntry(url: $0.path, size: $0.size ?? 0) }))
    }

    /// git worktree remove 删除;有风险的由 UI 确认后强制。
    func removeWorktree(_ info: WorktreeInfo) {
        guard removingWorktreeID == nil else { return }
        removingWorktreeID = info.id
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                CodexWorktreeLister.remove(info, force: info.isRisky)
            }.value
            removingWorktreeID = nil

            guard succeeded else {
                lastSummary = .worktreeRemoveFailed(name: info.repoName)
                // 失败原因未知,重新发现一次拿准真实状态
                loadWorktrees(force: true)
                return
            }
            lastSummary = .worktreeRemoved(name: info.repoName, bytes: info.size ?? 0)
            // 就地摘掉这一行。删成功了就只有它没了,没必要为此把全部 worktree
            // 重新发现一遍——那要几秒,行会僵在原地等着,像卡住一样。
            withAnimation(.snappy) {
                worktrees?.removeAll { $0.id == info.id }
            }
            applyWorktreeEntries()
        }
    }

    var isStartingOrbStack = false
    /// 正在执行推荐维护命令的规则 id。
    var runningCommandRuleID: String?

    /// App 内执行工具的官方维护命令(pnpm store prune 等),完成后重扫。
    func runMaintenance(_ command: MaintenanceCommand) {
        guard runningCommandRuleID == nil, !isBusy else { return }
        runningCommandRuleID = command.id
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                MaintenanceCommands.run(command)
            }.value
            lastSummary = succeeded
                ? .maintenanceRan(command: command.command)
                : .maintenanceFailed(command: command.command)
            runningCommandRuleID = nil
            rescanRules([command.id])
        }
    }

    /// 用户明确要求时才拉起 OrbStack,起来后自动细分并加载清单。
    func startOrbStack() {
        guard !isStartingOrbStack else { return }
        isStartingOrbStack = true
        Task {
            await Task.detached(priority: .userInitiated) {
                _ = try? Process.run(
                    URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-a", "OrbStack"])
                for _ in 0..<40 {
                    if DockerUsageLister.daemonAvailable { break }
                    try? await Task.sleep(for: .seconds(1))
                }
            }.value
            try? await Task.sleep(for: .seconds(2))
            isStartingOrbStack = false
            refineOrbStackIfNeeded(force: true)
            loadDockerInventory(force: true)
        }
    }

    /// `docker system df` 要 2~20s(daemon 越忙越慢),而分解只有点进 OrbStack 详情
    /// 才看得到——所以扫描只报磁盘占用,分解等进详情页时才拉,拉到再原位替换。
    /// 两者总量只差 0.25 GB(镜像/卷的逻辑大小 vs 稀疏镜像文件的实占),星图不受影响。
    var isRefiningOrbStack = false

    /// 重扫暂存的裸盘条目(此时屏上还是旧分解),refine 完成时一并替换。
    private var pendingOrbStackDiskEntries: [ScanEntry]?

    func refineOrbStackIfNeeded(force: Bool = false) {
        guard !isRefiningOrbStack,
              let current = results.first(where: { $0.rule.id == "tool.orbstack" }) else { return }
        let hasBreakdown = current.entries.contains { $0.url.path.contains("/docker/") }
        // 分解伪条目不能当盘面基数(base 会算错),没有暂存就取屏上的裸盘条目
        let diskEntries = pendingOrbStackDiskEntries
            ?? current.entries.filter { !$0.url.path.contains("/docker/") }
        guard !diskEntries.isEmpty else { return }
        guard force || !hasBreakdown || pendingOrbStackDiskEntries != nil else { return }

        isRefiningOrbStack = true
        Task {
            defer { isRefiningOrbStack = false }
            let refined = await Task.detached(priority: .utility, operation: {
                OrbStackRefresher.refinedEntries(diskEntries: diskEntries)
            }).value

            // 拉分解失败(daemon 忙/已退出)就退回裸盘条目,别让暂存悬空
            let replacement = refined ?? pendingOrbStackDiskEntries
            pendingOrbStackDiskEntries = nil
            guard let replacement,
                  let index = results.firstIndex(where: { $0.rule.id == "tool.orbstack" })
            else { return }
            withAnimation(.snappy) {
                results[index] = RuleScanResult(rule: results[index].rule, entries: replacement)
            }
        }
    }

    func loadDockerInventory(force: Bool = false) {
        guard force || dockerInventory == nil, !isLoadingInventory else { return }
        isLoadingInventory = true
        Task {
            let fetched = await Task.detached(priority: .userInitiated) {
                DockerInventoryLister.fetch()
            }.value
            withAnimation(.snappy) { dockerInventory = fetched }
            isLoadingInventory = false
        }
    }

    /// 删除单个 Docker 镜像/容器/数据卷:该行立刻动画移除,清单与总量后台对账。
    func deleteDockerItem(_ item: DockerItem) {
        guard pruningTarget == nil else { return }
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                DockerItemRemover.remove(item)
            }.value
            lastSummary = succeeded
                ? .dockerItemDeleted(name: item.name, bytes: item.size)
                : .dockerItemDeleteFailed(name: item.name)
            if succeeded, let inventory = dockerInventory {
                withAnimation(.snappy) { dockerInventory = inventory.removing(item) }
            }
            loadDockerInventory(force: true)
            rescanRules(["tool.orbstack", "tool.docker"])
        }
    }

    /// 删除单台模拟器(xcrun simctl delete),完成后定向重扫。
    func deleteSimulator(_ entry: ScanEntry) {
        guard let udid = SimulatorDeviceRemover.udid(for: entry.url) else { return }
        let name = entry.displayName
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                SimulatorDeviceRemover.remove(udid: udid)
            }.value
            lastSummary = succeeded
                ? .simulatorDeleted(name: name, bytes: entry.size)
                : .simulatorDeleteFailed(name: name)
            rescanRules(["xcode.simulator-devices"])
        }
    }

    /// 删除单个 Ollama 模型(ollama rm),完成后重扫。
    func deleteOllamaModel(_ entry: ScanEntry) {
        guard let name = OllamaModelRemover.modelName(for: entry.url) else { return }
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                OllamaModelRemover.remove(model: name)
            }.value
            lastSummary = succeeded
                ? .ollamaModelDeleted(name: name, bytes: entry.size)
                : .ollamaModelDeleteFailed(name: name)
            rescanRules(["tool.ollama"])
        }
    }

    // MARK: 最大的会话(Claude / Codex 详情页二级视角)

    var topSessions: [ScanEntry]?
    var isLoadingTopSessions = false

    /// 进详情页才拉:全量枚举 + 读 top N 的文件头,不该挡在扫描主流程里。
    func loadTopSessions(for ruleID: String) {
        topSessions = nil
        isLoadingTopSessions = true
        Task {
            let entries = await Task.detached(priority: .userInitiated) {
                ruleID == "code.claude-sessions"
                    ? AgentSessions.largestClaudeSessions()
                    : AgentSessions.largestCodexSessions()
            }.value
            topSessions = entries
            isLoadingTopSessions = false
        }
    }

    /// 删单份会话文件(挪废纸篓)。行先带动画从榜单抽掉(乐观更新),
    /// 文件操作后台跟进,完事静默校准——失败时行会自己回来。
    func deleteSessionFile(_ entry: ScanEntry, ruleID: String) {
        let name = entry.displayName
        withAnimation(.snappy) { topSessions?.removeAll { $0.id == entry.id } }
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                AgentSessions.remove(entry.url)
            }.value
            lastSummary = succeeded
                ? .cleaned(bytes: entry.size, toTrash: true, failures: 0)
                : .claudeSessionsDeleteFailed(name: name)
            rescanRules([ruleID])
            await refreshTopSessions(for: ruleID)
        }
    }

    /// 批量删会话文件(挪废纸篓),整批完成后只重扫并静默刷新一次。
    func deleteSessionFiles(_ entries: [ScanEntry], ruleID: String) {
        guard !entries.isEmpty else { return }
        let ids = Set(entries.map(\.id))
        withAnimation(.snappy) { topSessions?.removeAll { ids.contains($0.id) } }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                var failures = 0
                var bytes: Int64 = 0
                for entry in entries {
                    if AgentSessions.remove(entry.url) { bytes += entry.size } else { failures += 1 }
                }
                return (failures: failures, bytes: bytes)
            }.value
            lastSummary = .cleaned(bytes: result.bytes, toTrash: true, failures: result.failures)
            rescanRules([ruleID])
            await refreshTopSessions(for: ruleID)
        }
    }

    /// 静默刷新榜单:不像 loadTopSessions 那样先清空(整卡会闪白再重排),
    /// 拉完直接替换,行级增删由动画交代。
    private func refreshTopSessions(for ruleID: String) async {
        let entries = await Task.detached(priority: .userInitiated) {
            ruleID == "code.claude-sessions"
                ? AgentSessions.largestClaudeSessions()
                : AgentSessions.largestCodexSessions()
        }.value
        withAnimation(.snappy) { topSessions = entries }
    }

    /// 清一个项目的 Claude 会话(只删 jsonl,保留 memory/),完成后重扫。
    func deleteClaudeSessions(_ entry: ScanEntry) {
        let name = entry.displayName
        Task {
            let succeeded = await Task.detached(priority: .userInitiated) {
                ClaudeProjects.removeSessions(in: entry.url)
            }.value
            lastSummary = succeeded
                ? .cleaned(bytes: entry.size, toTrash: true, failures: 0)
                : .claudeSessionsDeleteFailed(name: name)
            rescanRules(["code.claude-sessions"])
        }
    }

    /// App 内执行 docker prune,完成后自动重扫。
    func prune(_ target: DockerPruneTarget) {
        guard !isBusy, pruningTarget == nil else { return }
        pruningTarget = target
        Task {
            let freed = await Task.detached(priority: .userInitiated) {
                DockerPruner.prune(target)
            }.value

            lastSummary = freed.map { .dockerPruned(target: target, freed: $0) }
                ?? .dockerPruneFailed(target: target)
            pruningTarget = nil
            loadDockerInventory(force: true)
            rescanRules(["tool.orbstack"])
        }
    }

    func clean(method: CleanMethod) {
        guard !isBusy else { return }
        let entries = results
            .filter { $0.rule.safety != .reportOnly }
            .flatMap(\.entries)
            .filter { selectedEntryIDs.contains($0.id) }
        guard !entries.isEmpty else { return }
        let affectedRuleIDs = Set(results
            .filter { res in res.entries.contains { selectedEntryIDs.contains($0.id) } }
            .map(\.rule.id))

        isBusy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Cleaner.clean(entries: entries, method: method)
            }.value

            lastSummary = .cleaned(
                bytes: result.freedBytes,
                toTrash: method == .trash,
                failures: result.failures.count)
            selectedEntryIDs = []
            isBusy = false
            refreshDiskSpace()
            rescanRules(affectedRuleIDs)
        }
    }
}
