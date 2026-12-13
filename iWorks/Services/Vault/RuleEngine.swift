import Foundation

/// 目录映射规则的匹配器。
///
/// 语义按功能规格 1.3 / 2.3 固定：
/// - 规则顺序 = 匹配顺序，**自上而下第一条命中生效**；
/// - 末尾固定一条 `**` 兜底，**不允许在兜底之后添加规则**；
/// - 支持 `**`（跨层级）、`*`（单层内）、`?`（单字符）。
struct RuleEngine {

    let rules: [AssetRule]
    private let compiled: [NSRegularExpression?]

    init(rules: [AssetRule]) {
        self.rules = rules
        self.compiled = rules.map { RuleEngine.compile($0.pattern) }
    }

    /// 命中结果；带兜底规则时一定非 nil。
    func hit(for relativePath: String) -> RuleHit? {
        let range = NSRange(relativePath.startIndex..<relativePath.endIndex, in: relativePath)
        for (offset, regex) in compiled.enumerated() {
            guard let regex else { continue }
            if regex.firstMatch(in: relativePath, options: [], range: range) != nil {
                return RuleHit(rule: rules[offset], order: offset + 1)
            }
        }
        return nil
    }

    /// 分类结果；无命中时按 `other`（防御：规则表被人手改坏也能用）。
    func type(for relativePath: String) -> AssetType {
        hit(for: relativePath)?.rule.type ?? .other
    }

    // MARK: - Glob → Regex

    static func compile(_ pattern: String) -> NSRegularExpression? {
        let body = regexBody(for: pattern)
        return try? NSRegularExpression(
            pattern: "^\(body)$",
            options: [.caseInsensitive]
        )
    }

    /// `**/` → 任意层级；`**` → 任意字符；`*` → 不含 `/` 的一段；`?` → 单字符。
    static func regexBody(for pattern: String) -> String {
        var out = ""
        var index = pattern.startIndex

        while index < pattern.endIndex {
            let char = pattern[index]
            let next = pattern.index(after: index)

            if char == "*" {
                if next < pattern.endIndex, pattern[next] == "*" {
                    let afterDouble = pattern.index(after: next)
                    if afterDouble < pattern.endIndex, pattern[afterDouble] == "/" {
                        out += "(?:.*/)?"
                        index = pattern.index(after: afterDouble)
                    } else {
                        out += ".*"
                        index = afterDouble
                    }
                } else {
                    out += "[^/]*"
                    index = next
                }
                continue
            }

            if char == "?" {
                out += "[^/]"
                index = next
                continue
            }

            out += NSRegularExpression.escapedPattern(for: String(char))
            index = next
        }

        return out
    }

    // MARK: - 校验

    enum Issue: Equatable {
        case emptyPattern(Int)
        case duplicatePattern(String)
        case missingFallback
        case ruleAfterFallback(Int)

        var message: String {
            switch self {
            case .emptyPattern(let number):
                return "第 \(number) 条规则没有填写路径通配"
            case .duplicatePattern(let pattern):
                return "规则 `\(pattern)` 出现了两次，后面的那条永远不会命中"
            case .missingFallback:
                return "缺少 `**` 兜底规则：未被前面规则命中的文件会无处可去"
            case .ruleAfterFallback(let number):
                return "第 \(number) 条规则排在 `**` 兜底之后，永远不会生效"
            }
        }
    }

    /// 供规则编辑器在保存前调用。
    static func validate(_ rules: [AssetRule]) -> [Issue] {
        var issues: [Issue] = []
        var seenPatterns = Set<String>()
        var fallbackIndex: Int?

        for (offset, rule) in rules.enumerated() {
            let number = offset + 1
            let pattern = rule.pattern.trimmingCharacters(in: .whitespaces)
            if pattern.isEmpty {
                issues.append(.emptyPattern(number))
                continue
            }
            if !seenPatterns.insert(pattern.lowercased()).inserted {
                issues.append(.duplicatePattern(pattern))
            }
            if pattern == "**" {
                if fallbackIndex == nil { fallbackIndex = offset }
            } else if let fallback = fallbackIndex, offset > fallback {
                issues.append(.ruleAfterFallback(number))
            }
        }

        if fallbackIndex == nil { issues.append(.missingFallback) }
        return issues
    }
}
