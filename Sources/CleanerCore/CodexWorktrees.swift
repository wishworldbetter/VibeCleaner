import Foundation

/// 一个 git worktree 及其安全状态。
/// 判据只回答一件事:**删了会丢什么**。全部来自 worktree 本地的 git 状态。
public struct WorktreeInfo: Identifiable, Sendable {
    public let path: URL
    public let repoName: String
    /// 主仓路径。
    public let parentRepo: URL
    /// 分支名;nil = 游离检出(HEAD 直接指着 commit,没有分支拴着)。
    public let branch: String?
    /// 目录占用;nil = 还在算。git 状态几百毫秒就齐了,而遍历几十万文件要好几秒,
    /// 没必要为了一个不影响「删不删」的数字把整张清单压着不给看。
    public let size: Int64?
    /// 最后一次有文件被改动的时间。
    public let lastModified: Date?
    /// 未提交改动的文件数——删了这些改动就没了。
    public let dirtyFiles: Int
    /// 只存在于这个 worktree 的提交数:不在任何分支、也不在任何远端上。
    ///
    /// 关键在于 `git worktree remove` **不删分支**,所以挂在分支上的提交删完照样活着,
    /// 哪怕它一次都没推送过。真正会变成没人引用的,只有游离检出上的提交。
    public let orphanCommits: Int
    /// 仓库有没有配远端。不参与风险判定,只用来在说明里提一句「本地没有备份」。
    public let hasRemote: Bool

    public var id: String { path.path }

    func withSize(_ size: Int64, modified: Date?) -> WorktreeInfo {
        WorktreeInfo(path: path, repoName: repoName, parentRepo: parentRepo, branch: branch,
                     size: size, lastModified: modified, dirtyFiles: dirtyFiles,
                     orphanCommits: orphanCommits, hasRemote: hasRemote)
    }

    /// 删除是否有丢失工作的风险。
    public var isRisky: Bool {
        dirtyFiles > 0 || orphanCommits > 0
    }
}

/// 全局 let 是惰性且线程安全的:git 路径探测只做一次,不必每次调用都 stat 一遍。
private let gitBinary = CommandRunner.findBinary(["/usr/bin/git", "/opt/homebrew/bin/git"])

private func runGit(_ arguments: [String]) -> String? {
    guard let binary = gitBinary else { return nil }
    return CommandRunner.run(binary: binary, arguments: arguments, timeout: 30)
}

/// 全量 worktree 发现:
/// 各家 agent 的会话记录 → cwd 种子 → 主仓集合 → `git worktree list` 登记的全部
/// 派生 worktree(无论散落在哪);再用 ~/.codex/worktrees 目录兜底主仓已删的孤儿。
public enum WorktreeDiscovery {
    /// 种子来源合并:只认 Codex 的话,用 Claude Code 开的仓一个都发现不了。
    static func sessionSeeds() -> [String] {
        codexSessionSeeds() + ClaudeProjects.workspaceSeeds()
    }

    /// 从 Codex 会话库读出所有工作目录(只读打开,Codex 在跑也不冲突)。
    static func codexSessionSeeds() -> [String] {
        let db = ("~/.codex/state_5.sqlite" as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: db),
              let output = CommandRunner.run(
                binary: "/usr/bin/sqlite3",
                arguments: ["-readonly", "file:\(db)?mode=ro",
                            "SELECT DISTINCT cwd FROM threads;"],
                timeout: 10)
        else { return [] }
        return output.split(separator: "\n").map(String.init)
    }

