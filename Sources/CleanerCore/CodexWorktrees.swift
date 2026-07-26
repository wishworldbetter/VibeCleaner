import Foundation

/// 一个 Codex 派生的 git worktree 及其安全状态。
/// 判据全部来自 worktree 本地的 git 状态,不依赖会话库的时间戳。
public struct WorktreeInfo: Identifiable, Sendable {
    public let path: URL
    public let repoName: String
    /// 主仓路径(从 .git 文件的 gitdir 反解)。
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

    /// 枚举 ~/.codex/worktrees/<hash>/<仓名>,逐个采集 git 状态。请在后台线程调用。
    public static func list() -> [WorktreeInfo] {
        let fileManager = FileManager.default
        guard let hashDirs = try? fileManager.contentsOfDirectory(
            at: home, includingPropertiesForKeys: nil) else { return [] }

        var result: [WorktreeInfo] = []
        for hashDir in hashDirs {
            guard let repos = try? fileManager.contentsOfDirectory(
                at: hashDir, includingPropertiesForKeys: nil) else { continue }
            for repo in repos {
                let gitFile = repo.appendingPathComponent(".git")
                guard let content = try? String(contentsOf: gitFile, encoding: .utf8),
                      let parent = parentRepo(fromGitFile: content) else { continue }

                let branch = git(["-C", repo.path, "rev-parse", "--abbrev-ref", "HEAD"])?
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                let dirty = git(["-C", repo.path, "status", "--porcelain"])
                    .map { $0.split(separator: "\n").count } ?? 0

                let unpushed = git(["-C", repo.path,
                                    "rev-list", "--count", "@{upstream}..HEAD"])
                    .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }

                result.append(WorktreeInfo(
                    path: repo,
                    repoName: repo.lastPathComponent,
                    parentRepo: parent,
                    branch: branch,
                    size: DirectorySizer.size(of: repo),
                    dirtyFiles: dirty,
                    unpushedCommits: unpushed))
            }
        }
        return result.sorted { $0.size > $1.size }
    }

    /// 用 git 语义删除:主仓登记项同步清理,不留幽灵 worktree。
    /// 有风险的 worktree 需调用方显式传 force(UI 已二次确认)。
    public static func remove(_ info: WorktreeInfo, force: Bool) -> Bool {
        var arguments = ["-C", info.parentRepo.path, "worktree", "remove"]
        if force { arguments.append("--force") }
        arguments.append(info.path.path)
        guard git(arguments) != nil else { return false }
        return !FileManager.default.fileExists(atPath: info.path.path)
    }

    private static func git(_ arguments: [String]) -> String? {
        guard let binary = CommandRunner.findBinary(["/usr/bin/git", "/opt/homebrew/bin/git"])
        else { return nil }
        return CommandRunner.run(binary: binary, arguments: arguments, timeout: 30)
    }
}
