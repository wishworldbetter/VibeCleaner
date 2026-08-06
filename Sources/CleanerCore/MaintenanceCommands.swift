import Foundation

/// 某些工具有官方维护命令,比逐目录删除更精细/更安全。
/// 通过登录 shell 执行以复用用户的 PATH(pnpm/brew 等安装位置千差万别)。
public struct MaintenanceCommand: Identifiable, Sendable {
    /// 对应的规则 id。
    public let id: String
    /// 展示与执行的命令原文。
    public let command: String
    public let detail: String
}

public enum MaintenanceCommands {
    private static let registry: [String: MaintenanceCommand] = [
        "pm.pnpm": MaintenanceCommand(
            id: "pm.pnpm",
            command: "pnpm store prune",
            detail: L("删除 store 中不再被任何项目引用的包(官方推荐,只作用于现用版本)")),
        "pm.homebrew": MaintenanceCommand(
            id: "pm.homebrew",
            command: "brew cleanup --prune=all",
            detail: L("清理所有旧版本安装包与过期下载")),
        "pm.go-build": MaintenanceCommand(
            id: "pm.go-build",
            command: "go clean -cache",
            detail: L("官方方式清空 Go 构建缓存")),
        "xcode.simulator-devices": MaintenanceCommand(
            id: "xcode.simulator-devices",
            command: "xcrun simctl delete unavailable",
            detail: L("删除已失效/系统版本过时的模拟器设备,现役模拟器不受影响")),
    ]

    public static func command(for ruleID: String) -> MaintenanceCommand? {
        registry[ruleID]
    }

    /// 同步执行,请在后台线程调用。
    public static func run(_ command: MaintenanceCommand) -> Bool {
        CommandRunner.run(
            binary: "/bin/zsh",
            arguments: ["-l", "-c", command.command],
            timeout: 600) != nil
    }
}