    /// 过滤非项目路径(纯函数,可测)。
    static func filteredSeeds(_ raw: [String], home: String = NSHomeDirectory()) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for path in raw {
            guard path.hasPrefix("/"), path != "/", path != home,
                  !path.hasPrefix("/tmp"), !path.hasPrefix("/private/tmp"),
                  !path.hasPrefix("/var/folders"), !path.hasPrefix("/private/var/folders"),
                  !path.hasPrefix(home + "/.codex"),
                  !path.hasPrefix(home + "/Library"),
                  !path.hasPrefix(home + "/Documents/Codex")
            else { continue }
            guard seen.insert(path).inserted else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            result.append(URL(fileURLWithPath: path))
        }
        return result
    }

    /// 种子(可能是主仓、worktree 或其子目录)→ 主仓路径。
    static func mainRepo(of seed: URL) -> URL? {
        guard let output = runGit(["-C", seed.path, "rev-parse", "--git-common-dir"])?
            .trimmingCharacters(in: .whitespacesAndNewlines), !output.isEmpty
        else { return nil }
        let commonDir = output.hasPrefix("/")
            ? output
            : seed.appendingPathComponent(output).standardizedFileURL.path
        guard commonDir.hasSuffix("/.git") else { return nil }
        return URL(fileURLWithPath: String(commonDir.dropLast("/.git".count)))
    }

    /// 解析 `git worktree list --porcelain`,返回派生 worktree 路径(跳过第一块 = 主检出)。
    static func parseWorktreeList(_ porcelain: String) -> [String] {
        var paths: [String] = []
        for line in porcelain.split(separator: "\n") where line.hasPrefix("worktree ") {
            paths.append(String(line.dropFirst("worktree ".count)))
        }
        return Array(paths.dropFirst())
    }

    /// 解析 `git status --porcelain=v2 --branch`:一次调用同时拿到分支名(或游离时的短
    /// SHA)和未提交文件数,省掉 rev-parse ×2。纯函数,可测。
    static func parseStatusV2(_ output: String) -> (branch: String?, dirtyFiles: Int) {
        let hexDigits = CharacterSet(charactersIn: "0123456789abcdef")
        var head: String?
        var oid: String?
        var dirty = 0
        for line in output.split(separator: "\n") {
            if line.hasPrefix("# branch.head ") {
                head = String(line.dropFirst("# branch.head ".count))
            } else if line.hasPrefix("# branch.oid ") {
                oid = String(line.dropFirst("# branch.oid ".count))
            } else if !line.hasPrefix("#") {
                dirty += 1
            }
        }
        // 游离检出返回 nil:短 SHA 对「删不删」这个决定没有任何帮助,
        // UI 那边显示「无分支」更能说明问题——正是没有分支拴着才有丢失风险。
        _ = (oid, hexDigits)
        if let head, head != "(detached)" { return (head, dirty) }
        return (nil, dirty)
    }

    /// 单个 worktree 的 git 状态(不含尺寸——尺寸走 DirectorySizer 的批量任务池)。
    /// hasRemote 由调用方按主仓算好一次:同一个仓的所有 worktree 共享 config,
    /// 逐个 `git remote` 是白花子进程。请在后台线程调用。
    static func collectState(path: URL)
        -> (branch: String?, dirtyFiles: Int, orphanCommits: Int) {
        let status = runGit(["-C", path.path, "status", "--porcelain=v2", "--branch"])
            .map(parseStatusV2) ?? (branch: nil, dirtyFiles: 0)

        // 「删了就没人引用」的提交数:HEAD 上既不在任何分支、也不在任何远端上的。
        // 不看上游设置,也不区分有没有远端——挂在分支上就是安全的,因为
        // git worktree remove 不动分支。
        let orphans = runGit(
            ["-C", path.path, "rev-list", "--count", "HEAD", "--not", "--branches", "--remotes"])
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0

        return (status.branch, status.dirtyFiles, orphans)
    }

    /// 待采集的 worktree:路径 + 它的主仓。
    private struct Candidate {
        let path: String
        let parent: String
    }

    /// 全量发现,尺寸算完才返回。测试与一次性调用用这个。
    public static func discoverAll() -> [WorktreeInfo] {
        var result: [WorktreeInfo] = []
        discover { result = $0 }
        return result
    }

    /// 流式发现:先把 git 状态齐了的清单交出去(几百毫秒),再随着每个 worktree
    /// 的尺寸算完陆续回调更新后的整份清单。请在后台线程调用。
    ///
    /// 每一步都是「一批彼此独立的 git 子进程 / 目录遍历」,所以整条链路走 ParallelMap:
    /// 上百个会话种子和几十万文件的尺寸统计串行跑要几十秒。
    public static func discover(onUpdate: @escaping ([WorktreeInfo]) -> Void) {
        let fileManager = FileManager.default

        var candidates: [Candidate] = []
        var seen = Set<String>()
        var listedRepos = Set<String>()

        /// 把一批主仓登记的派生 worktree 收进来(跳过已收过的仓和路径)。
        func harvest(_ repoPaths: [String]) {
            let fresh = repoPaths.filter { listedRepos.insert($0).inserted }
            guard !fresh.isEmpty else { return }
            let listings = ParallelMap.run(fresh) {
                runGit(["-C", $0, "worktree", "list", "--porcelain"])
            }
            for (index, porcelain) in listings.enumerated() {
                guard let porcelain else { continue }
                for wtPath in parseWorktreeList(porcelain)
                where fileManager.fileExists(atPath: wtPath) && seen.insert(wtPath).inserted {
                    candidates.append(Candidate(path: wtPath, parent: fresh[index]))
                }
            }
        }

        // 1) 会话种子 → 主仓(种子有上百个,但去重后通常只剩几个仓)
        let seeds = filteredSeeds(sessionSeeds())
        let repos = Set(ParallelMap.run(seeds) { mainRepo(of: $0)?.path }.compactMap { $0 })

        // 2) 每个主仓登记的全部派生 worktree(无论散落在哪)
        harvest(Array(repos))

        // 3) ~/.codex/worktrees 目录兜底(覆盖会话没记录、甚至主仓已删的孤儿)
        var orphanParents: [String] = []
        if let hashDirs = try? fileManager.contentsOfDirectory(
            at: CodexWorktreeLister.home, includingPropertiesForKeys: nil) {
            for hashDir in hashDirs {
                guard let entries = try? fileManager.contentsOfDirectory(
                    at: hashDir, includingPropertiesForKeys: nil) else { continue }
                for entry in entries where !seen.contains(entry.path) {
                    let gitFile = entry.appendingPathComponent(".git")
                    guard let content = try? String(contentsOf: gitFile, encoding: .utf8),
                          let parent = CodexWorktreeLister.parentRepo(fromGitFile: content)
                    else { continue }
                    seen.insert(entry.path)
                    candidates.append(Candidate(path: entry.path, parent: parent.path))
                    orphanParents.append(parent.path)
                }
            }
        }

        // 4) 顺藤摸瓜:兜底反查出来的主仓,它的其他 worktree 同样该被发现——
        //    否则一个仓只要没被任何 agent 会话记录过,就只能看见落在 ~/.codex 下的那些
        harvest(orphanParents.filter { fileManager.fileExists(atPath: $0) })

        // 5) 远端探测按主仓做一次
        let parents = Array(Set(candidates.map(\.parent)))
        let hasRemoteFlags = ParallelMap.run(parents) { repo in
            !(runGit(["-C", repo, "remote"]) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let remoteByRepo = Dictionary(uniqueKeysWithValues: zip(parents, hasRemoteFlags))

        // 6) git 状态(子进程为主)和递归尺寸(全流程的大头)分开跑:
        //    尺寸交给 DirectorySizer 的批量接口,让所有 worktree 共用一个任务池,
        //    否则最大的那个会独自拖住整轮
        let paths = candidates.map { URL(fileURLWithPath: $0.path) }
        let states = ParallelMap.run(candidates) { candidate in
            collectState(path: URL(fileURLWithPath: candidate.path))
        }

        var infos = (0..<candidates.count).map { index in
            WorktreeInfo(
                path: paths[index],
                repoName: paths[index].lastPathComponent,
                parentRepo: URL(fileURLWithPath: candidates[index].parent),
                branch: states[index].branch,
                size: nil,
                lastModified: nil,
                dirtyFiles: states[index].dirtyFiles,
                orphanCommits: states[index].orphanCommits,
                hasRemote: remoteByRepo[candidates[index].parent] ?? false)
        }
        // 7) 判断「删哪个」要的信息到这里就全齐了,先交出去
        onUpdate(sortedForDisplay(infos))

        // 8) 尺寸是全流程的大头(几十万文件),算完一个报一个
        _ = DirectorySizer.stats(of: paths) { index, stats in
            infos[index] = infos[index].withSize(stats.bytes, modified: stats.newestModification)
            onUpdate(sortedForDisplay(infos))
        }
    }

    /// 已知大小的排前面(降序),还没算出来的按发现顺序垫后——
    /// 否则尺寸陆续到位时整张列表会不停重排,看着像在抽搐。
    private static func sortedForDisplay(_ infos: [WorktreeInfo]) -> [WorktreeInfo] {
        infos.enumerated().sorted { left, right in
            switch (left.element.size, right.element.size) {
            case let (l?, r?): return l > r
            case (nil, _?): return false
            case (_?, nil): return true
            case (nil, nil): return left.offset < right.offset
            }
        }.map(\.element)
    }
}

public enum CodexWorktreeLister {
    public static var home: URL {
        URL(fileURLWithPath: ("~/.codex/worktrees" as NSString).expandingTildeInPath)
    }

    /// 解析 worktree 的 .git 文件("gitdir: /主仓/.git/worktrees/<名>")→ 主仓路径。
    static func parentRepo(fromGitFile content: String) -> URL? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("gitdir:") else { return nil }
        let gitdir = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        guard let range = gitdir.range(of: "/.git/worktrees/") else { return nil }
        return URL(fileURLWithPath: String(gitdir[..<range.lowerBound]))
    }

    /// 用 git 语义删除:主仓登记项同步清理,不留幽灵 worktree。
    /// 有风险的 worktree 需调用方显式传 force(UI 已二次确认)。
    public static func remove(_ info: WorktreeInfo, force: Bool) -> Bool {
        var arguments = ["-C", info.parentRepo.path, "worktree", "remove"]
        if force { arguments.append("--force") }
        arguments.append(info.path.path)
        guard runGit(arguments) != nil else { return false }
        return !FileManager.default.fileExists(atPath: info.path.path)
    }
}
