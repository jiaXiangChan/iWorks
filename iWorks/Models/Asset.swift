import Foundation

/// 8 类资产类型 —— 固定枚举，不随库变化。
///
/// 词典只决定「提议归到哪一类」，最终落在规则表里；用户可改显示名与图标，
/// 但枚举本身不改（见功能规格 1.3：不新增枚举）。
enum AssetType: String, CaseIterable, Codable, Sendable {
    case knowledge
    case article
    case script
    case photographyNote = "photography_note"
    case diary
    case idea
    case rawMaterial = "raw_material"
    case other

    /// 规则名称为空时的兜底显示名。
    var displayName: String {
        switch self {
        case .knowledge: return "知识库"
        case .article: return "文案"
        case .script: return "脚本"
        case .photographyNote: return "摄影"
        case .diary: return "日记"
        case .idea: return "灵感"
        case .rawMaterial: return "素材"
        case .other: return "其他"
        }
    }

    var symbol: String {
        switch self {
        case .knowledge: return "books.vertical"
        case .article: return "text.alignleft"
        case .script: return "text.bubble"
        case .photographyNote: return "camera"
        case .diary: return "calendar.day.timeline.left"
        case .idea: return "lightbulb"
        case .rawMaterial: return "shippingbox"
        case .other: return "tray"
        }
    }

    /// 允许出现在规则里作为分类目标的类型（全部 8 类）。
    static var ruleSelectable: [AssetType] { allCases }
}

/// 一条目录映射规则。
///
/// **规则顺序 = 匹配顺序，第一条命中生效**；末尾固定一条 `**` 兜底，
/// 兜底之后不允许再加规则（写入口要做校验，见 `RuleEngine.validate`）。
struct AssetRule: Identifiable, Equatable, Sendable {
    /// 仅内存标识，不落盘（落盘按顺序与 pattern 还原）。
    var id: String
    var pattern: String
    var type: AssetType
    /// 中文显示名；空则用 `type.displayName`。
    var name: String
    /// SF Symbol 名；空则用 `type.symbol`。
    var icon: String
    /// 分类卡排序用，小的在前。
    var seq: Int
    /// 隐藏的分类卡不展示（不影响分类结果）。
    var hidden: Bool

    init(
        id: String = UUID().uuidString,
        pattern: String,
        type: AssetType,
        name: String = "",
        icon: String = "",
        seq: Int = 0,
        hidden: Bool = false
    ) {
        self.id = id
        self.pattern = pattern
        self.type = type
        self.name = name
        self.icon = icon
        self.seq = seq
        self.hidden = hidden
    }

    var displayName: String { name.isEmpty ? type.displayName : name }
    var symbolName: String { icon.isEmpty ? type.symbol : icon }

    /// 兜底规则：`**`，永远排最后。
    var isFallback: Bool { pattern == "**" }

    static func fallback(seq: Int) -> AssetRule {
        AssetRule(pattern: "**", type: .other, name: AssetType.other.displayName, seq: seq)
    }
}

/// 索引里的一条资产记录（仅 `.md`）。
struct AssetRecord: Identifiable, Equatable, Sendable {
    /// `sha256(相对路径)[:16]` —— 不可逆契约，改一个字节外键就全断。
    let id: String
    let path: String
    let name: String
    let ext: String
    var type: AssetType
    let mtime: Int64
    let size: Int64
    let tags: [String]
    let status: String?
    let frontmatter: [String: String]
    let lastScanned: Int64
    let bodyHash: String
    let firstSeen: Int64
    let bodyChangedAt: Int64

    var fileName: String { (path as NSString).lastPathComponent }
    var directory: String { (path as NSString).deletingLastPathComponent }

    var modifiedDate: Date {
        Date(timeIntervalSince1970: Double(mtime) / 1000)
    }
}

/// 看板统计：全部来自索引，不猜、不补零。
struct AssetStats: Equatable, Sendable {
    var total: Int = 0
    /// type.rawValue → 数量（只含库里真实存在的类型）
    var counts: [String: Int] = [:]
    var notes: Int = 0
    var lastScanAt: Int64 = 0
    var markdownFiles: Int = 0

    static let empty = AssetStats()

    func count(for type: AssetType) -> Int { counts[type.rawValue] ?? 0 }

    var lastScanDate: Date? {
        lastScanAt > 0 ? Date(timeIntervalSince1970: Double(lastScanAt) / 1000) : nil
    }

    /// 动态分类卡：按 type 去重（取首次出现的 name / icon / seq），`seq` 升序，隐藏的不算。
    /// 最多 7 张 —— 第 8 张留给内置「备注」卡。
    func categoryCards(from rules: [AssetRule]) -> [AssetRule] {
        var seen = Set<AssetType>()
        var cards: [AssetRule] = []
        for rule in rules where !rule.isFallback {
            guard !rule.hidden, !seen.contains(rule.type) else { continue }
            seen.insert(rule.type)
            cards.append(rule)
        }
        return Array(cards.sorted { ($0.seq, $0.displayName) < ($1.seq, $1.displayName) }.prefix(7))
    }
}

/// 一条规则的命中结果 —— 用来回答「这篇为什么归到文案」。
struct RuleHit: Equatable, Sendable {
    let rule: AssetRule
    /// 规则在整张规则表里的序号（从 1 开始，给界面显示）。
    let order: Int

    var explanation: String {
        "第 \(order) 条规则 `\(rule.pattern)` 命中 → \(rule.displayName)"
    }
}
