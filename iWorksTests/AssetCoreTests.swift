import XCTest

@testable import iWorks

// MARK: - 规则匹配

final class RuleEngineTests: XCTestCase {

    func testFirstMatchWins() {
        let engine = RuleEngine(rules: [
            AssetRule(pattern: "10_Wiki/**", type: .knowledge),
            AssetRule(pattern: "10_Wiki/文案/**", type: .article),
            AssetRule.fallback(seq: 100),
        ])

        XCTAssertEqual(engine.type(for: "10_Wiki/文案/稿.md"), .knowledge, "第一条命中生效，后面的规则不该再参与")
        XCTAssertEqual(engine.hit(for: "10_Wiki/文案/稿.md")?.order, 1)
        XCTAssertEqual(engine.type(for: "别处/x.md"), .other, "没命中任何规则时回落 other")
    }

    func testDoubleStarMatchesNested() {
        XCTAssertEqual(RuleEngine(rules: [AssetRule(pattern: "文案/**", type: .article), .fallback(seq: 99)])
            .type(for: "文案/2026/01/x.md"), .article)
        XCTAssertEqual(RuleEngine(rules: [AssetRule(pattern: "**/*.md", type: .knowledge), .fallback(seq: 99)])
            .type(for: "a/b/c.md"), .knowledge)
    }

    func testSingleStarStaysInsideOneSegment() {
        let engine = RuleEngine(rules: [AssetRule(pattern: "*.md", type: .rawMaterial), .fallback(seq: 99)])
        XCTAssertEqual(engine.type(for: "root.md"), .rawMaterial)
        XCTAssertEqual(engine.type(for: "sub/root.md"), .other, "* 不跨层级")
    }

    func testQuestionMark() {
        let engine = RuleEngine(rules: [AssetRule(pattern: "00_Inbox/2?.md", type: .idea), .fallback(seq: 99)])
        XCTAssertEqual(engine.type(for: "00_Inbox/21.md"), .idea)
        XCTAssertEqual(engine.type(for: "00_Inbox/211.md"), .other)
    }

    func testValidateDetectsRuleAfterFallback() {
        let rules = [
            AssetRule(pattern: "a/**", type: .knowledge),
            AssetRule.fallback(seq: 20),
            AssetRule(pattern: "b/**", type: .article),
        ]
        let issues = RuleEngine.validate(rules)
        XCTAssertTrue(issues.contains(.ruleAfterFallback(3)))
    }

    func testValidateDetectsMissingFallback() {
        XCTAssertTrue(RuleEngine.validate([AssetRule(pattern: "a/**", type: .knowledge)]).contains(.missingFallback))
    }

    func testValidateDetectsDuplicatePattern() {
        let rules = [
            AssetRule(pattern: "a/**", type: .knowledge),
            AssetRule(pattern: "a/**", type: .article),
            .fallback(seq: 30),
        ]
        XCTAssertTrue(RuleEngine.validate(rules).contains(.duplicatePattern("a/**")))
    }
}

// MARK: - Frontmatter

final class FrontmatterTests: XCTestCase {

    func testParsesScalarsAndArrays() {
        let text = """
        ---
        title: 我的稿子
        status: ready
        tags: [文案, 公众号]
        project: 2026
        ---
        正文第一行
        第二行
        """
        let result = Frontmatter.parse(text)
        XCTAssertEqual(result.fields["title"], "我的稿子")
        XCTAssertEqual(result.fields["status"], "ready")
        XCTAssertEqual(Frontmatter.tags(from: result.fields), ["文案", "公众号"])
        XCTAssertEqual(result.body, "正文第一行\n第二行")
    }

    func testParsesIndentedList() {
        let text = """
        ---
        tags:
          - 摄影
          - 修图
        ---
        body
        """
        XCTAssertEqual(Frontmatter.tags(from: Frontmatter.parse(text).fields), ["摄影", "修图"])
    }

