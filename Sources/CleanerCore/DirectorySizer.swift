import Foundation

/// 一个目录的占用与「最后有人动过的时间」。
public struct DirectoryStats: Sendable {
    public let bytes: Int64
    /// 目录里最新的文件改动时间。判断「这东西还活着吗」比 git 提交时间靠谱:
    /// 没提交的编辑、跑过的构建都算进去。空目录为 nil。
    public let newestModification: Date?

    public init(bytes: Int64, newestModification: Date?) {
        self.bytes = bytes
        self.newestModification = newestModification
    }
}

/// 递归统计文件/目录的磁盘占用(分配大小,与 du/Finder 一致口径)。
public enum DirectorySizer {
    /// exclusiveOnly:跳过硬链接数 > 1 的文件(它们与目录外共享 inode,
    /// 删除本目录并不会释放这些字节)。
    public static func size(of url: URL, exclusiveOnly: Bool = false) -> Int64 {
        sizes(of: [url], exclusiveOnly: exclusiveOnly)[0]
    }

    public static func sizes(of urls: [URL], exclusiveOnly: Bool = false) -> [Int64] {
        stats(of: urls, exclusiveOnly: exclusiveOnly).map(\.bytes)
    }

    /// 一批目录的占用,共用一个任务池,返回值与入参同序。
    ///
    /// 关键是粒度而不只是并发:一个目录一个任务的话,最大的那个(2 GB 的 worktree)
    /// 会独自拖住整轮,其余核在旁边空转。所以先逐层拆到分片数够喂满所有核,
    /// 再统一分发——等价于 Go 里一个 channel 喂一组 worker,而不是一个目录一个 goroutine。
    public static func stats(of urls: [URL], exclusiveOnly: Bool = false) -> [DirectoryStats] {
        var totals = [Int64](repeating: 0, count: urls.count)
        // 遍历时顺手记最新 mtime:每个文件多一次比较,等于免费
        var newest = [time_t](repeating: 0, count: urls.count)
        var frontier: [Shard] = []

        for (index, url) in urls.enumerated() {
            var status = stat()
            // stat 而非 lstat:指向目录的符号链接照旧当目录统计
            guard stat(url.path, &status) == 0 else { continue }
            if status.st_mode & S_IFMT == S_IFDIR {
                frontier.append(Shard(root: index, path: url.resolvingSymlinksInPath().path))
            } else {
                totals[index] += bytes(of: status, exclusiveOnly: exclusiveOnly)
                newest[index] = max(newest[index], status.st_mtimespec.tv_sec)
            }
        }

        // 展开的层数有限:readdir 便宜,但过深就是把 fts 的活儿用慢办法重做一遍
        let target = ProcessInfo.processInfo.activeProcessorCount * 4
        for _ in 0..<maxSplitDepth where frontier.count < target {
            guard let next = expand(frontier, into: &totals, newest: &newest,
                                    exclusiveOnly: exclusiveOnly)
            else { break }
            frontier = next
        }

        let partials = ParallelMap.run(frontier) { walk($0.path, exclusiveOnly: exclusiveOnly) }
        for (index, shard) in frontier.enumerated() {
            totals[shard.root] += partials[index].bytes
            newest[shard.root] = max(newest[shard.root], partials[index].newest)
        }
        return (0..<urls.count).map { index in
            DirectoryStats(
                bytes: totals[index],
                newestModification: newest[index] > 0
                    ? Date(timeIntervalSince1970: TimeInterval(newest[index]))
                    : nil)
        }
    }

    /// 待遍历的一棵子树,以及它算在哪个入参头上。
    private struct Shard {
        let root: Int
        let path: String
    }

    private static let maxSplitDepth = 4

    /// 把每个分片展开一层:子目录成为新分片,直接命中的文件当场计入。
    /// 一个都展不开时返回 nil,让调用方停手(否则会原地打转)。
    private static func expand(_ frontier: [Shard], into totals: inout [Int64],
                               newest: inout [time_t], exclusiveOnly: Bool) -> [Shard]? {
        var next: [Shard] = []
        var expandedAny = false
        for shard in frontier {
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: shard.path)
            else {
                next.append(shard)  // 读不动就整棵交给 fts
                continue
            }
            expandedAny = true
            for child in children {
                let path = shard.path + "/" + child
                var status = stat()
                guard lstat(path, &status) == 0 else { continue }
                switch status.st_mode & S_IFMT {
                case S_IFDIR:
                    next.append(Shard(root: shard.root, path: path))
                case S_IFREG:
                    totals[shard.root] += bytes(of: status, exclusiveOnly: exclusiveOnly)
                    newest[shard.root] = max(newest[shard.root], status.st_mtimespec.tv_sec)
                default:
                    break  // 符号链接、设备节点等不计(与 fts 口径一致)
                }
            }
        }
        return expandedAny ? next : nil
    }

    private static func bytes(of status: stat, exclusiveOnly: Bool) -> Int64 {
        if exclusiveOnly, status.st_nlink > 1 { return 0 }
        return Int64(status.st_blocks) * 512
    }

    /// 用 POSIX fts 遍历一棵子树,和 du 走同一条路。
    /// Foundation 的 URL 枚举器每个文件都要建 URL 对象再查一次 resourceValues,
    /// 实测每文件 ~120µs——十几万文件的 worktree 就是十几秒;fts 直接复用遍历时
    /// 已经做过的 stat,快一个数量级。
    private static func walk(_ path: String, exclusiveOnly: Bool) -> (bytes: Int64, newest: time_t) {
        var total: Int64 = 0
        var newest: time_t = 0
        var pathBytes = Array(path.utf8CString)
        pathBytes.withUnsafeMutableBufferPointer { pathBuffer in
            var argv: [UnsafeMutablePointer<CChar>?] = [pathBuffer.baseAddress, nil]
            argv.withUnsafeMutableBufferPointer { argvBuffer in
                // PHYSICAL:不跟进符号链接(与原枚举器一致)。
                // NOCHDIR:fts 默认会 chdir,而工作目录是进程全局的——并发遍历必须关掉。
                guard let stream = fts_open(
                    argvBuffer.baseAddress, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
                defer { fts_close(stream) }

                while let entry = fts_read(stream) {
                    if Task.isCancelled { break }
                    // 只计普通文件:目录自身、符号链接、设备节点都不算(与原口径一致)
                    guard entry.pointee.fts_info == UInt16(FTS_F),
                          let status = entry.pointee.fts_statp else { continue }
                    total += bytes(of: status.pointee, exclusiveOnly: exclusiveOnly)
                    newest = max(newest, status.pointee.st_mtimespec.tv_sec)
                }
            }
        }
        return (total, newest)
    }
}
