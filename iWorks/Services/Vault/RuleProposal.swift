import Foundation

/// 库结构识别 + 目录映射规则提案（功能规格 1.2 / 1.3）。
///
/// 只产出**建议**：任何调用方都不得拿它直接写库或直接改配置，
/// 必须经过用户确认（向导第 3 步 / 设置页「重新提案」）。
enum RuleProposal {

    enum VaultKind: String, Sendable {
        case obsidian
        case markdown
        case mixed

        var title: String {
            switch self {
            case .obsidian: return "Obsidian 库"
            case .markdown: return "纯 Markdown 库"
            case .mixed: return "Markdown + 附件混合库"
            }
        }

        var note: String {
            switch self {
            case .obsidian:
                return "检测到 .obsidian 配置，Tasks 插件语义会被识别。"
            case .markdown:
                return "没有 .obsidian 配置。你仍可正常使用，但待办会按标准 Markdown 处理，不读 Tasks 插件的过滤规则。"
            case .mixed:
                return "库里有独立的附件目录。索引与统计只覆盖 .md，图片与音频不进索引。"
            }
        }
    }

    struct DirectoryGroup: Sendable, Identifiable {
        var id: String { path }
        /// 相对库根、正斜杠分隔；根目录为 ""。
        let path: String
        let markdownCount: Int
        let latestModified: Date?
        let sampleNames: [String]
        /// 命中的关键词（给确认页展示依据）。
        let matchedKeywords: [String]
        let suggestedType: AssetType?
    }

    struct Result: Sendable {
        var kind: VaultKind
        var groups: [DirectoryGroup]
        var rules: [AssetRule]
        /// 未命中任何关键词、会掉进「其他」的目录 —— 确认页要高亮。
        var unmatchedDirectories: [String]
        var markdownCount: Int
        var rootFileCount: Int

        var hasContent: Bool { markdownCount > 0 }
        var unmatchedCount: Int { unmatchedDirectories.count }
    }

    /// 内置类型词典（中英关键词）。用户可改规则，但词典本身属于「内置默认」，不出现在设置界面。
    static let keywordDictionary: [(type: AssetType, keywords: [String])] = [
        (.photographyNote, ["摄影", "拍摄", "修图", "photo", "shoot"]),
        (.script, ["脚本", "口播", "短视频", "分镜", "script"]),
        (.article, ["文案", "文章", "长文", "草稿", "article", "blog", "draft"]),
        (.idea, ["灵感", "闪念", "收集", "inbox", "fleeting"]),
        (.diary, ["日记", "周记", "diary", "journal"]),
        (.rawMaterial, ["素材", "附件", "material", "raw", "attachments"]),
        (.knowledge, ["知识", "笔记", "wiki", "notes", "reference"]),
    ]

    /// 第二步：扫描前两层目录并生成提案。
    static func propose(vaultURL: URL) -> Result {
        let files = markdownFiles(in: vaultURL)
        var buckets: [String: [(path: String, mtime: Date?)]] = [:]

        for file in files {
            let dir = groupingDirectory(for: file.path)
            buckets[dir, default: []].append((file.path, file.mtime))
        }

        let groups: [DirectoryGroup] = buckets.map { path, entries in
            let dirName = (path as NSString).lastPathComponent
            let samples = entries.prefix(20).map { ($0.path as NSString).lastPathComponent }
            let hit = bestMatch(directoryName: dirName, sampleNames: samples)
            return DirectoryGroup(
                path: path,
                markdownCount: entries.count,
                latestModified: entries.compactMap(\.mtime).max(),
                sampleNames: Array(samples.prefix(3)),
                matchedKeywords: hit?.keywords ?? [],
                suggestedType: hit?.type
            )
        }
        .sorted { naturalOrder($0.path, $1.path) }

        var rules: [AssetRule] = []
        var seq = 10
        var unmatched: [String] = []

        for group in groups {
            // 根目录散文件没有可命名的目录，统一留给末尾 `**` 兜底（否则会生成两条 `**`）。
            guard !group.path.isEmpty else { continue }
            let type = group.suggestedType ?? .other
            if group.suggestedType == nil { unmatched.append(group.path) }
            rules.append(
                AssetRule(
                    pattern: "\(group.path)/**",
                    type: type,
                    name: type.displayName,
                    seq: seq
                )
            )
            seq += 10
        }

        // 末尾固定兜底；根目录散文件也只能靠它接住。
        rules.append(AssetRule.fallback(seq: seq))

        return Result(
            kind: detectKind(vaultURL),
            groups: groups,
            rules: rules,
            unmatchedDirectories: unmatched,
            markdownCount: files.count,
            rootFileCount: files.filter { !$0.path.contains("/") }.count
        )
    }