    func testNoFrontmatterKeepsWholeText() {
        let result = Frontmatter.parse("# 标题\n内容")
        XCTAssertTrue(result.fields.isEmpty)
        XCTAssertEqual(result.body, "# 标题\n内容")
    }

    func testUnclosedFrontmatterIsTreatedAsBody() {
        let text = "---\ntitle: x\n没有闭合"
        let result = Frontmatter.parse(text)
        XCTAssertTrue(result.fields.isEmpty, "宁可少解析，也不吞内容")
        XCTAssertEqual(result.body, text)
    }
}

// MARK: - 配置 YAML

final class ConfigYAMLTests: XCTestCase {

    func testRoundTrip() {
        var config = UserConfig.default
        config.onboardingCompleted = true
        config.vaultPath = "/Users/wayne/Documents/示例 库"
        config.rules = [
            AssetRule(pattern: "10_Wiki/**", type: .knowledge, name: "知识库", seq: 10),
            AssetRule(pattern: "21_文案/**", type: .article, name: "文案", icon: "text.alignleft", seq: 20, hidden: true),
            AssetRule.fallback(seq: 30),
        ]

        let text = config.serialize()
        let parsed = UserConfig.parse(text)

        XCTAssertEqual(parsed.vaultPath, config.vaultPath, "带空格的路径要能原样读回")
        XCTAssertEqual(parsed.onboardingCompleted, true)
        XCTAssertEqual(parsed.rules.count, 3)
        XCTAssertEqual(parsed.rules[0].type, .knowledge)
        XCTAssertEqual(parsed.rules[1].hidden, true)
        XCTAssertEqual(parsed.rules[1].icon, "text.alignleft")
        XCTAssertTrue(parsed.rules[2].isFallback)
    }

    func testEmptyConfigFallsBackToDefaults() {
        let parsed = UserConfig.parse("")
        XCTAssertNil(parsed.vaultPath)
        XCTAssertEqual(parsed.rules.count, 1)
        XCTAssertTrue(parsed.rules[0].isFallback)
        XCTAssertEqual(parsed.todoInbox, "00_Inbox/iWorks_Tasks.md")
    }

    func testIgnoresUnknownKeysAndBrokenLines() {
        let text = """
        schema_version: 1
        乱写一行没有冒号
        vault:
          path: /tmp/库
        """
        XCTAssertEqual(UserConfig.parse(text).vaultPath, "/tmp/库")
    }
}

// MARK: - 规则提案

final class RuleProposalTests: XCTestCase {

    func testGroupingDirectory() {
        XCTAssertEqual(RuleProposal.groupingDirectory(for: "10_Wiki/a.md"), "10_Wiki")
        XCTAssertEqual(RuleProposal.groupingDirectory(for: "20_Creations/21_文案/x.md"), "20_Creations/21_文案")
        XCTAssertEqual(RuleProposal.groupingDirectory(for: "20_Creations/21_文案/2026/x.md"), "20_Creations")
        XCTAssertEqual(RuleProposal.groupingDirectory(for: "root.md"), "")
    }

    func testKeywordMatching() {
        XCTAssertEqual(RuleProposal.bestMatch(directoryName: "10_Wiki", sampleNames: [])?.type, .knowledge)
        XCTAssertEqual(RuleProposal.bestMatch(directoryName: "21_文案", sampleNames: [])?.type, .article)
        XCTAssertEqual(RuleProposal.bestMatch(directoryName: "摄影", sampleNames: [])?.type, .photographyNote)
        XCTAssertNil(RuleProposal.bestMatch(directoryName: "杂项", sampleNames: ["a.md"]))
    }

