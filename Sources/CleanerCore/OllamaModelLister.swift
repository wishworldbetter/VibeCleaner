import Foundation

/// 解析 Ollama 的 manifests,把已安装模型逐个列出。
/// manifest 路径形如 models/manifests/<registry>/<namespace>/<模型>/<tag>,
/// 内容为 JSON,layers[].size 即各权重分层的字节数。
public enum OllamaModelLister {
    public static func entries(
        modelsDir: URL = URL(fileURLWithPath: ("~/.ollama/models" as NSString).expandingTildeInPath)
    ) -> [ScanEntry]? {
        let manifests = modelsDir.appendingPathComponent("manifests")
        guard let enumerator = FileManager.default.enumerator(
            at: manifests,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else { return nil }

        var result: [ScanEntry] = []
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: url),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            var size: Int64 = 0
            if let layers = manifest["layers"] as? [[String: Any]] {
                for layer in layers {
                    size += (layer["size"] as? NSNumber)?.int64Value ?? 0
                }
            }
            if let config = manifest["config"] as? [String: Any] {
                size += (config["size"] as? NSNumber)?.int64Value ?? 0
            }
            guard size > 0 else { continue }
            result.append(ScanEntry(url: url, size: size))
        }

        guard !result.isEmpty else { return nil }
        return result.sorted { $0.size > $1.size }
    }
}

/// App 内执行 `xcrun simctl delete <UDID>` 删除单台模拟器(官方方式,安全)。
public enum SimulatorDeviceRemover {
    /// 设备目录名即 UDID;非 UUID 形状返回 nil。
    public static func udid(for url: URL) -> String? {
        let name = url.lastPathComponent
        return UUID(uuidString: name) != nil ? name : nil
    }

    public static func remove(udid: String) -> Bool {
        CommandRunner.run(
            binary: "/usr/bin/xcrun",
            arguments: ["simctl", "delete", udid],
            timeout: 120) != nil
    }
}

/// App 内执行 `ollama rm <model>` 删除单个模型。
public enum OllamaModelRemover {
    /// 从 manifest 路径推出模型名:…/manifests/<registry>/<ns>/<模型>/<tag> → "模型:tag"。
    public static func modelName(for url: URL) -> String? {
        guard url.path.contains("/manifests/") else { return nil }
        return "\(url.deletingLastPathComponent().lastPathComponent):\(url.lastPathComponent)"
    }

    public static func remove(model: String) -> Bool {
        guard let binary = CommandRunner.findBinary([
            "/usr/local/bin/ollama",
            "/opt/homebrew/bin/ollama",
            "/Applications/Ollama.app/Contents/Resources/ollama",
        ]) else { return false }
        return CommandRunner.run(binary: binary, arguments: ["rm", model], timeout: 60) != nil
    }
}