    // MARK: - 目录归属

    /// 前两层目录归组：
    /// - `10_Wiki/a.md` → `10_Wiki`
    /// - `20_Creations/21_文案/x.md` → `20_Creations/21_文案`
    /// - 更深层（`20_Creations/21_文案/2026/x.md`）→ 回落到顶层 `20_Creations`
    ///   （规则只表达「这个目录属于什么」，不按日期建卡）
    static func groupingDirectory(for relativePath: String) -> String {
        let components = relativePath.split(separator: "/").map(String.init)
        guard components.count > 1 else { return "" }
        let parents = components.dropLast()
        if parents.count <= 2 { return parents.joined(separator: "/") }
        return parents.first ?? ""
    }

    // MARK: - 识别

    static func detectKind(_ vaultURL: URL) -> VaultKind {
        let fm = FileManager.default
        let obsidian = vaultURL.appendingPathComponent(".obsidian", isDirectory: true)
        let attachmentNames = ["attachments", "附件", "assets", "images", "media", "files"]

        let hasAttachments = attachmentNames.contains { name in
            var isDir: ObjCBool = false
            let url = vaultURL.appendingPathComponent(name, isDirectory: true)
            return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }

        if fm.fileExists(atPath: obsidian.path) {
            return hasAttachments ? .mixed : .obsidian
        }
        return hasAttachments ? .mixed : .markdown
    }

    // MARK: - 关键词打分

    static func bestMatch(directoryName: String, sampleNames: [String]) -> (type: AssetType, keywords: [String])? {
        let haystack = directoryName.lowercased()
        let samples = sampleNames.map { $0.lowercased() }
        var best: (type: AssetType, keywords: [String], score: Int)?

        for entry in keywordDictionary {
            var hits: [String] = []
            var score = 0
            for keyword in entry.keywords {
                let key = keyword.lowercased()
                if haystack.contains(key) {
                    hits.append(keyword)
                    score += 3
                } else if samples.contains(where: { $0.contains(key) }) {
                    hits.append(keyword)
                    score += 1
                }
            }
            guard score > 0 else { continue }
            if best == nil || score > best!.score {
                best = (entry.type, hits, score)
            }
        }

        guard let best else { return nil }
        return (best.type, best.keywords)
    }

    // MARK: - 文件枚举（只读）

    struct FileEntry: Sendable {
        let path: String
        let mtime: Date?
    }

    static func markdownFiles(in vaultURL: URL) -> [FileEntry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: vaultURL,
            includingPropertiesForKeys: keys,
            // 不加 .skipsHiddenFiles：iCloud 容器整棵树都带 hidden 标志，加了会一枚文件都扫不到。
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }

        let rootPath = vaultURL.standardizedFileURL.path
        var files: [FileEntry] = []

        for case let url as URL in enumerator {
            if VaultScanner.isIgnoredName(url.lastPathComponent) {
                // 同 VaultScanner：只有目录能 skipDescendants，对文件调用会连累兄弟条目。
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                   isDirectory.boolValue {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.pathExtension.lowercased() == "md" else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            let relative = String(path.dropFirst(rootPath.count + 1))
            let mtime = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate
            files.append(FileEntry(path: relative, mtime: mtime))
        }
        return files
    }

    // MARK: - 排序

    /// 自然序：`2_x` 排在 `10_x` 前（按数字段比较，避免字符串序把 10 排到 2 前面）。
    static func naturalOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.numeric, .caseInsensitive]) == .orderedAscending
    }
}
