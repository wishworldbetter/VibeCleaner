import Foundation

/// 「最大的会话」清单:Claude / Codex 会话规则详情页的二级视角。
/// 条目 = 单份会话 jsonl,名字 = 会话头部记录的工作目录 + 最后改动日期。
/// 通用数据模型是「规则 → 平铺条目」,这里不动它,走详情页专属区块(同 Docker 清单)。
public enum AgentSessions {
    static var codexHome: URL {
        URL(fileURLWithPath: ("~/.codex/sessions" as NSString).expandingTildeInPath)
    }

    /// 请在后台线程调用。
    public static func largestClaudeSessions(limit: Int = 10) -> [ScanEntry] {
        let fileManager = FileManager.default
        guard let directories = try? fileManager.contentsOfDirectory(
            at: ClaudeProjects.home, includingPropertiesForKeys: nil) else { return [] }
        var files: [URL] = []
        for directory in directories {
            guard let children = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { continue }
            files.append(contentsOf: children.filter { $0.pathExtension == "jsonl" })
        }
        return top(files, limit: limit)
    }

    /// 请在后台线程调用。Codex 按 年/月/日 存,直接递归枚举。
    public static func largestCodexSessions(limit: Int = 10) -> [ScanEntry] {
        guard let enumerator = FileManager.default.enumerator(
            at: codexHome, includingPropertiesForKeys: [.fileSizeKey]) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            files.append(url)
        }
        return top(files, limit: limit)
    }

    /// 单份会话挪废纸篓(可反悔)。
    public static func remove(_ url: URL) -> Bool {
        (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil
    }

    private static func top(_ files: [URL], limit: Int) -> [ScanEntry] {
        let sized: [(url: URL, size: Int64)] = files.compactMap { url in
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  size > 0 else { return nil }
            return (url, Int64(size))
        }
        return sized.sorted { $0.size > $1.size }.prefix(limit).map { url, size in
            // cwd 在文件头几行(Claude 的 cwd 字段 / Codex 的 session_meta),
            // 只给最终的 top N 做这次 IO,一共十来次
            let cwd = ClaudeProjects.head(of: url, bytes: 256 * 1024)
                .flatMap(ClaudeProjects.firstCwd)
            let home = NSHomeDirectory()
            var name = cwd.map {
                $0.hasPrefix(home) ? "~" + $0.dropFirst(home.count) : $0
            } ?? url.deletingPathExtension().lastPathComponent
            if let modified = (try? url.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                name += " · " + modified.formatted(.iso8601.year().month().day())
            }
            return ScanEntry(url: url, size: size, label: .literal(name))
        }
    }
}
