import Foundation

/// 运行时路径解析（App 内唯一的路径事实来源）。
///
/// 布局见《数据与存储设计》4.2：
/// ```
/// ~/Library/Application Support/iWorks/
/// ├── iWorks.sqlite     索引 + 备注（派生缓存 + 不可重建的用户数据）
/// ├── config/user.yaml  用户配置
/// ├── media/            图标 / 照片主题 / 学习媒体副本
/// ├── backup/           导出包
/// ├── SampleVault/      示例库（首次使用后可删）
/// └── logs/
/// ```
enum RuntimePaths {

    /// `~/Library/Application Support/iWorks`
    ///
    /// `IWORKS_DATA_DIR` 可临时改指别的目录 —— 只在冒烟测试 / 诊断时用，界面不暴露。
    static var appSupport: URL {
        if let override = ProcessInfo.processInfo.environment["IWORKS_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("iWorks", isDirectory: true)
    }

    static var database: URL {
        appSupport.appendingPathComponent("iWorks.sqlite", isDirectory: false)
    }

    static var userConfig: URL {
        appSupport.appendingPathComponent("config/user.yaml", isDirectory: false)
    }

    static var configDirectory: URL {
        appSupport.appendingPathComponent("config", isDirectory: true)
    }

    static var media: URL {
        appSupport.appendingPathComponent("media", isDirectory: true)
    }

    static var backup: URL {
        appSupport.appendingPathComponent("backup", isDirectory: true)
    }

    static var sampleVault: URL {
        appSupport.appendingPathComponent("SampleVault", isDirectory: true)
    }

    static var logs: URL {
        appSupport.appendingPathComponent("logs", isDirectory: true)
    }

    // MARK: - 兼容层：S1 的 Python 后端（仅剩旧排版页在用）

    /// Python 后端根目录。默认指向旧项目；用 `IWORKS_SERVER_ROOT` 可临时改指打包副本。
    static var serverRoot: URL {
        if let override = ProcessInfo.processInfo.environment["IWORKS_SERVER_ROOT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Projects/Wayne-os", isDirectory: true)
    }

    static var serverEntry: URL {
        serverRoot.appendingPathComponent("server.py")
    }

    /// 优先项目自带 venv（含 pyyaml + pyobjc-framework-EventKit），否则回落系统 python3。
    static var pythonExecutable: URL {
        let venv = serverRoot.appendingPathComponent(".venv/bin/python3")
        if FileManager.default.isExecutableFile(atPath: venv.path) { return venv }
        return URL(fileURLWithPath: "/usr/bin/python3", isDirectory: false)
    }

    static func ensureDirectories() throws {
        let dirs = [appSupport, configDirectory, media, backup, logs]
        for dir in dirs {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