    func testProposalHighlightsUnmatched() throws {
        let vault = try TemporaryVault(files: [
            "10_Wiki/a.md": "# A",
            "10_Wiki/b.md": "# B",
            "21_文案/c.md": "# C",
            "杂项/d.md": "# D",
            "root.md": "# Root",
        ])
        defer { vault.cleanup() }

        let result = RuleProposal.propose(vaultURL: vault.url)

        XCTAssertEqual(result.markdownCount, 5)
        XCTAssertEqual(result.rootFileCount, 1)
        XCTAssertEqual(result.unmatchedDirectories, ["杂项"])
        XCTAssertTrue(result.rules.last?.isFallback == true, "兜底必须排最后")

        let engine = RuleEngine(rules: result.rules)
        XCTAssertEqual(engine.type(for: "10_Wiki/a.md"), .knowledge)
        XCTAssertEqual(engine.type(for: "21_文案/c.md"), .article)
        XCTAssertEqual(engine.type(for: "杂项/d.md"), .other)
        XCTAssertEqual(engine.type(for: "root.md"), .other)
    }

    func testDetectsObsidianVault() throws {
        let vault = try TemporaryVault(files: [".obsidian/app.json": "{}", "a.md": "# A"])
        defer { vault.cleanup() }
        XCTAssertEqual(RuleProposal.propose(vaultURL: vault.url).kind, .obsidian)
    }
}

// MARK: - 扫描

final class VaultScannerTests: XCTestCase {

    func testIndexesOnlyMarkdownOutsideHiddenDirs() throws {
        let vault = try TemporaryVault(files: [
            "10_Wiki/a.md": "# 标题甲",
            "10_Wiki/深一层/b.md": "正文",
            "notes.txt": "不是 markdown",
            ".obsidian/x.md": "# 配置目录",
        ])
        defer { vault.cleanup() }

        let outcome = VaultScanner.scan(root: vault.url, existing: [:], full: true)
        XCTAssertEqual(outcome.scanned, 2)
        XCTAssertEqual(outcome.records.count, 2)
        XCTAssertEqual(Set(outcome.records.map(\.path)), ["10_Wiki/a.md", "10_Wiki/深一层/b.md"])

        let first = outcome.records.first { $0.path == "10_Wiki/a.md" }
        XCTAssertEqual(first?.id, VaultScanner.assetID(forRelativePath: "10_Wiki/a.md"))
        XCTAssertEqual(first?.name, "标题甲")
    }

    func testIncrementalSkipsUnchanged() throws {
        let vault = try TemporaryVault(files: ["a.md": "正文"])
        defer { vault.cleanup() }

        let first = VaultScanner.scan(root: vault.url, existing: [:], full: true)
        var index: [String: AssetRecord] = [:]
        for record in first.records { index[record.path] = record }

        let second = VaultScanner.scan(root: vault.url, existing: index, full: false)
        XCTAssertEqual(second.parsed, 0)
        XCTAssertEqual(second.unchanged, 1)
    }

    func testFrontmatterOnlyChangeKeepsBodyChangedAt() throws {
        let vault = try TemporaryVault(files: ["a.md": "---\nstatus: draft\n---\n正文"])
        defer { vault.cleanup() }

        let first = VaultScanner.scan(root: vault.url, existing: [:], full: true)
        guard let record = first.records.first else { return XCTFail("没扫到文件") }
        var index = [record.path: record]

        try vault.write("---\nstatus: ready\n---\n正文", to: "a.md")
        let second = VaultScanner.scan(root: vault.url, existing: index, full: true)
        guard let updated = second.records.first else { return XCTFail("没扫到文件") }

        XCTAssertEqual(updated.bodyHash, record.bodyHash, "只改 frontmatter 正文哈希不变")
        XCTAssertEqual(updated.bodyChangedAt, record.bodyChangedAt, "最近回改时间不该被 frontmatter 改动刷新")
        XCTAssertEqual(updated.status, "ready")
        XCTAssertEqual(updated.firstSeen, record.firstSeen)

        index[updated.path] = updated

        try vault.write("---\nstatus: ready\n---\n正文改了", to: "a.md")
        let third = VaultScanner.scan(root: vault.url, existing: index, full: true)
        guard let changed = third.records.first else { return XCTFail("没扫到文件") }
        XCTAssertNotEqual(changed.bodyHash, record.bodyHash)
        XCTAssertGreaterThan(changed.bodyChangedAt, record.bodyChangedAt)
    }

