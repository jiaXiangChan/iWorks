import Foundation

/// 资产索引（SQLite）。派生缓存 —— 删掉可重建，**不含**任何不可重建数据。
///
/// 备注表也在这里（`notes`），但从性质上属于「用户数据」：索引可重建，备注不能丢。
/// 重建索引只删 `assets` / 重置 meta，不碰 `notes`（功能规格 2.3 验收项）。
///
/// 内部所有读写都经过 `SQLiteDatabase` 的递归锁，可以安全地从后台扫描任务调用。
final class AssetIndex: @unchecked Sendable {

    static let schemaVersion = 1

    private static let columns = """
    id, path, name, ext, type, mtime, size, tags, status, project,
    frontmatter, last_scanned, body_hash, first_seen, body_changed_at
    """

    private let db: SQLiteDatabase

    init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        db = try SQLiteDatabase(path: url.path)
        try migrate()
    }

    // MARK: - 建表

    private func migrate() throws {
        try db.exec("""
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS assets (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            ext TEXT NOT NULL,
            type TEXT NOT NULL,
            mtime INTEGER NOT NULL,
            size INTEGER NOT NULL,
            tags TEXT NOT NULL DEFAULT '',
            status TEXT,
            project TEXT,
            frontmatter TEXT NOT NULL DEFAULT '{}',
            last_scanned INTEGER NOT NULL,
            body_hash TEXT NOT NULL,
            first_seen INTEGER NOT NULL,
            body_changed_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_assets_type ON assets(type);
        CREATE INDEX IF NOT EXISTS idx_assets_mtime ON assets(mtime DESC);
        CREATE TABLE IF NOT EXISTS notes (
            asset_id TEXT PRIMARY KEY,
            body TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        );
        """)
        if try meta("schema_version") == nil {
            try setMeta("schema_version", "\(Self.schemaVersion)")
        }
    }

    // MARK: - 读

    func loadAllRecords() throws -> [String: AssetRecord] {
        let rows = try db.query("""
        SELECT \(Self.columns)
        FROM assets
        """) { Self.record(from: $0) }

        var result: [String: AssetRecord] = [:]
        for record in rows { result[record.path] = record }
        return result
    }

    func stats() throws -> AssetStats {
        var stats = AssetStats()
        stats.total = try db.query("SELECT COUNT(*) FROM assets") { Int($0.int(0)) }.first ?? 0
        stats.counts = Dictionary(
            uniqueKeysWithValues: try db.query("SELECT type, COUNT(*) FROM assets GROUP BY type") {
                ($0.text(0), Int($0.int(1)))
            }
        )
        stats.notes = try db.query("""
        SELECT COUNT(*) FROM notes n
        JOIN assets a ON a.id = n.asset_id
        WHERE TRIM(n.body) <> ''
        """) { Int($0.int(0)) }.first ?? 0
        stats.lastScanAt = Int64(try meta("last_scan_at") ?? "0") ?? 0
        stats.markdownFiles = stats.total
        return stats
    }

    func page(type: AssetType?, notesOnly: Bool = false, search: String, offset: Int, limit: Int) throws -> [AssetRecord] {
        let (whereClause, values) = Self.filter(type: type, notesOnly: notesOnly, search: search)
        return try db.query("""
        SELECT \(Self.columns)
        FROM assets
        \(whereClause)
        ORDER BY mtime DESC, path ASC
        LIMIT ? OFFSET ?
        """, values + [.int(Int64(limit)), .int(Int64(offset))]) { Self.record(from: $0) }
    }

    func count(type: AssetType?, notesOnly: Bool = false, search: String) throws -> Int {
        let (whereClause, values) = Self.filter(type: type, notesOnly: notesOnly, search: search)
        return try db.query("SELECT COUNT(*) FROM assets \(whereClause)", values) {
            Int($0.int(0))
        }.first ?? 0
    }

    /// 已发布 / ready 等统计留给内容中心；这里只提供一个按类型取数的入口。
    func pathsAndIDs() throws -> [(id: String, path: String)] {
        try db.query("SELECT id, path FROM assets") { (id: $0.text(0), path: $0.text(1)) }
    }

    /// 内置「备注」卡：只列真正写过备注的资产（notesOnly 由 SQL 过滤，不拉全表）。
    func pageWithNotes(offset: Int, limit: Int) throws -> [AssetRecord] {
        try page(type: nil, notesOnly: true, search: "", offset: offset, limit: limit)
    }

    func countWithNotes() throws -> Int {
        try count(type: nil, notesOnly: true, search: "")
    }

    // MARK: - 写

    func upsert(_ records: [AssetRecord]) throws {
        guard !records.isEmpty else { return }
        try db.transaction {
            for record in records {
                try db.run("""
                INSERT INTO assets (
                    id, path, name, ext, type, mtime, size, tags, status, project,
                    frontmatter, last_scanned, body_hash, first_seen, body_changed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    path = excluded.path,
                    name = excluded.name,
                    ext = excluded.ext,
                    type = excluded.type,
                    mtime = excluded.mtime,
                    size = excluded.size,
                    tags = excluded.tags,
                    status = excluded.status,
                    project = excluded.project,
                    frontmatter = excluded.frontmatter,
                    last_scanned = excluded.last_scanned,
                    body_hash = excluded.body_hash,
                    first_seen = excluded.first_seen,
                    body_changed_at = excluded.body_changed_at
                """, [
                    .text(record.id), .text(record.path), .text(record.name), .text(record.ext),
                    .text(record.type.rawValue), .int(record.mtime), .int(record.size),
                    .text(record.tags.joined(separator: ",")),
                    record.status.map { .text($0) } ?? .null,
                    record.frontmatter["project"].map { .text($0) } ?? .null,
                    .text(Self.encodeFrontmatter(record.frontmatter)),
                    .int(record.lastScanned), .text(record.bodyHash),
                    .int(record.firstSeen), .int(record.bodyChangedAt),
                ])
            }
        }
    }

    func delete(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try db.transaction {
            for id in ids {
                try db.run("DELETE FROM assets WHERE id = ?", [.text(id)])
            }
        }
    }

    func updateTypes(_ map: [String: AssetType]) throws {
        guard !map.isEmpty else { return }
        try db.transaction {
            for (id, type) in map {
                try db.run("UPDATE assets SET type = ? WHERE id = ? AND type <> ?", [
                    .text(type.rawValue), .text(id), .text(type.rawValue),
                ])
            }
        }
    }

    /// 规则变化后重分类：只读 `id / path`，在内存里跑规则，写回变化的行。
    /// 不重读文件、不重启 —— 满足「改规则后 1–2 秒重分类」。
    @discardableResult
    func reclassify(using engine: RuleEngine) throws -> Int {
        let rows = try pathsAndIDs()
        var changed: [String: AssetType] = [:]
        for row in rows {
            changed[row.id] = engine.type(for: row.path)
        }
        try updateTypes(changed)
        return changed.count
    }

    func setLastScan(_ millis: Int64) throws {
        try setMeta("last_scan_at", "\(millis)")
    }

    /// 重建索引：只清 `assets`，备注、进度、配置一概不动。
    func clearAssets() throws {
        try db.exec("DELETE FROM assets;")
    }

    // MARK: - 备注

    func note(for assetID: String) throws -> String? {
        try db.query("SELECT body FROM notes WHERE asset_id = ?", [.text(assetID)]) {
            $0.text(0)
        }.first
    }

    /// 覆盖式；空内容即删（功能规格 2.3）。
    func setNote(_ body: String, for assetID: String) throws {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try db.run("DELETE FROM notes WHERE asset_id = ?", [.text(assetID)])
        } else {
            try db.run("""
            INSERT INTO notes (asset_id, body, updated_at) VALUES (?, ?, ?)
            ON CONFLICT(asset_id) DO UPDATE SET body = excluded.body, updated_at = excluded.updated_at
            """, [.text(assetID), .text(body), .int(VaultScanner.nowMillis())])
        }
    }

    // MARK: - meta

    func meta(_ key: String) throws -> String? {
        try db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]) { $0.text(0) }.first
    }

    func setMeta(_ key: String, _ value: String) throws {
        try db.run("""
        INSERT INTO meta (key, value) VALUES (?, ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value
        """, [.text(key), .text(value)])
    }

    // MARK: - 行映射

    private static func record(from row: SQLiteDatabase.Row) -> AssetRecord {
        AssetRecord(
            id: row.text(0),
            path: row.text(1),
            name: row.text(2),
            ext: row.text(3),
            type: AssetType(rawValue: row.text(4)) ?? .other,
            mtime: row.int(5),
            size: row.int(6),
            tags: row.text(7).split(separator: ",").map(String.init).filter { !$0.isEmpty },
            status: row.optionalText(8),
            frontmatter: decodeFrontmatter(row.text(10)),
            lastScanned: row.int(11),
            bodyHash: row.text(12),
            firstSeen: row.int(13),
            bodyChangedAt: row.int(14)
        )
    }

    private static func filter(type: AssetType?, notesOnly: Bool, search: String) -> (String, [SQLiteDatabase.Value]) {
        var clauses: [String] = []
        var values: [SQLiteDatabase.Value] = []

        if let type {
            clauses.append("type = ?")
            values.append(.text(type.rawValue))
        }
        if notesOnly {
            clauses.append("EXISTS (SELECT 1 FROM notes n WHERE n.asset_id = assets.id AND TRIM(n.body) <> '')")
        }
        let keyword = search.trimmingCharacters(in: .whitespaces)
        if !keyword.isEmpty {
            clauses.append("(name LIKE ? OR path LIKE ?)")
            let pattern = "%\(keyword)%"
            values.append(.text(pattern))
            values.append(.text(pattern))
        }

        guard !clauses.isEmpty else { return ("", []) }
        return ("WHERE " + clauses.joined(separator: " AND "), values)
    }

    static func encodeFrontmatter(_ fields: [String: String]) -> String {
        guard !fields.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func decodeFrontmatter(_ json: String) -> [String: String] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return [:]
        }
        return object
    }
}
