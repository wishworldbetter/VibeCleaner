import Foundation

/// docker CLI 的查找与执行(仅在 daemon socket 已存在时运行,避免把没在跑的 VM 拉起来)。
enum DockerCLI {
    static var socketPath: String {
        ("~/.orbstack/run/docker.sock" as NSString).expandingTildeInPath
    }

    static var daemonAvailable: Bool {
        FileManager.default.fileExists(atPath: socketPath)
    }

    static func binary() -> String? {
        CommandRunner.findBinary(
            ["~/.orbstack/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker"])
    }

    /// 同步执行 docker 命令,返回 stdout;失败/超时返回 nil。请在后台线程调用。
    static func run(_ arguments: [String], timeout: TimeInterval) -> String? {
        guard daemonAvailable, let binary = binary() else { return nil }
        return CommandRunner.run(binary: binary, arguments: arguments, timeout: timeout)
    }
}

/// 通过 `docker system df` 获取镜像/容器/数据卷/构建缓存的占用分解。
public enum DockerUsageLister {
    /// daemon 是否在运行(socket 是否存在)。
    public static var daemonAvailable: Bool { DockerCLI.daemonAvailable }

    public static func entries(pseudoBase: URL) -> [ScanEntry] {
        guard let text = DockerCLI.run(
            ["system", "df", "--format", "{{json .}}"], timeout: 20
        ) else { return [] }

        var result: [ScanEntry] = []
        for line in text.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = object["Type"] as? String,
                  let kind = DockerUsageKind.from(dfType: type) else { continue }

            let size = parseDockerSize(object["Size"] as? String ?? "")
            let count = object["TotalCount"].map { "\($0)" } ?? "?"
            let reclaimable = (object["Reclaimable"] as? String)?
                .split(separator: " ").first
                .map(String.init)
                .flatMap { $0 == "0B" ? nil : $0 }

            result.append(ScanEntry(
                // 路径用语言无关的标识:名字跟着语言变,但 id(= url.path)不能变
                url: pseudoBase.appendingPathComponent(kind.rawValue),
                size: size,
                label: .dockerUsage(kind: kind, count: count, reclaimable: reclaimable)))
        }
        return result
    }

    /// docker 的十进制人类可读尺寸("12.28GB"、"866.9MB"、"0B")转字节。
    static func parseDockerSize(_ string: String) -> Int64 {
        let units: [(String, Double)] = [
            ("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1),
        ]
        for (unit, multiplier) in units {
            if string.hasSuffix(unit), let value = Double(string.dropLast(unit.count)) {
                return Int64(value * multiplier)
            }
        }
        return 0
    }
}

/// OrbStack 条目细化:磁盘镜像文件 → docker 占用分解(+「系统与其他」差额)。
/// 扫描高峰期 df 常超时,可在扫描结束后调用本方法补拉。
public enum OrbStackRefresher {
    public static func refinedEntries(diskEntries: [ScanEntry]) -> [ScanEntry]? {
        guard let base = diskEntries.first?.url.deletingLastPathComponent() else { return nil }
        let diskTotal = diskEntries.reduce(Int64(0)) { $0 + $1.size }
        var breakdown = DockerUsageLister.entries(
            pseudoBase: base.appendingPathComponent("docker"))
        guard !breakdown.isEmpty else { return nil }

        let breakdownTotal = breakdown.reduce(Int64(0)) { $0 + $1.size }
        if diskTotal > breakdownTotal {
            breakdown.append(ScanEntry(
                url: base.appendingPathComponent("docker/other"),
                size: diskTotal - breakdownTotal,
                label: .dockerOther))
        }
        return breakdown.sorted { $0.size > $1.size }
    }
}

// MARK: - Docker 深度清理

public enum DockerPruneTarget: String, CaseIterable, Identifiable, Sendable {
    case buildCache = "build-cache"
    case images
    case containers
    case volumes

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .buildCache: L("构建缓存")
        case .images: L("未使用镜像")
        case .containers: L("已停止容器")
        case .volumes: L("未使用数据卷")
        }
    }

    public var detail: String {
        switch self {
        case .buildCache: L("docker builder prune,下次构建时重新生成")
        case .images: L("删除未被任何容器引用的镜像,需要时重新拉取")
        case .containers: L("删除所有已退出的容器")
        case .volumes: L("删除未被容器挂载的数据卷,卷内数据(如数据库)永久丢失")
        }
    }

    /// 是否有数据永久丢失风险(需要额外确认)。
    public var isDestructive: Bool { self == .volumes }

    /// 对应的 df 占用类别,用来在分解条目里找出这一项的「可回收」量。
    public var usageKind: DockerUsageKind {
        switch self {
        case .buildCache: .buildCache
        case .images: .images
        case .containers: .containers
        case .volumes: .volumes
        }
    }

    var arguments: [String] {
        switch self {
        case .buildCache: ["builder", "prune", "-f"]
        case .images: ["image", "prune", "-af"]
        case .containers: ["container", "prune", "-f"]
        case .volumes: ["volume", "prune", "-af"]
        }
    }
}

