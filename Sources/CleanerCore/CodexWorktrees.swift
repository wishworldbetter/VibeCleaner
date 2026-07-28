import Foundation

/// 一个 git worktree 及其安全状态。
/// 判据全部来自 worktree 本地的 git 状态,不依赖会话库的时间戳。
public struct WorktreeInfo: Identifiable, Sendable {
    public let path: URL
    public let repoName: String
    /// 主仓路径。
    public let parentRepo: URL
    public let branch: String?
    public let size: Int64
    /// 未提交改动的文件数。
    public let dirtyFiles: Int
    /// 领先上游的未推送提交数;nil = 无上游分支(无法判断,按有风险对待)。
    public let unpushedCommits: Int?

    public var id: String { path.path }

    /// 删除是否有丢失工作的风险。
    public var isRisky: Bool {
        dirtyFiles > 0 || (unpushedCommits ?? 1) > 0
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
        if let head, head != "(detached)" { return (head, dirty) }
        // 游离检出:显示短 SHA 比字面 "HEAD" 有用得多;无提交的空仓 oid 是 "(initial)"
        if let oid, oid.count >= 7,
           oid.unicodeScalars.allSatisfy(hexDigits.contains) {
            return ("分离 " + String(oid.prefix(7)), dirty)
        }
        return (nil, dirty)
    }

    /// 单个 worktree 的 git 状态(不含尺寸——尺寸走 DirectorySizer 的批量任务池)。
    /// hasRemote 由调用方按主仓算好一次:同一个仓的所有 worktree 共享 config,
    /// 逐个 `git remote` 是白花子进程。请在后台线程调用。
    static func collectState(path: URL, hasRemote: Bool)
        -> (branch: String?, dirtyFiles: Int, unpushedCommits: Int?) {
        let status = runGit(["-C", path.path, "status", "--porcelain=v2", "--branch"])
            .map(parseStatusV2) ?? (branch: nil, dirtyFiles: 0)

        // 未推送 = HEAD 上不存在于任何远端分支的提交数(不依赖上游设置,
        // 游离 HEAD 也能判);仓库没有远端时无从对照 → nil。
        let unpushed: Int? = hasRemote
            ? runGit(["-C", path.path, "rev-list", "--count", "HEAD", "--not", "--remotes"])
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            : nil

        return (status.branch, status.dirtyFiles, unpushed)
    }

    /// 待采集的 worktree:路径 + 它的主仓。
    private struct Candidate {
        let path: String
        let parent: String
    }

    /// 全量发现。请在后台线程调用。
    /// 每一步都是「一批彼此独立的 git 子进程 / 目录遍历」,所以整条链路走 ParallelMap:
    /// 上百个会话种子和几十万文件的尺寸统计串行跑要几十秒。
    public static func discoverAll() -> [WorktreeInfo] {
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
            collectState(
                path: URL(fileURLWithPath: candidate.path),
                hasRemote: remoteByRepo[candidate.parent] ?? false)
        }
        let sizes = DirectorySizer.sizes(of: paths)

        return (0..<candidates.count).map { index in
            WorktreeInfo(
                path: paths[index],
                repoName: paths[index].lastPathComponent,
                parentRepo: URL(fileURLWithPath: candidates[index].parent),
                branch: states[index].branch,
                size: sizes[index],
                dirtyFiles: states[index].dirtyFiles,
                unpushedCommits: states[index].unpushedCommits)
        }
        .sorted { $0.size > $1.size }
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
