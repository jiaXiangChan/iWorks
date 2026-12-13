import Foundation
import SwiftUI

/// 数字资产模块的数据入口：选库 → 扫描 → 索引 → 统计 → 分页查询。
///
/// 所有重活都在后台任务里跑（`Task.detached`），主线程只接收结果。
/// 索引读写由 `AssetIndex` 内部加锁，扫描期间浏览旧索引不被阻塞。
@MainActor
final class VaultService: ObservableObject {

    enum Phase: Equatable {
        case unconfigured
        case scanning
        case ready
        /// 索引或库不可用。**绝不退化成空表**（数据与存储设计 6.5）。
        case failed(String)
    }

    @Published private(set) var phase: Phase = .unconfigured
    @Published private(set) var stats: AssetStats = .empty
    @Published private(set) var vaultURL: URL?
    @Published private(set) var rules: [AssetRule] = []
    @Published private(set) var lastScanDuration: TimeInterval = 0

    private let configStore: ConfigStore
    private var index: AssetIndex?
    private var watcher: DirectoryWatcher?
    private var isScanning = false
    private var pendingRescan = false
    private var scanGeneration = 0

    init(configStore: ConfigStore) {
        self.configStore = configStore
    }

    // MARK: - 生命周期

    func bootstrap() async {
        rules = configStore.config.rules
        guard openIndexIfNeeded() else { return }

        guard let url = configStore.config.vaultURL, FileAccess.isReachable(url) else {
            vaultURL = nil
            phase = configStore.config.vaultPath == nil ? .unconfigured : .failed("找不到你的库，请重新选择文件夹。")
            return
        }

        vaultURL = url
        startWatching(url)
        await scan(full: false)
    }

    private func openIndexIfNeeded() -> Bool {
        if index != nil { return true }
        do {
            try RuntimePaths.ensureDirectories()
            index = try AssetIndex(url: RuntimePaths.database)
            return true
        } catch {
            phase = .failed("索引不可用：\(error.localizedDescription)")
            return false
        }
    }

    // MARK: - 选库 / 换库

    /// 选完目录立即开始后台扫描，不等向导其余步骤（功能规格 1.1 硬要求）。
    func adoptVault(_ url: URL) async {
        guard FileAccess.isReachable(url) else {
            phase = .failed("这个位置不是一个可读的文件夹。")
            return
        }

        let bookmark = FileAccess.makeBookmark(for: url)
        configStore.mutate {
            $0.vaultPath = url.path
            $0.vaultBookmark = bookmark
            $0.onboardingCompleted = true
        }

        vaultURL = url
        startWatching(url)
        await scan(full: true)
    }

    func applyRules(_ newRules: [AssetRule]) async {
        guard !newRules.isEmpty else { return }
        configStore.mutate { $0.rules = newRules }
        rules = newRules
        await reclassify()
    }

    /// 配置热更新（手改 `user.yaml`）后同步规则并重分类。
    /// 规则相同则直接返回，避免每次配置重载都重算一遍。
    func syncRules(from config: UserConfig) async {
        guard !Self.sameRules(config.rules, rules) else { return }
        rules = config.rules
        await reclassify()
    }