    func testDeletedFileReported() throws {
        let vault = try TemporaryVault(files: ["a.md": "A", "b.md": "B"])
        defer { vault.cleanup() }

        let first = VaultScanner.scan(root: vault.url, existing: [:], full: true)
        var index: [String: AssetRecord] = [:]
        for record in first.records { index[record.path] = record }

        try FileManager.default.removeItem(at: vault.url.appendingPathComponent("b.md"))
        let second = VaultScanner.scan(root: vault.url, existing: index, full: false)
        XCTAssertEqual(second.removedIDs, [VaultScanner.assetID(forRelativePath: "b.md")])
    }

    /// 回归：iCloud 容器里的目录与文件全都带 `UF_HIDDEN` 标志。
    /// 用 `.skipsHiddenFiles` 时整库枚举为 0，界面报「这个目录里没有 .md 文件」。
    func testScansTreeWhoseEntriesCarryHiddenFlag() throws {
        let vault = try TemporaryVault(files: [
            "10_Wiki/a.md": "# 甲",
            "10_Wiki/深一层/b.md": "正文",
        ])
        defer { vault.cleanup() }

        // 库根、子目录、文件全打上 hidden 标志，模拟 iCloud 容器的真实状态。
        try vault.setHidden(true, on: ["", "10_Wiki", "10_Wiki/深一层", "10_Wiki/a.md"])

        let outcome = VaultScanner.scan(root: vault.url, existing: [:], full: true)
        XCTAssertEqual(outcome.scanned, 2, "带 hidden 标志的目录与文件仍应被扫到")
        XCTAssertEqual(RuleProposal.propose(vaultURL: vault.url).markdownCount, 2, "提案也走同一口径")
    }

    /// 点号开头的目录仍然要跳过（`.obsidian` / `.trash`），否则配置目录会混进库。
    func testStillSkipsDotDirectories() {
        XCTAssertTrue(VaultScanner.isIgnoredName(".obsidian"))
        XCTAssertTrue(VaultScanner.isIgnoredName(".trash"))
        XCTAssertTrue(VaultScanner.isIgnoredName("node_modules"))
        XCTAssertFalse(VaultScanner.isIgnoredName("10_Wiki"), "普通目录不跳过，哪怕它带 hidden 标志")
    }

    /// 回归：点号**文件**（`.DS_Store`）不能连累同目录后面的兄弟条目。
    /// 之前对文件调 `skipDescendants()`，一个 `.DS_Store` 会把整目录剩下的文件全吞掉。
    func testDotFileDoesNotSwallowSiblings() throws {
        let vault = try TemporaryVault(files: [
            ".DS_Store": "junk",
            "a.md": "A",
            "b.md": "B",
            "10_Wiki/.DS_Store": "junk",
            "10_Wiki/x.md": "X",
            "10_Wiki/y.md": "Y",
        ])
        defer { vault.cleanup() }

        let outcome = VaultScanner.scan(root: vault.url, existing: [:], full: true)
        XCTAssertEqual(
            Set(outcome.records.map(\.path)),
            ["a.md", "b.md", "10_Wiki/x.md", "10_Wiki/y.md"],
            "点号文件要被跳过，但不能影响同一层的其它文件"
        )
    }
}

// MARK: - 索引

final class AssetIndexTests: XCTestCase {

    private func makeIndex() throws -> (AssetIndex, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("iWorksIndex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try AssetIndex(url: dir.appendingPathComponent("iWorks.sqlite")), dir)
    }

    private func record(path: String, type: AssetType = .knowledge, mtime: Int64 = 1_700_000_000_000) -> AssetRecord {
        AssetRecord(
            id: VaultScanner.assetID(forRelativePath: path),
            path: path,
            name: (path as NSString).lastPathComponent,
            ext: "md",
            type: type,
            mtime: mtime,
            size: 10,
            tags: ["标签"],
            status: "draft",
            frontmatter: ["status": "draft"],
            lastScanned: VaultScanner.nowMillis(),
            bodyHash: "hash",
            firstSeen: mtime,
            bodyChangedAt: mtime
        )
    }

    func testUpsertStatsAndPaging() throws {
        let (index, dir) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: dir) }

