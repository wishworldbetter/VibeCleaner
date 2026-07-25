import Foundation

/// 一条被扫描到的实际路径及其占用。
public struct ScanEntry: Identifiable, Hashable, Sendable {
    public let url: URL
    public let size: Int64
    public var id: String { url.path }

    public init(url: URL, size: Int64) {
        self.url = url
        self.size = size
    }
}

/// 某条规则的扫描结果。
public struct RuleScanResult: Identifiable, Sendable {
    public let rule: CleanRule
    public let entries: [ScanEntry]
    public var id: String { rule.id }
    public var totalSize: Int64 { entries.reduce(0) { $0 + $1.size } }

    public init(rule: CleanRule, entries: [ScanEntry]) {
        self.rule = rule
        self.entries = entries
    }
}

/// 并发扫描一组规则,结果按完成顺序陆续产出。
public enum CacheScanner {
    public static func scan(rules: [CleanRule]) -> AsyncStream<RuleScanResult> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: RuleScanResult.self) { group in
                    for rule in rules {
                        group.addTask {
                            // Ollama 需要解析 manifest 才能按模型列出;解析失败时退回通用路径扫描
                            if rule.id == "tool.ollama", let entries = OllamaModelLister.entries() {
                                return RuleScanResult(rule: rule, entries: entries)
                            }
                            let urls = rule.paths.flatMap { PathExpander.expand($0) }
                            let entries = urls
                                .map { ScanEntry(url: $0, size: DirectorySizer.size(of: $0)) }
                                .sorted { $0.size > $1.size }

                            // OrbStack 的虚拟磁盘从外面看是一个大文件;daemon 在跑时
                            // 用 docker system df 展示内部分解,差额记为"系统与其他",
                            // 使条目之和仍等于磁盘实际占用。
                            if rule.id == "tool.orbstack", let base = urls.first?.deletingLastPathComponent() {
                                let diskTotal = entries.reduce(0) { $0 + $1.size }
                                var breakdown = DockerUsageLister.entries(
                                    pseudoBase: base.appendingPathComponent("docker"))
                                if !breakdown.isEmpty {
                                    let breakdownTotal = breakdown.reduce(0) { $0 + $1.size }
                                    if diskTotal > breakdownTotal {
                                        breakdown.append(ScanEntry(
                                            url: base.appendingPathComponent("docker/系统与其他"),
                                            size: diskTotal - breakdownTotal))
                                    }
                                    return RuleScanResult(
                                        rule: rule,
                                        entries: breakdown.sorted { $0.size > $1.size })
                                }
                            }
                            return RuleScanResult(rule: rule, entries: entries)
                        }
                    }
                    for await result in group {
                        continuation.yield(result)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