    private static func sameRules(_ lhs: [AssetRule], _ rhs: [AssetRule]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            left.pattern == right.pattern
                && left.type == right.type
                && left.name == right.name
                && left.icon == right.icon
                && left.seq == right.seq
                && left.hidden == right.hidden
        }
    }

    /// 规则改完立刻重分类：不重读文件、不重启（功能规格 1.3 硬要求）。
    func reclassify() async {
        guard let index else { return }
        let engine = RuleEngine(rules: rules)
        let refreshed: AssetStats? = await Task.detached(priority: .userInitiated) {
            do {
                try index.reclassify(using: engine)
                return try index.stats()
            } catch {
                return nil
            }
        }.value

        if let refreshed {
            stats = refreshed
            if phase != .scanning { phase = .ready }
        }
    }

    // MARK: - 扫描

    func scan(full: Bool) async {
        guard openIndexIfNeeded(), let index else { return }
        guard let vault = vaultURL ?? configStore.config.vaultURL else {
            phase = .unconfigured
            return
        }
        guard FileAccess.isReachable(vault) else {
            phase = .failed("找不到你的库，请重新选择文件夹。")
            return
        }

        if isScanning {
            pendingRescan = true
            return
        }

        isScanning = true
        scanGeneration += 1
        let generation = scanGeneration
        let engine = RuleEngine(rules: rules)
        phase = .scanning
        let startedAt = Date()

        let report: ScanReport = await Task.detached(priority: .userInitiated) {
            do {
                let existing = try index.loadAllRecords()
                let outcome = VaultScanner.scan(root: vault, existing: existing, full: full)
                try index.upsert(outcome.records)
                try index.delete(ids: outcome.removedIDs)
                try index.reclassify(using: engine)
                try index.setLastScan(outcome.finishedAt)
                let stats = try index.stats()
                return ScanReport(stats: stats, error: nil)
            } catch {
                return ScanReport(stats: nil, error: error.localizedDescription)
            }
        }.value

        isScanning = false
        guard generation == scanGeneration else { return }

        if let stats = report.stats {
            self.stats = stats
            phase = .ready
            lastScanDuration = Date().timeIntervalSince(startedAt)
        } else {
            phase = .failed("扫描失败：\(report.error ?? "未知错误")")
        }

        if pendingRescan {
            pendingRescan = false
            await scan(full: false)
        }
    }

    private struct ScanReport: Sendable {
        var stats: AssetStats?
        var error: String?
    }

    // MARK: - 查询

    /// 列表筛选：某类资产 / 内置「备注」卡 / 全部。
    enum AssetFilter: Hashable {
        case type(AssetType)
        case notes
    }

    func assets(filter: AssetFilter?, search: String, page: Int, pageSize: Int) throws -> [AssetRecord] {
        guard let index else { throw IndexUnavailable() }
        let offset = max(0, page) * pageSize
        switch filter {
        case .type(let type):
            return try index.page(type: type, search: search, offset: offset, limit: pageSize)
        case .notes:
            return try index.page(type: nil, notesOnly: true, search: search, offset: offset, limit: pageSize)
        case nil:
            return try index.page(type: nil, search: search, offset: offset, limit: pageSize)
        }
    }

    func total(filter: AssetFilter?, search: String) throws -> Int {
        guard let index else { throw IndexUnavailable() }
        switch filter {
        case .type(let type):
            return try index.count(type: type, search: search)
        case .notes:
            return try index.count(type: nil, notesOnly: true, search: search)
        case nil:
            return try index.count(type: nil, search: search)
        }
    }

    func note(for assetID: String) -> String? {
        try? index?.note(for: assetID)
    }

    func setNote(_ body: String, for assetID: String) throws {
        guard let index else { throw IndexUnavailable() }
        try index.setNote(body, for: assetID)
        stats.notes = (try? index.stats().notes) ?? stats.notes
    }

    func reason(for record: AssetRecord) -> RuleHit? {
        RuleEngine(rules: rules).hit(for: record.path)
    }

    func absoluteURL(for record: AssetRecord) -> URL? {
        vaultURL?.appendingPathComponent(record.path)
    }

    /// 重新载入整份库（强制刷新）—— 只删派生索引，备注与配置不动。
    func rebuildIndex() async {
        guard let index else { return }
        try? index.clearAssets()
        await scan(full: true)
    }

    struct IndexUnavailable: LocalizedError {
        var errorDescription: String? { "资产索引还没准备好，稍后再试。" }
    }

    // MARK: - 监听

    private func startWatching(_ url: URL) {
        watcher?.stop()
        let watcher = DirectoryWatcher(url: url) { [weak self] in
            Task { @MainActor in
                guard let self, self.phase != .unconfigured else { return }
                await self.scan(full: false)
            }
        }
        watcher.start()
        self.watcher = watcher
    }
}
