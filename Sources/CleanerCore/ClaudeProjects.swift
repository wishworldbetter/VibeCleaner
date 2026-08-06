import Foundation

/// Claude Code 的会话记录:`~/.claude/projects/<编码后的路径>/<sessionID>.jsonl`。
///
/// 目录名不能反解成路径:编码是把 `/` 和所有非 `[a-zA-Z0-9-]` 的字符统统换成 `-`,
/// 路径里本来就带 `-` 的(比如 `ios-dev`)还原时就分不清哪个是分隔符了。
/// 所以工作目录要从 jsonl 里的 `"cwd"` 字段读——那才是权威值。
public enum ClaudeProjects {
    static var home: URL {
        URL(fileURLWithPath: ("~/.claude/projects" as NSString).expandingTildeInPath)
    }

    /// 从一段 jsonl 文本里取第一个 `"cwd"` 的值。纯函数,可测。
    static func firstCwd(inJSONL text: String) -> String? {
        guard let key = text.range(of: "\"cwd\"") else { return nil }
        var index = key.upperBound
        // 跳过 `:` 和空白,停在开引号上
        while index < text.endIndex, text[index] != "\"" {
            guard text[index] == ":" || text[index].isWhitespace else { return nil }
            index = text.index(after: index)
        }
        guard index < text.endIndex else { return nil }
        index = text.index(after: index)

        var value = ""
        while index < text.endIndex {
            let character = text[index]
            if character == "\\" {
                // JSON 转义:路径里出现的现实情况是 \/ 和 \\,别的原样留着
                let next = text.index(after: index)
                guard next < text.endIndex else { return nil }
                value.append(text[next])
                index = text.index(after: next)
                continue
            }
            if character == "\"" { return value.isEmpty ? nil : value }
            value.append(character)
            index = text.index(after: index)
        }
        return nil  // 读到头也没闭合 = 被截断了,当作没有
    }

    /// 每个项目目录取最新的一份会话,读出它的工作目录。请在后台线程调用。
    public static func workspaceSeeds() -> [String] {
        let fileManager = FileManager.default
        guard let directories = try? fileManager.contentsOfDirectory(
            at: home, includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }

        return ParallelMap.run(directories) { directory -> String? in
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
            else { return nil }
            // 取最新一份:同一个项目目录下,老会话的 cwd 可能已经不存在了
            let newest = files
                .filter { $0.pathExtension == "jsonl" }
                .max { modified($0) < modified($1) }
            guard let newest, let text = head(of: newest, bytes: 256 * 1024) else { return nil }
            return firstCwd(inJSONL: text)
        }.compactMap { $0 }
    }

    /// 「Claude Code 会话记录」规则的条目:一个项目目录一条。
    /// 只统计顶层 *.jsonl(会话本体);memory/ 等子目录不算——它们不是清理对象。
    /// 名字用会话里的 cwd(真实项目路径),编码目录名(-Users-star-…)人读不了。
    /// 请在后台线程调用。
    public static func sessionEntries() -> [ScanEntry] {
        let fileManager = FileManager.default
        guard let directories = try? fileManager.contentsOfDirectory(
            at: home, includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }

        return ParallelMap.run(directories) { directory -> ScanEntry? in
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
            else { return nil }
            let sessions = files.filter { $0.pathExtension == "jsonl" }
            let bytes = sessions.reduce(Int64(0)) {
                $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            guard bytes > 0 else { return nil }

            let newest = sessions.max { modified($0) < modified($1) }
            let cwd = newest.flatMap { head(of: $0, bytes: 256 * 1024) }.flatMap(firstCwd)
            let name = cwd.map { path in
                let homePath = NSHomeDirectory()
                return path.hasPrefix(homePath) ? "~" + path.dropFirst(homePath.count) : path
            }
            return ScanEntry(url: directory, size: bytes, label: name.map { .literal($0) })
        }
        .compactMap { $0 }
        .sorted { $0.size > $1.size }
    }

    /// 清一个项目的会话:只动顶层 *.jsonl(移到废纸篓,可反悔),
    /// memory/ 与其他文件原样保留。全部成功才返回 true。
    public static func removeSessions(in directory: URL) -> Bool {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        else { return false }
        var allSucceeded = true
        for file in files where file.pathExtension == "jsonl" {
            do { try fileManager.trashItem(at: file, resultingItemURL: nil) }
            catch { allSucceeded = false }
        }
        return allSucceeded
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
    }

    /// 只读文件开头:整份会话可能有几十 MB,而 cwd 就在头几行。
    static func head(of url: URL, bytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: bytes), !data.isEmpty else { return nil }
        // 按字节截断可能把多字节字符切两半,所以用有损解码而不是 String(data:encoding:)
        return String(decoding: data, as: UTF8.self)
    }
}
