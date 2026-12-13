import CryptoKit
import Foundation

/// 库扫描：只认 `.md`，只读，不写。
///
/// 两条不可动摇的口径：
/// - `id = sha256(相对路径)[:16]`（相对路径以库根为基准、正斜杠分隔）；
/// - `body_hash` 只覆盖**剥离 frontmatter 后**的正文 —— 只改 frontmatter 不更新
///   `body_changed_at`，简报的「最近回改」依赖这个语义。
enum VaultScanner {

    /// 额外整棵跳过的目录名（点号开头的由 `isIgnoredName` 统一处理）。
    static let ignoredDirectoryNames: Set<String> = [
        "node_modules", "Library", ".git", ".obsidian", ".trash",
    ]

    /// 是否跳过这个名字。
    ///
    /// **这里故意不用 `.skipsHiddenFiles`。** 那个选项看的是文件系统的 `UF_HIDDEN`
    /// 标志位，而不是「名字以点开头」。iCloud 容器的整棵目录树
    /// （`~/Library/Mobile Documents/iCloud~md~obsidian/Documents/<库名>`，含子目录）
    /// 全部带 hidden 标志 —— 用 `.skipsHiddenFiles` 的结果不是「少扫几个」，
    /// 而是**一枚文件都枚举不到**，界面显示「这个目录里没有 .md 文件」。
    /// 2026-10-25 实测：该库 72 个目录 / 408 个文件全部带标志，`find` 能数出 282 篇 md，
    /// 而带 `.skipsHiddenFiles` 的枚举器返回 0 条、且 errorHandler 一次都不触发。
    ///
    /// 所以只按名字判断：点开头才算隐藏。语义稳定，也不受 iCloud / 备份还原 / 打包工具的标志位影响。
    static func isIgnoredName(_ name: String) -> Bool {
        name.hasPrefix(".") || ignoredDirectoryNames.contains(name)
    }

    struct Outcome: Sendable {
        /// 新增或变更的记录，需要写库。
        var records: [AssetRecord] = []
        /// 文件已消失的 id，需要从索引删除（实体删除，不是标记）。
        var removedIDs: [String] = []
        var scanned: Int = 0
        var parsed: Int = 0
        var unchanged: Int = 0
        var finishedAt: Int64 = 0
    }

    /// - Parameters:
    ///   - existing: 以相对路径为键的现有索引记录，用于增量比对。
    ///   - full: 全量时忽略 mtime/size 命中，强制重解析。
    static func scan(
        root: URL,
        existing: [String: AssetRecord],
        full: Bool,
        progress: ((Int) -> Void)? = nil
    ) -> Outcome {
        var outcome = Outcome()
        let now = Self.nowMillis()
        var seenPaths = Set<String>()

        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            // 不加 .skipsHiddenFiles：见 isIgnoredName 的说明。
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            outcome.finishedAt = now
            return outcome
        }

        let rootPath = root.standardizedFileURL.path

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if isIgnoredName(name) {
                // 只有**目录**才 skipDescendants。对文件调用它会把同目录后面的
                // 兄弟条目一起吞掉（2026-10-25 实测：282 篇只扫到 155 篇，
                // 丢掉的全排在 .DS_Store 之后）。
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                   isDirectory.boolValue {
                    enumerator.skipDescendants()
                }
                continue
            }

            let ext = url.pathExtension.lowercased()
            guard ext == "md" else { continue }

            let standardized = url.standardizedFileURL.path
            guard standardized.hasPrefix(rootPath + "/") else { continue }

            let relativePath = String(standardized.dropFirst(rootPath.count + 1))
            guard !relativePath.isEmpty else { continue }

            seenPaths.insert(relativePath)
            outcome.scanned += 1
            if outcome.scanned % 50 == 0 { progress?(outcome.scanned) }

            let values = try? url.resourceValues(forKeys: Set(keys))
            let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
            let size = Int64(values?.fileSize ?? 0)

            if !full, let current = existing[relativePath],
               current.mtime == mtime, current.size == size {
                outcome.unchanged += 1
                continue
            }

            guard let data = try? Data(contentsOf: url) else {
                // 外部正在写（笔记软件同步中）：path 已进 seenPaths，本轮跳过不会误删，下一轮重读。
                continue
            }

            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            let parsed = Frontmatter.parse(text)
            let bodyHash = sha256Hex(parsed.body)
            let previous = existing[relativePath]

            let bodyChangedAt: Int64 = {
                guard let previous else { return now }
                return previous.bodyHash == bodyHash ? previous.bodyChangedAt : now
            }()

            let record = AssetRecord(
                id: assetID(forRelativePath: relativePath),
                path: relativePath,
                name: title(from: parsed, fallback: (relativePath as NSString).lastPathComponent),
                ext: ext,
                type: previous?.type ?? .other,   // 类型由规则引擎在写库后统一重算
                mtime: mtime,
                size: size,
                tags: Frontmatter.tags(from: parsed.fields),
                status: parsed.fields["status"],
                frontmatter: parsed.fields,
                lastScanned: now,
                bodyHash: bodyHash,
                firstSeen: previous?.firstSeen ?? now,
                bodyChangedAt: bodyChangedAt
            )
            outcome.records.append(record)
            outcome.parsed += 1
        }

        outcome.removedIDs = existing.keys.filter { !seenPaths.contains($0) }.compactMap { existing[$0]?.id }
        outcome.finishedAt = now
        return outcome
    }

    // MARK: - 契约

    /// `asset_id = sha256(相对路径)[:16]`（UTF-8、正斜杠）。
    static func assetID(forRelativePath path: String) -> String {
        String(sha256Hex(path).prefix(16))
    }

    static func sha256Hex(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func nowMillis() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// 标题优先级：frontmatter.title → 正文首个一级标题 → 文件名（去扩展名）。
    static func title(from parsed: Frontmatter.Result, fallback fileName: String) -> String {
        if let title = parsed.fields["title"]?.trimmingCharacters(in: .whitespaces), !title.isEmpty {
            return title
        }
        for line in parsed.body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                let heading = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { return heading }
            }
            if !trimmed.isEmpty { break }   // 只看正文开头的一级标题
        }
        return (fileName as NSString).deletingPathExtension
    }
}
