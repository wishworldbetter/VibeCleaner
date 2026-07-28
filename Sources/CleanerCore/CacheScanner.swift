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
                            // 一条规则展开出的路径共用一个任务池:一个 4 GB 的
                            // ~/Library/Caches/* 条目不该让同规则的其他条目排队干等
                            let sizes = DirectorySizer.sizes(
                                of: urls, exclusiveOnly: rule.exclusiveSizeOnly)
                            let entries = zip(urls, sizes)
                                .map { ScanEntry(url: $0, size: $1) }
                                .sorted { $0.size > $1.size }
                            // OrbStack 的虚拟磁盘从外面看是一个大文件,内部分解要问
                            // `docker system df`——实测 2~20s(取决于 daemon 忙不忙),
                            // 不能挡在扫描完成的路上。这里只报磁盘占用,分解由上层
                            // 拿到条目后异步调 OrbStackRefresher 补拉。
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