// MARK: - Docker 逐项清单

public struct DockerItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case image, container, volume
    }

    public let kind: Kind
    public let name: String
    public let detail: String
    public let size: Int64
    /// 传给删除命令的标识(镜像/容器 ID 或卷名)。
    public let ref: String
    public var id: String { kind.rawValue + ":" + ref }
}

public struct DockerInventory: Sendable {
    public let images: [DockerItem]
    public let containers: [DockerItem]
    public let volumes: [DockerItem]

    /// 单项删除成功后先把该行从屏上清单移掉(行级动画),再由后台重拉对账。
    public func removing(_ item: DockerItem) -> DockerInventory {
        DockerInventory(
            images: images.filter { $0.id != item.id },
            containers: containers.filter { $0.id != item.id },
            volumes: volumes.filter { $0.id != item.id })
    }
}

/// `docker system df -v`:逐个列出镜像/容器/数据卷(名字 + 大小)。
public enum DockerInventoryLister {
    public static func fetch() -> DockerInventory? {
        guard let text = DockerCLI.run(
            ["system", "df", "-v", "--format", "{{json .}}"], timeout: 30
        ) else { return nil }
        return parse(text)
    }

    static func parse(_ text: String) -> DockerInventory? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return nil }

        func shortID(_ raw: String) -> String {
            String(raw.replacingOccurrences(of: "sha256:", with: "").prefix(12))
        }
        let bySize: (DockerItem, DockerItem) -> Bool = { $0.size > $1.size }

        var images: [DockerItem] = []
        for entry in object["Images"] as? [[String: Any]] ?? [] {
            let repository = entry["Repository"] as? String ?? "<none>"
            let tag = entry["Tag"] as? String ?? "<none>"
            let ref = shortID(entry["ID"] as? String ?? "")
            let inUse = (entry["Containers"] as? String).flatMap(Int.init) ?? 0
            images.append(DockerItem(
                kind: .image,
                name: repository == "<none>" ? L("悬空镜像 \(ref)") : "\(repository):\(tag)",
                detail: inUse > 0 ? L("被 \(inUse) 个容器使用") : L("未被容器使用"),
                size: DockerUsageLister.parseDockerSize(entry["Size"] as? String ?? ""),
                ref: ref))
        }

        var containers: [DockerItem] = []
        for entry in object["Containers"] as? [[String: Any]] ?? [] {
            // Size 形如 "63B (virtual 197MB)",取容器自身可写层
            let sizeText = (entry["Size"] as? String ?? "").split(separator: " ").first ?? "0B"
            containers.append(DockerItem(
                kind: .container,
                name: entry["Names"] as? String ?? "?",
                detail: [entry["Image"] as? String, entry["Status"] as? String]
                    .compactMap(\.self).joined(separator: " · "),
                size: DockerUsageLister.parseDockerSize(String(sizeText)),
                ref: shortID(entry["ID"] as? String ?? "")))
        }

        var volumes: [DockerItem] = []
        for entry in object["Volumes"] as? [[String: Any]] ?? [] {
            let name = entry["Name"] as? String ?? "?"
            let links = (entry["Links"] as? String).flatMap(Int.init) ?? 0
            volumes.append(DockerItem(
                kind: .volume,
                name: name,
                detail: links > 0 ? L("被 \(links) 个容器挂载") : L("未被容器挂载"),
                size: DockerUsageLister.parseDockerSize(entry["Size"] as? String ?? ""),
                ref: name))
        }

        return DockerInventory(
            images: images.sorted(by: bySize),
            containers: containers.sorted(by: bySize),
            volumes: volumes.sorted(by: bySize))
    }
}

public enum DockerItemRemover {
    /// 删除单个镜像/容器/数据卷。占用中的资源 docker 会拒绝,返回 false。
    public static func remove(_ item: DockerItem) -> Bool {
        let arguments: [String] =
            switch item.kind {
            case .image: ["rmi", item.ref]
            case .container: ["rm", item.ref]
            case .volume: ["volume", "rm", item.ref]
            }
        return DockerCLI.run(arguments, timeout: 120) != nil
    }
}

public enum DockerPruner {
    /// 执行清理,返回 docker 报告的释放量("11.73GB");失败返回 nil。请在后台线程调用。
    public static func prune(_ target: DockerPruneTarget) -> String? {
        guard let output = DockerCLI.run(target.arguments, timeout: 300) else { return nil }
        if let line = output.split(separator: "\n").last(where: { $0.contains("reclaimed space:") }),
           let amount = line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) {
            return amount
        }
        return "0B"
    }
}
