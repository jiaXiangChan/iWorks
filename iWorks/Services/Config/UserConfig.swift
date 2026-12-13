import Foundation

/// 用户配置（分层里的第 ②层）：可写、对人友好、支持手改 + 热更新。
///
/// 只保存**用户做过的决策**；扫描间隔、去抖、超时这类工程参数属于内置默认（①），
/// 一个都不出现在这里（数据与存储设计第九节）。
struct UserConfig: Equatable {

    static let currentSchemaVersion = 1

    var schemaVersion: Int = UserConfig.currentSchemaVersion
    /// 首次设置是否走完（或用户明确跳过）。决定启动时进不进选库页。
    var onboardingCompleted: Bool = false

    var vaultPath: String?
    /// 安全书签（base64 已解码）。沙箱版靠它长期持有访问权；公证版只作保险。
    var vaultBookmark: Data?

    /// 目录映射规则；末尾固定一条 `**` 兜底。
    var rules: [AssetRule]

    /// 待办收件箱（库内相对路径）。
    var todoInbox: String = "00_Inbox/iWorks_Tasks.md"
    /// 灵感目录（库内相对路径）。
    var ideaFolder: String = "00_Inbox"
    /// 哪些类型算「内容」—— 默认空，首次进内容中心时引导用户挑（不预置别人的设置）。
    var contentTypes: [AssetType] = []

    static let `default` = UserConfig(rules: [AssetRule.fallback(seq: 10)])

    var vaultURL: URL? {
        guard let vaultPath, !vaultPath.isEmpty else { return nil }
        return URL(fileURLWithPath: vaultPath, isDirectory: true)
    }

    func ruleHit(for relativePath: String) -> RuleHit? {
        RuleEngine(rules: rules).hit(for: relativePath)
    }

    // MARK: - 序列化（显式输出，键序稳定）

    func serialize() -> String {
        var lines: [String] = []
        lines.append("# iWorks 用户配置")
        lines.append("# 可以直接手改，改完 1–2 秒内生效；改坏时会回退到上一份完好配置。")
        lines.append("schema_version: \(schemaVersion)")
        lines.append("onboarding_completed: \(onboardingCompleted)")
        lines.append("")
        lines.append("vault:")
        lines.append("  path: \(Self.quote(vaultPath ?? ""))")
        lines.append("  bookmark: \(Self.quote(vaultBookmark?.base64EncodedString() ?? ""))")
        lines.append("")
        lines.append("# 规则顺序 = 匹配顺序，第一条命中生效；`**` 必须排在最后。")
        lines.append("asset_rules:")
        if rules.isEmpty {
            lines.append("  []")
        } else {
            for rule in rules {
                lines.append("  - pattern: \(Self.quote(rule.pattern))")
                lines.append("    type: \(rule.type.rawValue)")
                lines.append("    name: \(Self.quote(rule.name))")
                lines.append("    icon: \(Self.quote(rule.icon))")
                lines.append("    seq: \(rule.seq)")
                lines.append("    hidden: \(rule.hidden)")
            }
        }
        lines.append("")
        lines.append("todo_inbox: \(Self.quote(todoInbox))")
        lines.append("idea_folder: \(Self.quote(ideaFolder))")
        lines.append("content_types: [\(contentTypes.map(\.rawValue).joined(separator: ", "))]")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    static func parse(_ text: String) -> UserConfig {
        let root = YAMLCodec.parse(text)
        var config = UserConfig.default

        if let version = root["schema_version"]?.int { config.schemaVersion = version }
        if let completed = root["onboarding_completed"]?.bool { config.onboardingCompleted = completed }

        if let vault = root["vault"]?.map {
            let path = vault["path"]?.string ?? ""
            config.vaultPath = path.isEmpty ? nil : path
            if let encoded = vault["bookmark"]?.string, !encoded.isEmpty {
                config.vaultBookmark = Data(base64Encoded: encoded)
            }
        }

        if let list = root["asset_rules"]?.list {
            let parsed: [AssetRule] = list.enumerated().compactMap { offset, node in
                guard let map = node.map,
                      let pattern = map["pattern"]?.string, !pattern.isEmpty,
                      let type = AssetType(rawValue: map["type"]?.string ?? "") else { return nil }
                return AssetRule(
                    pattern: pattern,
                    type: type,
                    name: map["name"]?.string ?? "",
                    icon: map["icon"]?.string ?? "",
                    seq: map["seq"]?.int ?? (offset + 1) * 10,
                    hidden: map["hidden"]?.bool ?? false
                )
            }
            if !parsed.isEmpty { config.rules = parsed }
        }

        if let inbox = root["todo_inbox"]?.string, !inbox.isEmpty { config.todoInbox = inbox }
        if let idea = root["idea_folder"]?.string, !idea.isEmpty { config.ideaFolder = idea }
        if let types = root["content_types"]?.list {
            config.contentTypes = types.compactMap { AssetType(rawValue: $0.string ?? "") }
        }

        return config
    }

    /// 只在需要时加引号，让手改的 diff 尽量小。
    private static func quote(_ value: String) -> String {
        guard !value.isEmpty else { return "\"\"" }
        let needsQuote = value.contains(": ")
            || value.contains(" #")
            || value.hasPrefix(" ")
            || value.hasSuffix(" ")
            || value.hasPrefix("[")
            || value.hasPrefix("-")
            || value.hasPrefix("#")
            || value.hasPrefix("\"")
            || value.hasPrefix("'")
        guard needsQuote else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\\\""))\""
    }
}
