import Foundation
import CleanerCore

/// 底部那条操作反馈。
///
/// 存事件 + 参数而不是拼好的字符串:切换语言时整棵视图树重建、文案现取现拼,
/// 存成品串的话这一条会一直停在操作发生时的语言,直到下次操作才更新。
enum ActionSummary: Equatable {
    case cleaned(bytes: Int64, toTrash: Bool, failures: Int)
    case worktreeRemoved(name: String, bytes: Int64)
    case worktreeRemoveFailed(name: String)
    case maintenanceRan(command: String)
    case maintenanceFailed(command: String)
    case dockerItemDeleted(name: String, bytes: Int64)
    case dockerItemDeleteFailed(name: String)
    case simulatorDeleted(name: String, bytes: Int64)
    case simulatorDeleteFailed(name: String)
    case ollamaModelDeleted(name: String, bytes: Int64)
    case ollamaModelDeleteFailed(name: String)
    case claudeSessionsDeleteFailed(name: String)
    case dockerPruned(target: DockerPruneTarget, freed: String)
    case dockerPruneFailed(target: DockerPruneTarget)

    var text: String {
        switch self {
        case .cleaned(let bytes, let toTrash, let failures):
            var text = L("已清理 \(Formatting.bytes(bytes))")
            if toTrash { text += L(",清空废纸篓后释放") }
            if failures > 0 { text += L(",\(failures) 项失败") }
            return text
        case .worktreeRemoved(let name, let bytes):
            return L("已删除 worktree \(name),释放 \(Formatting.bytes(bytes))")
        case .worktreeRemoveFailed(let name):
            return L("删除 \(name) 失败(git worktree remove 报错)")
        case .maintenanceRan(let command):
            return L("已执行 \(command)")
        case .maintenanceFailed(let command):
            return L("\(command) 执行失败(命令不存在或报错)")
        case .dockerItemDeleted(let name, let bytes):
            return L("已删除 \(name),释放 \(Formatting.bytes(bytes))")
        case .dockerItemDeleteFailed(let name):
            return L("删除 \(name) 失败(可能正在使用)")
        case .simulatorDeleted(let name, let bytes):
            return L("已删除模拟器 \(name),释放 \(Formatting.bytes(bytes))")
        case .simulatorDeleteFailed(let name):
            return L("删除 \(name) 失败(可能正在运行,请先关闭模拟器)")
        case .ollamaModelDeleted(let name, let bytes):
            return L("已删除模型 \(name),释放 \(Formatting.bytes(bytes))")
        case .ollamaModelDeleteFailed(let name):
            return L("删除 \(name) 失败:Ollama 未在运行或找不到 CLI")
        case .claudeSessionsDeleteFailed(let name):
            return L("清理 \(name) 的会话记录失败(部分文件可能被占用)")
        case .dockerPruned(let target, let freed):
            return L("Docker \(target.title)已清理,释放 \(freed)")
        case .dockerPruneFailed(let target):
            return L("清理\(target.title)失败:daemon 未运行或命令出错")
        }
    }
}
