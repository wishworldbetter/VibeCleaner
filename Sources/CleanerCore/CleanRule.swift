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
        case worktrees = "wt"
        case system = "sys"
    }

    /// 稳定 id,如 "xcode.derived-data"。
    public let id: String
    public let name: String
    public let category: Category
    /// 支持 `~` 和 shell 风格通配符(fnmatch)。模式以 `/*` 结尾表示
    /// 清理目录下的子项(保留目录本身),否则清理整个目录。
    public let paths: [String]
    public let safety: SafetyLevel
    public let note: String
    /// 只统计独占文件(硬链接数 > 1 的不计)。适用于 pnpm store 这类
    /// 与项目硬链接共享 inode 的目录:删除时只有独占部分真正释放磁盘。
    public let exclusiveSizeOnly: Bool

    public init(id: String, name: String, category: Category,
                paths: [String], safety: SafetyLevel, note: String,
                exclusiveSizeOnly: Bool = false) {
        self.id = id
        self.name = name
        self.category = category
        self.paths = paths
        self.safety = safety
        self.note = note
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
        case .xcode: "Xcode 与模拟器"
        case .packageManager: "包管理器缓存"
        case .tool: "容器与虚拟机"
        case .runtimeDownloads: "浏览器与运行时下载"
        case .worktrees: "Worktrees"
        case .system: "系统与下载"
        }
    }
}

public extension SafetyLevel {
    var displayName: String {
        switch self {
        case .safe: "安全"
        case .caution: "谨慎"
        case .reportOnly: "仅报告"
        }
    }
}
