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

private func runGit(_ arguments: [String]) -> String? {
    guard let binary = CommandRunner.findBinary(["/usr/bin/git", "/opt/homebrew/bin/git"])
    else { return nil }
    return CommandRunner.run(binary: binary, arguments: arguments, timeout: 30)
}

/// 全量 worktree 发现:
/// Codex 会话库的 cwd → 主仓集合 → `git worktree list` 登记的全部派生 worktree
/// (无论散落在哪);再用 ~/.codex/worktrees 目录兜底主仓已删的孤儿。
public enum WorktreeDiscovery {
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

    /// 采集单个 worktree 的状态与大小。请在后台线程调用。
    static func collectInfo(path: URL, parent: URL) -> WorktreeInfo {
        var branch = runGit(["-C", path.path, "rev-parse", "--abbrev-ref", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if branch == "HEAD" {
            // 游离检出:显示短 SHA 比字面 "HEAD" 有用得多
            let sha = runGit(["-C", path.path, "rev-parse", "--short", "HEAD"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            branch = sha.map { "分离 " + $0 }
        }

        let dirty = runGit(["-C", path.path, "status", "--porcelain"])
            .map { $0.split(separator: "\n").count } ?? 0

        // 未推送 = HEAD 上不存在于任何远端分支的提交数(不依赖上游设置,
        // 游离 HEAD 也能判);仓库没有远端时无从对照 → nil。
        let hasRemote = !(runGit(["-C", path.path, "remote"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let unpushed: Int? = hasRemote
            ? runGit(["-C", path.path, "rev-list", "--count", "HEAD", "--not", "--remotes"])
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            : nil

        return WorktreeInfo(
            path: path,
            repoName: path.lastPathComponent,
            parentRepo: parent,
            branch: branch,
            size: DirectorySizer.size(of: path),
            dirtyFiles: dirty,
            unpushedCommits: unpushed)
    }

    /// 全量发现。请在后台线程调用。
    public static func discoverAll() -> [WorktreeInfo] {
        let fileManager = FileManager.default
        var byPath: [String: WorktreeInfo] = [:]

        // 1) 会话库种子 → 主仓 → 登记的全部派生 worktree
        var repos = Set<String>()
        for seed in filteredSeeds(codexSessionSeeds()) {
            if let repo = mainRepo(of: seed) { repos.insert(repo.path) }
        }
        for repoPath in repos {
            guard let porcelain = runGit(["-C", repoPath, "worktree", "list", "--porcelain"])
            else { continue }
            for wtPath in parseWorktreeList(porcelain)
            where fileManager.fileExists(atPath: wtPath) && byPath[wtPath] == nil {
                byPath[wtPath] = collectInfo(
                    path: URL(fileURLWithPath: wtPath),
                    parent: URL(fileURLWithPath: repoPath))
            }
        }

        // 2) ~/.codex/worktrees 目录兜底(覆盖会话库没记录、甚至主仓已删的孤儿)
        if let hashDirs = try? fileManager.contentsOfDirectory(
            at: CodexWorktreeLister.home, includingPropertiesForKeys: nil) {
            for hashDir in hashDirs {
                guard let entries = try? fileManager.contentsOfDirectory(
                    at: hashDir, includingPropertiesForKeys: nil) else { continue }
                for entry in entries where byPath[entry.path] == nil {
                    let gitFile = entry.appendingPathComponent(".git")
                    guard let content = try? String(contentsOf: gitFile, encoding: .utf8),
                          let parent = CodexWorktreeLister.parentRepo(fromGitFile: content)
                    else { continue }
                    byPath[entry.path] = collectInfo(path: entry, parent: parent)
                }
            }
        }

        return byPath.values.sorted { $0.size > $1.size }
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
