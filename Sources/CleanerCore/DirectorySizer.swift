import Foundation

/// 递归统计文件/目录的磁盘占用(分配大小,与 Finder 一致口径)。
public enum DirectorySizer {
    /// exclusiveOnly:跳过硬链接数 > 1 的文件(它们与目录外共享 inode,
    /// 删除本目录并不会释放这些字节)。
    public static func size(of url: URL, exclusiveOnly: Bool = false,
                            fileManager: FileManager = .default) -> Int64 {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }

        let keys: Set<URLResourceKey> = [
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey, .linkCountKey,
        ]
        if !isDirectory.boolValue {
            let values = try? url.resourceValues(forKeys: keys)
            if exclusiveOnly, (values?.linkCount ?? 1) > 1 { return 0 }
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }

        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            guard let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            if exclusiveOnly, (values.linkCount ?? 1) > 1 { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}
