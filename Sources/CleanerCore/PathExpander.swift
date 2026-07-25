import Foundation
import Darwin

/// 把带 `~` 和通配符的路径模式展开为实际存在的文件/目录列表。
public enum PathExpander {
    public static func expand(_ pattern: String, fileManager: FileManager = .default) -> [URL] {
        let full = (pattern as NSString).expandingTildeInPath
        let components = full.split(separator: "/").map(String.init)
        var current = [URL(fileURLWithPath: "/")]

        for component in components {
            if component.contains("*") || component.contains("?") || component.contains("[") {
                var next: [URL] = []
                for base in current {
                    guard let children = try? fileManager.contentsOfDirectory(
                        at: base, includingPropertiesForKeys: nil) else { continue }
                    // FNM_PERIOD:与 shell 一致,通配符不匹配点文件(.DS_Store 等)
                    for child in children where fnmatch(component, child.lastPathComponent, FNM_PERIOD) == 0 {
                        next.append(child)
                    }
                }
                current = next
            } else {
                current = current.map { $0.appendingPathComponent(component) }
            }
            if current.isEmpty { return [] }
        }
        return current.filter { fileManager.fileExists(atPath: $0.path) }
    }
}
