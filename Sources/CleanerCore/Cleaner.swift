import Foundation

public enum CleanMethod: String, Sendable {
    /// 移到废纸篓,可反悔;但空间要等清空废纸篓才真正释放。
    case trash
    /// 直接删除,立即释放空间。
    case delete
}

public struct CleanResult: Sendable {
    public struct Failure: Sendable {
        public let url: URL
        public let message: String
    }

    public var removed: [URL] = []
    public var failures: [Failure] = []
    public var freedBytes: Int64 = 0

    public init() {}
}

public enum Cleaner {
    @discardableResult
    public static func clean(entries: [ScanEntry],
                             method: CleanMethod = .trash,
                             dryRun: Bool = false,
                             fileManager: FileManager = .default) -> CleanResult {
        var result = CleanResult()
        for entry in entries {
            if dryRun {
                result.removed.append(entry.url)
                result.freedBytes += entry.size
                continue
            }
            do {
                switch method {
                case .trash:
                    try fileManager.trashItem(at: entry.url, resultingItemURL: nil)
                case .delete:
                    try fileManager.removeItem(at: entry.url)
                }
                result.removed.append(entry.url)
                result.freedBytes += entry.size
            } catch {
                result.failures.append(.init(url: entry.url, message: error.localizedDescription))
            }
        }
        return result
    }
}
