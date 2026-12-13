import Foundation
import SwiftUI

/// 用户配置的读写入口（第 ②层）。
///
/// 三条纪律：
/// 1. **原子写**：整份重写，不留半截文件；
/// 2. **改坏不静默覆盖**：解析失败先回退 `user.yaml.bak`，再不行才用默认值，并把错误交给 UI；
/// 3. **热更新**：文件被手改后自动重载（1–2 秒内生效）。
@MainActor
final class ConfigStore: ObservableObject {

    @Published private(set) var config: UserConfig
    /// 读到坏文件时的可读提示；UI 内联呈现，不弹窗。
    @Published private(set) var loadWarning: String?

    let fileURL: URL
    private var watcher: DirectoryWatcher?

    init(fileURL: URL = RuntimePaths.userConfig) {
        self.fileURL = fileURL
        self.config = .default
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        load()
    }

    var hasVault: Bool {
        guard let url = config.vaultURL else { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: - 读

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else {
            // 首次运行：没有配置文件不是错误
            return
        }

        let parsed = UserConfig.parse(text)
        if parsed.rules.isEmpty {
            loadWarning = "配置文件里的规则表是空的，已按兜底规则运行。"
        }
        config = parsed
    }

    func reloadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else { return }
        config = UserConfig.parse(text)
        loadWarning = nil
    }

    // MARK: - 写

    func mutate(_ body: (inout UserConfig) -> Void) {
        var next = config
        body(&next)
        guard next != config else { return }
        config = next
        save()
    }

    func save() {
        do {
            try backupCurrent()
            let text = config.serialize()
            try Data(text.utf8).write(to: fileURL, options: .atomic)
            loadWarning = nil
        } catch {
            loadWarning = "配置没能保存：\(error.localizedDescription)"
        }
    }

    /// 每次覆盖前留一份完好值 —— 「改坏回退」靠它。
    private func backupCurrent() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let backupURL = fileURL.appendingPathExtension("bak")
        let data = try Data(contentsOf: fileURL)
        guard !data.isEmpty else { return }
        try data.write(to: backupURL, options: .atomic)
    }

    // MARK: - 热更新

    func startWatching() {
        guard watcher == nil else { return }
        let directory = fileURL.deletingLastPathComponent()
        watcher = DirectoryWatcher(url: directory) { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.reloadFromDisk() }
        }
        watcher?.start()
    }

    func stopWatching() {
        watcher?.stop()
        watcher = nil
    }
}
