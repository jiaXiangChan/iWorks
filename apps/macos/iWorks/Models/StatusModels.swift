import Foundation

// MARK: - 服务 / 系统

struct ServiceStatus: Decodable {
    let state: String
    let pid: Int
    let host: String
    let port: Int
    let url: String
    let startedAt: String
    let uptimeSeconds: Int
    let tokenRequired: Bool
    let schemaVersion: Int
    let schedulerRunning: Bool
    let degradedTasks: [String]
}

struct SystemInfo: Decodable {
    struct AppInfo: Decodable {
        let name: String
        let version: String
    }

    struct PlatformInfo: Decodable {
        let system: String
        let machine: String
        let python: String
        let osVersion: String?
        let cpuCount: Int?
    }

    struct RuntimeInfo: Decodable {
        let pid: Int
        let port: Int
        let url: String
        let tokenRequired: Bool
        let schemaVersion: Int
    }

    let app: AppInfo
    let platform: PlatformInfo
    let runtime: RuntimeInfo
    let paths: [String: String]
}

// MARK: - 配置

struct AppConfig: Decodable {
    struct Service: Decodable {
        let port: Int
        let host: String
    }

    struct Workspace: Decodable {
        let vaultPath: String
        let ignoreDirs: [String]
    }

    struct Polling: Decodable {
        let vaultPollSeconds: Int
        let autoRefreshSeconds: Int
    }

    struct CalendarConfig: Decodable {
        let names: [String]
    }

    let service: Service
    let workspace: Workspace
    let polling: Polling
    let calendar: CalendarConfig
}

struct ConfigWarning: Decodable, Identifiable {
    let field: String
    let message: String

    var id: String { "\(field)::\(message)" }
}

struct ConfigEnvelope: Decodable {
    let config: AppConfig
    let warnings: [ConfigWarning]?
    let requiresRestart: [String]?
}

/// 局部更新：只提交改动的字段，后端深合并，不会清空未提交的段。
struct ConfigPatch: Encodable {
    struct Service: Encodable {
        var port: Int? = nil
    }

    struct Workspace: Encodable {
        var vaultPath: String? = nil
        var ignoreDirs: [String]? = nil
    }

    struct Polling: Encodable {
        var vaultPollSeconds: Int? = nil
        var autoRefreshSeconds: Int? = nil
    }

    struct Calendar: Encodable {
        var names: [String]? = nil
    }

    var service: Service? = nil
    var workspace: Workspace? = nil
    var polling: Polling? = nil
    var calendar: Calendar? = nil
}

// MARK: - 数据源

struct DataSourceReport: Decodable {
    let path: String
    let exists: Bool
    let isDir: Bool
    let readable: Bool
    let writable: Bool
    let mdFiles: Int?
    let truncated: Bool
    let error: String?

    var isUsable: Bool { exists && isDir && readable }
    var summary: String {
        if let error { return error }
        let count = mdFiles.map { "\($0)\(truncated ? "+" : "") 篇 Markdown" } ?? "未统计"
        return "\(readable ? "可读" : "不可读") · \(writable ? "可写" : "只读") · \(count)"
    }
}

struct DataSourceEnvelope: Decodable {
    let report: DataSourceReport
}

// MARK: - 资产分类规则

struct AssetRule: Decodable {
    let path: String
    let type: String
    let name: String?
    let icon: String?
    let iconColor: String?
    let seq: Int?
    let hidden: Bool?

    /// 规则路径去掉通配后缀（`10_Wiki/**` → `10_Wiki`），用于展示文件夹。
    var folderPath: String {
        if path.hasSuffix("/**") { return String(path.dropLast(3)) }
        return path
    }

    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return type
    }

    var displayIcon: String {
        if let icon, !icon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return icon }
        return "📁"
    }

    /// `sf:<名称>` 形式表示系统 SF Symbols 图标；旧规则仍是 emoji。
    var symbolName: String? {
        guard let icon, icon.hasPrefix("sf:") else { return nil }
        let symbol = String(icon.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        return symbol.isEmpty ? nil : symbol
    }

    var resolvedColorHex: String? {
        guard let iconColor, !iconColor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return iconColor
    }

    var order: Int { seq ?? 0 }
    var isCatchAll: Bool { path == "**" }
}

struct AssetRuleDraft: Encodable {
    let path: String
    let name: String
    let icon: String
    let iconColor: String
    let seq: Int

    enum CodingKeys: String, CodingKey {
        case path, name, icon, seq
        case iconColor = "icon_color"
    }
}

struct AssetRulesEnvelope: Decodable {
    let rules: [AssetRule]
}

// MARK: - 首次启动 / 环境自检 / 旧配置（PRD APP-003/004/005）

struct SetupCheck: Decodable, Identifiable {
    let id: String
    let label: String
    let status: String
    let detail: String
    let hint: String

    var isFailure: Bool { status == "fail" }
    var isWarning: Bool { status == "warn" }
    var statusTitle: String {
        switch status {
        case "ok": return "正常"
        case "warn": return "注意"
        default: return "失败"
        }
    }
}

struct SetupChecks: Decodable {
    struct Summary: Decodable {
        let total: Int
        let ok: Int
        let warn: Int
        let fail: Int
    }

    let ok: Bool
    let checkedAt: String
    let summary: Summary
    let items: [SetupCheck]
}

struct SetupChecksEnvelope: Decodable {
    let checks: SetupChecks
}

struct LegacySection: Decodable, Identifiable {
    let name: String
    let label: String
    let exists: Bool

    var id: String { name }
}

struct LegacySource: Decodable {
    let dataDir: String
    let configFile: String?
    let modifiedAt: String?
    let sections: [LegacySection]?
}

struct LegacyScan: Decodable {
    let detected: Bool
    let roots: [String]
    let source: LegacySource?
    let note: String?
}

struct MigrationRecord: Decodable, Identifiable {
    let kind: String
    let source: String
    let status: String
    let detail: String?
    let appliedAt: String

    var id: String { "\(kind)-\(appliedAt)-\(source)" }
}

struct OnboardingState: Decodable {
    let completed: Bool
    let completedAt: String?
    let completedVersion: String?
    let source: String?
}

struct OnboardingEnvelope: Decodable {
    let onboarding: OnboardingState
}

struct ConfigBackupResult: Decodable {
    let path: String
    let exportedAt: String?
}

struct SetupSnapshot: Decodable {
    let version: String
    let firstRun: Bool
    let firstRunAt: String?
    let initCompletedAt: String?
    let bootCount: Int
    let lastBootAt: String?
    let schemaVersion: Int
    let onboarding: OnboardingState?
    let checks: SetupChecks
    let migrations: [MigrationRecord]
    let legacy: LegacyScan
}

/// 导入结果只取展示需要的字段：`value` 可能是字符串也可能是数字，
/// 交给后端日志与浏览器工作台呈现，原生层不解析它的类型。
struct LegacyImportResult: Decodable {
    struct Mapped: Decodable {
        let field: String
        let label: String?
        let adjusted: String?
    }

    struct Skipped: Decodable {
        let key: String
        let reason: String
    }

    struct Plan: Decodable {
        let mapped: [Mapped]
        let skipped: [Skipped]
    }

    let applied: Bool
    let reason: String?
    let changed: [String]?
    let requiresRestart: [String]?
    let plan: Plan?
}

