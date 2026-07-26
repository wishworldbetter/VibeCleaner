import Foundation

/// 同步执行外部命令,返回 stdout;失败/超时/非零退出返回 nil。请在后台线程调用。
enum CommandRunner {
    static func run(binary: String, arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        let stdout = Pipe()
        process.standardOutput = stdout
        // stderr 丢弃而非建管道:无人读的 Pipe 在子进程写满 64KB 缓冲后会死锁,
        // 导致命令本已完成却卡到看门狗超时、被误判为失败
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        // 超时看门狗:terminate 会关闭管道,使 readToEnd 返回
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        let data = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        watchdog.cancel()

        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 从候选路径里找第一个可执行文件。
    static func findBinary(_ candidates: [String]) -> String? {
        candidates
            .map { ($0 as NSString).expandingTildeInPath }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