        try index.upsert([
            record(path: "10_Wiki/a.md", mtime: 1_700_000_000_000),
            record(path: "10_Wiki/b.md", mtime: 1_700_000_100_000),
            record(path: "21_文案/c.md", type: .article, mtime: 1_700_000_200_000),
        ])

        let stats = try index.stats()
        XCTAssertEqual(stats.total, 3)
        XCTAssertEqual(stats.count(for: .knowledge), 2)
        XCTAssertEqual(stats.count(for: .article), 1)

        let page = try index.page(type: nil, search: "", offset: 0, limit: 2)
        XCTAssertEqual(page.count, 2)
        XCTAssertEqual(page.first?.path, "21_文案/c.md", "mtime 倒序")

        XCTAssertEqual(try index.count(type: .knowledge, search: "a.md"), 1)
    }

    func testReclassifyUpdatesTypeWithoutRescanning() throws {
        let (index, dir) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: dir) }
        try index.upsert([record(path: "10_Wiki/a.md", type: .other)])

        let engine = RuleEngine(rules: [AssetRule(pattern: "10_Wiki/**", type: .knowledge), .fallback(seq: 99)])
        try index.reclassify(using: engine)

        XCTAssertEqual(try index.count(type: .knowledge, search: ""), 1)
        XCTAssertEqual(try index.count(type: .other, search: ""), 0)
    }

    func testNotesSurviveIndexRebuild() throws {
        let (index, dir) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = record(path: "10_Wiki/a.md")
        try index.upsert([item])

        try index.setNote("这条备注很重要", for: item.id)
        XCTAssertEqual(try index.note(for: item.id), "这条备注很重要")
        XCTAssertEqual(try index.stats().notes, 1)

        try index.clearAssets()
        XCTAssertEqual(try index.note(for: item.id), "这条备注很重要", "重建索引不该动备注表")
        XCTAssertEqual(try index.stats().notes, 0, "但备注数按现存资产统计，不报幽灵数")
    }

    func testEmptyNoteDeletes() throws {
        let (index, dir) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = record(path: "a.md")
        try index.upsert([item])
        try index.setNote("先写点", for: item.id)
        try index.setNote("   \n ", for: item.id)
        XCTAssertNil(try index.note(for: item.id))
    }
}

// MARK: - Markdown 预览解析

final class MarkdownBlockTests: XCTestCase {

    func testParsesCoreBlocks() {
        let blocks = MarkdownBlock.parse("""
        # 标题
        正文一段

        - 列表项
        > 引用
        ```swift
        let a = 1
        ```
        ---
        """)
        let kinds = blocks.map(\.kind)

        XCTAssertTrue(kinds.contains(.heading(1, "标题")))
        XCTAssertTrue(kinds.contains(.paragraph("正文一段")))
        XCTAssertTrue(kinds.contains(.bullet("•", "列表项")))
        XCTAssertTrue(kinds.contains(.quote("引用")))
        XCTAssertTrue(kinds.contains(.code("let a = 1")))
        XCTAssertTrue(kinds.contains(.rule))
    }
}

// MARK: - 测试夹具

/// 在临时目录里造一个迷你库。
private struct TemporaryVault {
    let url: URL

    init(files: [String: String]) throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("iWorksVault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (path, content) in files {
            try write(content, to: path)
        }
    }

    func write(_ content: String, to path: String) throws {
        let target = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try content.write(to: target, atomically: true, encoding: .utf8)
    }

    /// 给路径打上 `UF_HIDDEN` 标志（`""` 表示库根），模拟 iCloud 容器的真实状态。
    func setHidden(_ hidden: Bool, on paths: [String]) throws {
        for path in paths {
            var target = path.isEmpty ? url : url.appendingPathComponent(path)
            var values = URLResourceValues()
            values.isHidden = hidden
            try target.setResourceValues(values)
        }
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: url)
    }
}
