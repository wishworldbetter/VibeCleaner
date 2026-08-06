import Foundation

/// 启动卷的容量与可用空间。
///
/// 「可用」取 `volumeAvailableCapacityForImportantUsage`——访达显示的就是这个口径。
/// APFS 上同一块盘能报出三个数(实测本机:裸 statfs 42.78 GB、ForImportantUsage
/// 51.58 GB、ForOpportunistic 35.10 GB),差的是「可清除空间」(系统缓存、快照等,
/// 空间不够时 macOS 会自动腾)。跟访达对齐,用户才不会觉得两边在打架。
public struct DiskSpace: Sendable, Equatable {
    public let volumeName: String
    public let total: Int64
    public let available: Int64

    public var used: Int64 { max(0, total - available) }

    public init(volumeName: String, total: Int64, available: Int64) {
        self.volumeName = volumeName
        self.total = total
        self.available = available
    }

    /// 家目录所在的卷(macOS 上就是数据卷)。
    public static func current(
        for url: URL = URL(fileURLWithPath: NSHomeDirectory())
    ) -> DiskSpace? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0,
              let available = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DiskSpace(
            volumeName: values.volumeName ?? L("启动磁盘"),
            total: Int64(total),
            available: min(Int64(available), Int64(total)))
    }
}
