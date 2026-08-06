import XCTest
@testable import CleanerCore

final class CleanerCoreTests: XCTestCase {
    var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vibecleaner-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int = 1024) throws -> URL {
        let url = tempDir.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: bytes).write(to: url)
        return url
    }

    // MARK: - BuiltinRules

    func testRuleIDsAreUnique() {
        let ids = BuiltinRules.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testAllIncludesEveryCategory() {
        // 防回归:all 必须拼上每个分类的规则数组(曾漏接 system)
        let categories = Set(BuiltinRules.all.map(\.category))
        XCTAssertEqual(categories, Set(CleanRule.Category.allCases))
    }

    func testRulePathsUseKnownPrefixes() {
        for rule in BuiltinRules.all {
            for path in rule.paths {
                XCTAssertTrue(
                    path.hasPrefix("~/") || path.hasPrefix("$TMPDIR") || path.hasPrefix("$DARWIN_CACHE"),
                    "\(rule.id) 的路径前缀未知: \(path)")
            }
        }
    }

    func testTmpDirTokenResolution() {
        let resolved = PathExpander.resolve("$TMPDIR/*")
        XCTAssertTrue(resolved.contains("/T/"), resolved)
        XCTAssertFalse(resolved.contains("$TMPDIR"))
        let cache = PathExpander.resolve("$DARWIN_CACHE/*")
        XCTAssertTrue(cache.hasSuffix("/C/*"), cache)
    }

    // MARK: - WorktreeDiscovery

    func testWorktreeListPorcelainParsing() {
        let porcelain = """
        worktree /Users/x/repo/seedex
        HEAD abc123
        branch refs/heads/main

        worktree /Users/x/.codex/worktrees/4997/seedex
        HEAD def456
        branch refs/heads/fix

        worktree /tmp/other-wt
        HEAD 789
        detached
        """
        let linked = WorktreeDiscovery.parseWorktreeList(porcelain)
        // 第一块是主检出,应跳过
        XCTAssertEqual(linked, ["/Users/x/.codex/worktrees/4997/seedex", "/tmp/other-wt"])
    }

    func testSeedFiltering() {
        // 正例用 /Applications:真实存在、且不落在任何黑名单前缀下
        let home = "/Users/fake"
        let seeds = WorktreeDiscovery.filteredSeeds([
            "/", home, "/private/tmp", "/tmp/x", "/var/folders/ab/cd",
            home + "/.codex/worktrees/x", home + "/Documents/Codex/2026/x",
            home + "/Library/Caches/x",
            "/Applications", "/Applications",   // 重复应去重
            "/nonexistent/path",
        ], home: home)
        XCTAssertEqual(seeds.map(\.path), ["/Applications"])
    }

    func testStatusV2ParsingOnBranch() {
        let status = WorktreeDiscovery.parseStatusV2("""
        # branch.oid 9419b09aa1c2d3e4f5061728394a5b6c7d8e9f01
        # branch.head feat/avoid-passive-runtime-wake
        # branch.upstream origin/feat/avoid-passive-runtime-wake
        # branch.ab +2 -0
        1 .M N... 100644 100644 100644 aaa bbb src/main.swift
        ? untracked.txt
        """)
        XCTAssertEqual(status.branch, "feat/avoid-passive-runtime-wake")
        XCTAssertEqual(status.dirtyFiles, 2)   // 已跟踪的改动 + 未跟踪文件都算
    }

    func testStatusV2ParsingDetached() {
        // 游离检出没有分支名。短 SHA 对「删不删」没帮助,所以不返回,
        // UI 显示「无分支」——正是没分支拴着才有丢失风险。
        let status = WorktreeDiscovery.parseStatusV2("""
        # branch.oid 9419b09aa1c2d3e4f5061728394a5b6c7d8e9f01
        # branch.head (detached)
        """)
        XCTAssertNil(status.branch)
        XCTAssertEqual(status.dirtyFiles, 0)
    }

    // MARK: - 删除风险判据

    func testRiskIsAboutWhatGetsLost() {
        func make(dirty: Int, orphans: Int, branch: String?) -> WorktreeInfo {
            WorktreeInfo(path: URL(fileURLWithPath: "/x"), repoName: "x",
                         parentRepo: URL(fileURLWithPath: "/p"), branch: branch,
                         size: 0, lastModified: nil,
                         dirtyFiles: dirty, orphanCommits: orphans, hasRemote: false)
        }
        // 挂在分支上、没有未提交改动 = 安全,哪怕仓库根本没有远端:
        // git worktree remove 不删分支,提交都还在
        XCTAssertFalse(make(dirty: 0, orphans: 0, branch: "feature").isRisky)
        XCTAssertTrue(make(dirty: 3, orphans: 0, branch: "feature").isRisky)
        // 游离检出上的提交没有分支拴着,删了就没人引用了
        XCTAssertTrue(make(dirty: 0, orphans: 2, branch: nil).isRisky)
    }

    // MARK: - 时间显示

    /// 断言「落进哪个分档」,而不是具体译文——译文随运行语言变(CI 上通常是
    /// 英文),硬编码中文的话换台机器就红。期望值走同一套 key 取词,
    /// 中英文环境下都成立;译文本身由 testEnglishCatalogCoversFormattingKeys 兜底。
    func testAgeFormatting() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func age(daysAgo: Double) -> String {
            Formatting.age(since: now.addingTimeInterval(-daysAgo * 86_400), now: now)
        }
        XCTAssertEqual(age(daysAgo: 0), L("今天"))
        XCTAssertEqual(age(daysAgo: 1), L("昨天"))
        XCTAssertEqual(age(daysAgo: 5), L("\(5) 天前"))
        XCTAssertEqual(age(daysAgo: 70), L("\(2) 个月前"))
        XCTAssertEqual(age(daysAgo: 400), L("1 年多前"))
        XCTAssertEqual(age(daysAgo: 800), L("\(2) 年前"))

        // 分档边界:相邻档的文案必须不同,否则上面的相等断言可能是巧合
        XCTAssertNotEqual(age(daysAgo: 5), age(daysAgo: 70))
        XCTAssertNotEqual(age(daysAgo: 70), age(daysAgo: 800))
    }

    /// 英文表必须覆盖 age() 用到的每个 key。上面的测试对语言不敏感,
    /// 漏翻只会静默 fallback 回中文,这里直接查表兜住。
    func testEnglishCatalogCoversFormattingKeys() throws {
        let path = try XCTUnwrap(
            Bundle.module.path(forResource: "en", ofType: "lproj"),
            "CleanerCore 的 en.lproj 没有被编进资源 bundle")
        let en = try XCTUnwrap(Bundle(path: path))
        for key in ["今天", "昨天", "1 年多前", "启动磁盘", "可回收"] {
            let value = en.localizedString(forKey: key, value: nil, table: "Localizable")
            XCTAssertNotEqual(value, key, "英文表缺 key: \(key)")
        }
    }

    // MARK: - DiskSpace

    func testDiskSpaceReadsRealVolume() throws {
        let disk = try XCTUnwrap(DiskSpace.current())
        XCTAssertGreaterThan(disk.total, 0)
        XCTAssertLessThanOrEqual(disk.available, disk.total)
        XCTAssertEqual(disk.used, disk.total - disk.available)
        XCTAssertFalse(disk.volumeName.isEmpty)
    }

    func testDiskSpaceUsedNeverNegative() {
        // 口径打架时(available 报得比 total 还大)不该算出负的已用
        let disk = DiskSpace(volumeName: "X", total: 100, available: 200)
        XCTAssertEqual(disk.used, 0)
    }

    // MARK: - ClaudeProjects

    func testClaudeProjectCwdExtraction() {
        // 目录名不可反解,cwd 只能从 jsonl 里读
        let line = #"{"type":"user","cwd":"/Users/x/repo/ios-dev/vibecleaner","gitBranch":"main"}"#
        XCTAssertEqual(ClaudeProjects.firstCwd(inJSONL: line),
                       "/Users/x/repo/ios-dev/vibecleaner")
    }

    func testClaudeProjectCwdUnescapes() {
        // JSON 里 \/ 是 /,\\ 是单个反斜杠
        let line = #"{"cwd":"/Users/x\/a b\\c"}"#
        XCTAssertEqual(ClaudeProjects.firstCwd(inJSONL: line), #"/Users/x/a b\c"#)
    }

    func testClaudeProjectCwdSkipsHeaderLines() {
        // 前几行(会话元信息)没有 cwd,要一直找到第一条消息
        let text = """
        {"type":"summary","sessionId":"abc"}
        {"mode":"default","sessionId":"abc"}
        {"type":"user","cwd":"/Users/x/proj","message":{}}
        """
        XCTAssertEqual(ClaudeProjects.firstCwd(inJSONL: text), "/Users/x/proj")
    }

    func testClaudeProjectCwdRejectsTruncated() {
        // 只读了文件开头,值可能被截断——宁可没有也不要半截路径
        XCTAssertNil(ClaudeProjects.firstCwd(inJSONL: #"{"cwd":"/Users/x/pro"#))
        XCTAssertNil(ClaudeProjects.firstCwd(inJSONL: #"{"cwdx":"/Users/x"}"#))
    }

    // MARK: - CodexWorktreeLister

    func testWorktreeGitFileParsing() {
        let parent = CodexWorktreeLister.parentRepo(
            fromGitFile: "gitdir: /Users/x/repo/seedex/.git/worktrees/seedex2\n")
        XCTAssertEqual(parent?.path, "/Users/x/repo/seedex")
        XCTAssertNil(CodexWorktreeLister.parentRepo(fromGitFile: "ref: refs/heads/main"))
        XCTAssertNil(CodexWorktreeLister.parentRepo(fromGitFile: "gitdir: /no/worktree/marker"))
    }

    // MARK: - CommandRunner

    func testCommandRunnerSurvivesStderrFlood() {
        // 回归:stderr 无人读的 Pipe 会在 64KB 后死锁,命令被误判失败
        let output = CommandRunner.run(
            binary: "/bin/zsh",
            arguments: ["-c", "head -c 200000 /dev/zero 1>&2; echo done"],
            timeout: 5)
        XCTAssertEqual(output?.trimmingCharacters(in: .whitespacesAndNewlines), "done")
    }

    // MARK: - 硬链接独占口径

    func testExclusiveSizeSkipsHardlinkedFiles() throws {
        let dir = tempDir.appendingPathComponent("store")
        let original = try makeFile("store/a.bin", bytes: 100_000)
        let link = dir.appendingPathComponent("b.bin")
        try FileManager.default.linkItem(at: original, to: link)

        let normal = DirectorySizer.size(of: dir)
        let exclusive = DirectorySizer.size(of: dir, exclusiveOnly: true)

        XCTAssertGreaterThanOrEqual(normal, 200_000)   // 两个链接各计一次
        XCTAssertEqual(exclusive, 0)                    // nlink>1 全部不计
    }

    // MARK: - PathExpander

    func testExpandExactPath() throws {
        let file = try makeFile("a/x.txt")
        let matches = PathExpander.expand(file.path)
        XCTAssertEqual(matches.map(\.path), [file.path])
    }

    func testExpandGlob() throws {
        try makeFile("proj-a/x.txt")
        try makeFile("proj-b/x.txt")
        try makeFile("other/y.txt")

        let matches = PathExpander.expand(tempDir.appendingPathComponent("proj-*").path)
        XCTAssertEqual(matches.count, 2)

        let nested = PathExpander.expand(tempDir.appendingPathComponent("*/x.txt").path)
        XCTAssertEqual(nested.count, 2)
    }

    func testGlobSkipsHiddenFiles() throws {
        try makeFile("cache/real.bin")
        try makeFile("cache/.DS_Store")

        let matches = PathExpander.expand(tempDir.appendingPathComponent("cache/*").path)
        XCTAssertEqual(matches.map(\.lastPathComponent), ["real.bin"])
    }

    func testExpandMissingPathReturnsEmpty() {
        let matches = PathExpander.expand(tempDir.appendingPathComponent("nope/*").path)
        XCTAssertTrue(matches.isEmpty)
    }

    // MARK: - DirectorySizer

    func testDirectorySize() throws {
        try makeFile("dir/a.bin", bytes: 200_000)
        try makeFile("dir/sub/b.bin", bytes: 100_000)

        let size = DirectorySizer.size(of: tempDir.appendingPathComponent("dir"))
        // 分配大小按块向上取整,应不小于逻辑大小
        XCTAssertGreaterThanOrEqual(size, 300_000)
    }

    func testEmptyDirectorySizeIsZero() throws {
        let empty = tempDir.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertEqual(DirectorySizer.size(of: empty), 0)
    }

    // MARK: - Cleaner

    func testDryRunDoesNotDelete() throws {
        let file = try makeFile("keep/f.bin", bytes: 4096)
        let entry = ScanEntry(url: file, size: 4096)

        let result = Cleaner.clean(entries: [entry], method: .delete, dryRun: true)

        XCTAssertEqual(result.freedBytes, 4096)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testDeleteRemovesFiles() throws {
        let file = try makeFile("gone/f.bin", bytes: 4096)
        let entry = ScanEntry(url: file, size: 4096)

        let result = Cleaner.clean(entries: [entry], method: .delete)

        XCTAssertEqual(result.removed.count, 1)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testFailureIsReportedNotThrown() {
        let missing = tempDir.appendingPathComponent("never-existed")
        let entry = ScanEntry(url: missing, size: 0)

        let result = Cleaner.clean(entries: [entry], method: .delete)

        XCTAssertTrue(result.removed.isEmpty)
        XCTAssertEqual(result.failures.count, 1)
    }

    // MARK: - OllamaModelLister

    func testOllamaManifestParsing() throws {
        let models = tempDir.appendingPathComponent("models")
        let manifestDir = models.appendingPathComponent("manifests/registry.ollama.ai/library/llama3")
        try FileManager.default.createDirectory(at: manifestDir, withIntermediateDirectories: true)
        let manifest = """
        {"config":{"size":500},"layers":[{"size":1000},{"size":2000}]}
        """
        try manifest.write(to: manifestDir.appendingPathComponent("8b"), atomically: true, encoding: .utf8)

        let entries = try XCTUnwrap(OllamaModelLister.entries(modelsDir: models))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.size, 3500)
        XCTAssertEqual(entries.first?.url.lastPathComponent, "8b")
    }

    func testOllamaModelNameFromManifestPath() {
        let url = URL(fileURLWithPath:
            "/Users/x/.ollama/models/manifests/registry.ollama.ai/library/llama3/8b")
        XCTAssertEqual(OllamaModelRemover.modelName(for: url), "llama3:8b")
        XCTAssertNil(OllamaModelRemover.modelName(for: URL(fileURLWithPath: "/tmp/whatever")))
    }

    func testSimulatorUDIDParsing() {
        let device = URL(fileURLWithPath:
            "/Users/x/Library/Developer/CoreSimulator/Devices/C27AEB7F-7C12-4340-A220-B360731884CD")
        XCTAssertEqual(SimulatorDeviceRemover.udid(for: device), "C27AEB7F-7C12-4340-A220-B360731884CD")
        XCTAssertNil(SimulatorDeviceRemover.udid(for: URL(fileURLWithPath: "/tmp/not-a-udid")))
    }

    func testOllamaMissingManifestsReturnsNil() {
        XCTAssertNil(OllamaModelLister.entries(modelsDir: tempDir.appendingPathComponent("nope")))
    }

    // MARK: - MaintenanceCommands

    func testMaintenanceCommandRegistry() {
        XCTAssertEqual(MaintenanceCommands.command(for: "pm.pnpm")?.command, "pnpm store prune")
        XCTAssertEqual(
            MaintenanceCommands.command(for: "xcode.simulator-devices")?.command,
            "xcrun simctl delete unavailable")
        XCTAssertNil(MaintenanceCommands.command(for: "pm.npm"))
    }

    // MARK: - DockerUsageLister

    func testDockerSizeParsing() {
        XCTAssertEqual(DockerUsageLister.parseDockerSize("12.28GB"), 12_280_000_000)
        XCTAssertEqual(DockerUsageLister.parseDockerSize("866.9MB"), 866_900_000)
        XCTAssertEqual(DockerUsageLister.parseDockerSize("510kB"), 510_000)
        XCTAssertEqual(DockerUsageLister.parseDockerSize("0B"), 0)
        XCTAssertEqual(DockerUsageLister.parseDockerSize("垃圾输入"), 0)
    }

    // MARK: - DockerInventoryLister

    func testDockerInventoryParsing() throws {
        let json = """
        {"Images":[{"Repository":"nginx","Tag":"latest","ID":"sha256:abcdef1234567890","Size":"192MB","Containers":"2"},
                   {"Repository":"<none>","Tag":"<none>","ID":"sha256:feedface0000cafe","Size":"1.14GB","Containers":"0"}],
         "Containers":[{"Names":"redis","Image":"redis:7.2","Status":"Exited (0) 2 days ago","ID":"c0ffee123456","Size":"63B (virtual 197MB)"}],
         "Volumes":[{"Name":"pg_data","Links":"1","Size":"1.2GB"}]}
        """
        let inventory = try XCTUnwrap(DockerInventoryLister.parse(json))

        XCTAssertEqual(inventory.images.count, 2)
        // 按大小降序:悬空镜像 1.14GB 在前(名字随语言变,比对同 key 的取词结果)
        XCTAssertEqual(inventory.images[0].name, L("悬空镜像 \("feedface0000")"))
        XCTAssertEqual(inventory.images[1].name, "nginx:latest")
        XCTAssertEqual(inventory.images[1].ref, "abcdef123456")

        XCTAssertEqual(inventory.containers.first?.name, "redis")
        XCTAssertEqual(inventory.containers.first?.size, 63)

        XCTAssertEqual(inventory.volumes.first?.ref, "pg_data")
        XCTAssertEqual(inventory.volumes.first?.size, 1_200_000_000)
    }

    // MARK: - CacheScanner

    func testScannerFindsAndSizesEntries() async throws {
        try makeFile("cache-a/data.bin", bytes: 50_000)
        try makeFile("cache-b/data.bin", bytes: 10_000)

        let rule = CleanRule(
            id: "test.cache", name: "测试缓存", category: .tool,
            paths: [tempDir.appendingPathComponent("cache-*").path],
            safety: .safe, note: "")

        var collected: [RuleScanResult] = []
        for await result in CacheScanner.scan(rules: [rule]) {
            collected.append(result)
        }

        XCTAssertEqual(collected.count, 1)
        let result = try XCTUnwrap(collected.first)
        XCTAssertEqual(result.entries.count, 2)
        XCTAssertGreaterThanOrEqual(result.totalSize, 60_000)
        // 按大小降序
        XCTAssertGreaterThanOrEqual(result.entries[0].size, result.entries[1].size)
    }
}
