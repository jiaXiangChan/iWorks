import Foundation

/// Frontmatter 的**只读**解析：拿到字段与正文，不负责写回。
///
/// 写回只发生在「内容中心改 status」那一处，走独立的行级编辑器（写路径 ⑥），
/// 那里要求其余字节不变，与这里的解析口径无关。
enum Frontmatter {

    struct Result: Sendable {
        /// 顶层标量字段（数组按逗号连接成一行存）。
        var fields: [String: String]
        /// 剥离 frontmatter 后的正文（用于 `body_hash`）。
        var body: String
        /// frontmatter 原文（不含首尾 `---` 行），无 frontmatter 时为 nil。
        var raw: String?

        static let empty = Result(fields: [:], body: "", raw: nil)
    }

    /// 解析全文。不做 YAML 全量支持：只认顶层 `key: value`、行内数组与 `- item` 列表。
    static func parse(_ text: String) -> Result {
        let normalized = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = normalized.components(separatedBy: .newlines)

        guard let first = lines.first,
              first.trimmingCharacters(in: .whitespaces) == "---" else {
            return Result(fields: [:], body: normalized, raw: nil)
        }

        // 找闭合行
        var closingIndex: Int?
        var index = 1
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = index
                break
            }
            index += 1
        }
        guard let closing = closingIndex else {
            // 没闭合：不把它当 frontmatter，整篇算正文（宁可少解析，不吞内容）
            return Result(fields: [:], body: normalized, raw: nil)
        }

        let rawLines = Array(lines[1..<closing])
        let bodyLines = Array(lines[(closing + 1)...])
        let body = bodyLines.joined(separator: "\n")

        return Result(
            fields: parseFields(rawLines),
            body: body,
            raw: rawLines.joined(separator: "\n")
        )
    }

    /// 顶层字段解析。嵌套只用于 `tags:` 这类「键 + 缩进列表」写法。
    static func parseFields(_ lines: [String]) -> [String: String] {
        var fields: [String: String] = [:]
        var pendingKey: String?
        var pendingItems: [String] = []

        func flush() {
            if let key = pendingKey, !pendingItems.isEmpty {
                fields[key] = pendingItems.joined(separator: ",")
            }
            pendingKey = nil
            pendingItems = []
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            // 缩进列表项：只归属上一个「无值键」
            if trimmed.hasPrefix("- "), pendingKey != nil {
                pendingItems.append(unquote(String(trimmed.dropFirst(2))))
                continue
            }

            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[trimmed.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !key.contains(" ") else { continue }

            flush()

            let value = String(trimmed[trimmed.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)

            if value.isEmpty {
                pendingKey = key   // 可能是嵌套 map，也可能是列表；只收列表
            } else {
                fields[key] = unquote(flatten(value))
            }
        }
        flush()
        return fields
    }

    /// `[a, b]` → `a,b`；普通值原样。
    private static func flatten(_ value: String) -> String {
        if value.hasPrefix("["), value.hasSuffix("]") {
            let inner = value.dropFirst().dropLast()
            return inner
                .split(separator: ",")
                .map { unquote($0.trimmingCharacters(in: .whitespaces)) }
                .filter { !$0.isEmpty }
                .joined(separator: ",")
        }
        return value
    }

    private static func unquote(_ value: String) -> String {
        var result = value
        if result.count >= 2,
           (result.hasPrefix("\"") && result.hasSuffix("\"")) ||
           (result.hasPrefix("'") && result.hasSuffix("'")) {
            result = String(result.dropFirst().dropLast())
        }
        return result
    }

    /// 标签归一化：`["a", "b"]` / `a, b` / `#a #b` 都收成 `["a", "b"]`。
    static func tags(from fields: [String: String]) -> [String] {
        let raw = fields["tags"] ?? fields["tag"] ?? ""
        return raw
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#\"'")) }
            .filter { !$0.isEmpty }
    }
}
