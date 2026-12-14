import Foundation

/// 运行时路径（App 内唯一的路径事实来源，对应 TAS 7.1）。
///
/// ```
/// ~/Library/Application Support/WayneOS/
/// ├── config/     api-token（0600）、launcher.json（端口等启动参数）
/// ├── database/   iworks.sqlite（后端所有）
/// ├── logs/       backend.log（后端结构化日志）、launcher.log（子进程 stdout/stderr）
/// ├── cache/      可重建缓存
/// └── backups/    配置备份
/// ```
///
/// 与原项目旧目录（`Writing/…/WayneOS_Data`）不同：迁移在 Phase 0 审查后单独做，
/// 这里不移动、不复制、不删除任何用户数据。
enum RuntimePaths {

    static var appSupport: URL {
        if let override = ProcessInfo.processInfo.environment["IWORKS_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WayneOS", isDirectory: true)
    }

    static var configDirectory: URL { appSupport.appendingPathComponent("config", isDirectory: true) }
    static var databaseDirectory: URL { appSupport.appendingPathComponent("database", isDirectory: true) }
    static var logsDirectory: URL { appSupport.appendingPathComponent("logs", isDirectory: true) }
    static var cacheDirectory: URL { appSupport.appendingPathComponent("cache", isDirectory: true) }
    static var backupsDirectory: URL { appSupport.appendingPathComponent("backups", isDirectory: true) }

    static var apiTokenFile: URL { configDirectory.appendingPathComponent("api-token") }
    static var launcherSettingsFile: URL { configDirectory.appendingPathComponent("launcher.json") }
    static var backendLogFile: URL { logsDirectory.appendingPathComponent("backend.log") }
    static var launcherLogFile: URL { logsDirectory.appendingPathComponent("launcher.log") }

    static func ensureDirectories() throws {
        for directory in [configDirectory, databaseDirectory, logsDirectory, cacheDirectory, backupsDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    static func apiToken() -> String? {
        guard let token = try? String(contentsOf: apiTokenFile, encoding: .utf8) else { return nil }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - 后端定位

    /// 打包后优先 App 内 `Resources/backend`；开发期回落仓库路径。
    static var backendCandidates: [URL] {
        var candidates: [URL] = []
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("backend", isDirectory: true))
        }
        if let override = ProcessInfo.processInfo.environment["IWORKS_BACKEND_ROOT"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override, isDirectory: true))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent("Projects/iWorks/backend", isDirectory: true))
        candidates.append(home.appendingPathComponent("Projects/Wayne-os", isDirectory: true))
        return candidates
    }

    static var backendRoot: URL? {
        backendCandidates.first { candidate in
            FileManager.default.fileExists(atPath: candidate.appendingPathComponent("main.py").path)
                || FileManager.default.fileExists(atPath: candidate.appendingPathComponent("server.py").path)
        }
    }

    static var backendEntry: URL? {
        guard let root = backendRoot else { return nil }
        let modern = root.appendingPathComponent("main.py")
        if FileManager.default.fileExists(atPath: modern.path) { return modern }
        let legacy = root.appendingPathComponent("server.py")
        return FileManager.default.fileExists(atPath: legacy.path) ? legacy : nil
    }

    static var frontendDirectory: URL? {
        if let resource = Bundle.main.resourceURL {
            let bundled = resource.appendingPathComponent("frontend", isDirectory: true)
            if FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) {
                return bundled
            }
        }
        if let root = backendRoot {
            let candidate = root.deletingLastPathComponent().appendingPathComponent("frontend", isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("index.html").path) {
                return candidate
            }
        }
        return nil
    }

    /// 解释器候选：项目 venv → Homebrew → 系统。都不存在时返回 nil，由界面给出可执行的修复提示。
    static var pythonExecutable: URL? {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["IWORKS_PYTHON"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        if let root = backendRoot {
            candidates.append(root.appendingPathComponent(".venv/bin/python3"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/python3"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/python3"))
        candidates.append(URL(fileURLWithPath: "/usr/bin/python3"))
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    // MARK: - 启动参数

    struct LauncherSettings: Codable {
        var port: Int = 8787
        var launchAtLogin: Bool = false
    }

    static func loadLauncherSettings() -> LauncherSettings {
        guard let data = try? Data(contentsOf: launcherSettingsFile),
              let settings = try? JSONDecoder().decode(LauncherSettings.self, from: data) else {
            return LauncherSettings()
        }
        return settings
    }

    static func saveLauncherSettings(_ settings: LauncherSettings) {
        do {
            try ensureDirectories()
            let data = try JSONEncoder().encode(settings)
            try data.write(to: launcherSettingsFile, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: launcherSettingsFile.path)
        } catch {
            NSLog("iWorks: 保存启动参数失败 \(error.localizedDescription)")
        }
    }
}
