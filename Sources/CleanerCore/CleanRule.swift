import Foundation

/// 一条可清理目标的定义:一组路径模式 + 安全等级 + 说明。
public struct CleanRule: Identifiable, Hashable, Sendable, Codable {
    public enum Category: String, CaseIterable, Sendable, Codable {
        case xcode
        case packageManager = "pm"
        case tool
        /// 自动化框架下载的浏览器内核与 Electron 运行时。从「容器与工具」里拆出来:
        /// 它们是下载来的、删了自动重来,和 OrbStack/Ollama 那种「你的数据」不是一类。
        case runtimeDownloads = "rt"
        /// 代码与 AI 编码工具的产物:git worktree、agent 会话记录。
        /// rawValue 保持 "wt" 不动:它是持久化标识,改了会破坏已存数据。
        case code = "wt"
        case system = "sys"
    }

    /// 稳定 id,如 "xcode.derived-data"。
    public let id: String
    /// 中文原文,同时也是本地化 key。存 key 而不是存译文:`BuiltinRules.all`
    /// 是 static let,只求值一次,存译文的话切换语言后规则名不会变。
    public let nameKey: String
    public let noteKey: String
    public var name: String { L(nameKey) }
    public var note: String { L(noteKey) }
    public let category: Category
    /// 支持 `~` 和 shell 风格通配符(fnmatch)。模式以 `/*` 结尾表示
    /// 清理目录下的子项(保留目录本身),否则清理整个目录。
    public let paths: [String]
    public let safety: SafetyLevel
    /// 只统计独占文件(硬链接数 > 1 的不计)。适用于 pnpm store 这类
    /// 与项目硬链接共享 inode 的目录:删除时只有独占部分真正释放磁盘。
    public let exclusiveSizeOnly: Bool

    public init(id: String, name: String, category: Category,
                paths: [String], safety: SafetyLevel, note: String,
                exclusiveSizeOnly: Bool = false) {
        self.id = id
        self.nameKey = name
        self.category = category
        self.paths = paths
        self.safety = safety
        self.noteKey = note
        self.exclusiveSizeOnly = exclusiveSizeOnly
    }
}

public enum SafetyLevel: String, Sendable, Codable {
    /// 删除后工具会自动再生,没有副作用(重新编译/重新下载)。
    case safe
    /// 可删,但重建代价高或有边缘影响(如 Archives 里的 dSYM)。
    case caution
    /// 只统计大小、不直接删除,应使用工具自带命令清理。
    case reportOnly = "report-only"
}

public extension CleanRule.Category {
    var displayName: String {
        switch self {
        case .xcode: L("Xcode 与模拟器")
        case .packageManager: L("包管理器缓存")
        case .tool: L("容器与虚拟机")
        case .runtimeDownloads: L("浏览器与运行时下载")
        case .code: "Code & Worktrees"
        case .system: L("系统与下载")
        }
    }
}

public extension SafetyLevel {
    var displayName: String {
        switch self {
        case .safe: L("安全")
        case .caution: L("谨慎")
        case .reportOnly: L("仅报告")
        }
    }
}
