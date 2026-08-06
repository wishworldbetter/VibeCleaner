import Foundation

/// 一条被扫描到的实际路径及其占用。
public struct ScanEntry: Identifiable, Hashable, Sendable {
    public let url: URL
    public let size: Int64
    /// 合成条目(不对应真实文件,如 docker 占用分解)的结构化名字。
    /// 存参数而不是存拼好的串:名字要跟着界面语言变,而扫描结果不该为
    /// 换个语言就重扫一遍。url 那边存语言无关的标识,好让 id 保持稳定。
    public let label: EntryLabel?
    public var id: String { url.path }

    public init(url: URL, size: Int64, label: EntryLabel? = nil) {
        self.url = url
        self.size = size
        self.label = label
    }
}

/// 合成条目的名字。渲染时才取词。
public enum EntryLabel: Hashable, Sendable {
    /// `docker system df` 的一类占用:类别 + 个数 + 可回收量(docker 报的原文,如 "1.2GB")
    case dockerUsage(kind: DockerUsageKind, count: String, reclaimable: String?)
    /// 虚拟磁盘里 docker 分解之外的差额
    case dockerOther
    /// 语言无关的现成名字(如 Claude 项目的真实路径),直接展示。
    case literal(String)

    public var text: String {
        switch self {
        case .dockerUsage(let kind, let count, let reclaimable):
            let base = L("\(kind.displayName) \(count) 个")
            guard let reclaimable else { return base }
            return base + " · " + L("可回收 \(reclaimable)")
        case .dockerOther:
            return L("系统与其他")
        case .literal(let value):
            return value
        }
    }
}

/// `docker system df` 里的占用类别。
public enum DockerUsageKind: String, Hashable, Sendable, CaseIterable {
    case images, containers, volumes, buildCache

    /// df 输出的 Type 字段 → 类别。
    public static func from(dfType: String) -> DockerUsageKind? {
        switch dfType {
        case "Images": .images
        case "Containers": .containers
        case "Local Volumes": .volumes
        case "Build Cache": .buildCache
        default: nil
        }
    }

    public var displayName: String {
        switch self {
        case .images: L("镜像")
        case .containers: L("容器")
        case .volumes: L("数据卷")
        case .buildCache: L("构建缓存")
        }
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
                            // Claude 会话按项目列出,尺寸只算会话 jsonl(memory/ 不算不删)
                            if rule.id == "code.claude-sessions" {
                                return RuleScanResult(
                                    rule: rule, entries: ClaudeProjects.sessionEntries())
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
