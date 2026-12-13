import Foundation

/// 配置文件的迷你 YAML 解析器。
///
/// 只覆盖 `config/user.yaml` 实际用到的子集：嵌套 map、`- ` 列表、列表项里的 map、
/// 行内 `[a, b]`、引号字符串、`#` 注释。不追求通用 YAML 兼容 —— 目标是
/// 「用户手改一个值不会把整份配置读废」。写入走 `UserConfig.serialize()` 的显式输出，
/// 保证键序稳定、diff 好看。
enum YAMLCodec {

    indirect enum Node {
        case scalar(String)
        case map([String: Node])
        case list([Node])

        var string: String? {
            if case .scalar(let value) = self { return value }
            return nil
        }

        var bool: Bool? {
            guard let value = string?.lowercased() else { return nil }
            if ["true", "yes", "on", "1"].contains(value) { return true }
            if ["false", "no", "off", "0"].contains(value) { return false }
            return nil
        }

        var int: Int? { string.flatMap { Int($0) } }

        var list: [Node]? {
            if case .list(let items) = self { return items }
            return nil
        }

        var map: [String: Node]? {
            if case .map(let values) = self { return values }
            return nil
        }

        subscript(key: String) -> Node? { map?[key] }
    }

    private struct Line {
        let indent: Int
        let text: String
        let number: Int
    }

    static func parse(_ text: String) -> Node {
        let lines = tokenize(text)
        guard !lines.isEmpty else { return .map([:]) }
        var index = 0
        return parseBlock(lines, &index, indent: lines[0].indent)
    }

    // MARK: - 词法

    private static func tokenize(_ text: String) -> [Line] {
        var result: [Line] = []
        for (offset, raw) in text.components(separatedBy: .newlines).enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed == "---" || trimmed == "..." { continue }

            var indent = 0
            for char in raw {
                if char == " " { indent += 1 }
                else if char == "\t" { indent += 2 }
                else { break }
            }
            result.append(Line(indent: indent, text: trimmed, number: offset + 1))
        }
        return result
    }

    // MARK: - 语法

    private static func parseBlock(_ lines: [Line], _ index: inout Int, indent: Int) -> Node {
        guard index < lines.count else { return .map([:]) }

        if lines[index].text.hasPrefix("-") {
            return parseList(lines, &index, indent: indent)
        }
        return parseMap(lines, &index, indent: indent)
    }

    private static func parseMap(_ lines: [Line], _ index: inout Int, indent: Int) -> Node {
        var values: [String: Node] = [:]

        while index < lines.count {
            let line = lines[index]
            if line.indent < indent { break }
            if line.indent > indent {
                // 缩进比当前层级深却不属于任何键：跳过，不让一行脏数据毁掉整份配置
                index += 1
                continue
            }
            if line.text.hasPrefix("-") { break }

            guard let colon = line.text.firstIndex(of: ":") else {
                index += 1
                continue
            }

            let key = String(line.text[line.text.startIndex..<colon])
                .trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else {
                index += 1
                continue
            }

            let rest = String(line.text[line.text.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
            index += 1

            if rest.isEmpty {
                // 嵌套块：下一行缩进更深才有子结构
                if index < lines.count, lines[index].indent > indent {
                    values[key] = parseBlock(lines, &index, indent: lines[index].indent)
                } else {
                    values[key] = .scalar("")
                }
            } else if rest.hasPrefix("[") {
                values[key] = parseInlineList(rest)
            } else {
                values[key] = .scalar(unquote(rest))
            }
        }

        return .map(values)
    }

    private static func parseList(_ lines: [Line], _ index: inout Int, indent: Int) -> Node {
        var items: [Node] = []

        while index < lines.count {
            let line = lines[index]
            if line.indent < indent { break }
            if line.indent > indent {
                index += 1
                continue
            }
            guard line.text.hasPrefix("-") else { break }

            let content = String(line.text.dropFirst()).trimmingCharacters(in: .whitespaces)
            index += 1

            if content.isEmpty {
                if index < lines.count, lines[index].indent > indent {
                    items.append(parseBlock(lines, &index, indent: lines[index].indent))
                } else {
                    items.append(.scalar(""))
                }
                continue
            }

            // `- key: value` → 一个 map 项，后续同项字段缩进更深
            if let colon = content.firstIndex(of: ":"),
               !content.hasPrefix("\""), !content.hasPrefix("'") {
                let key = String(content[content.startIndex..<colon]).trimmingCharacters(in: .whitespaces)
                let rest = String(content[content.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                var map: [String: Node] = [:]
                map[key] = rest.isEmpty ? .scalar("") : .scalar(unquote(rest))

                if index < lines.count, lines[index].indent > indent {
                    if case .map(let nested) = parseMap(lines, &index, indent: lines[index].indent) {
                        for (k, v) in nested { map[k] = v }
                    }
                }
                items.append(.map(map))
            } else {
                items.append(.scalar(unquote(content)))
            }
        }

        return .list(items)
    }

    private static func parseInlineList(_ raw: String) -> Node {
        guard raw.hasPrefix("["), raw.hasSuffix("]") else { return .scalar(unquote(raw)) }
        let inner = raw.dropFirst().dropLast()
        let items = inner
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { unquote($0.trimmingCharacters(in: .whitespaces)) }
            .map { Node.scalar($0) }
        return .list(items)
    }

    static func unquote(_ raw: String) -> String {
        var value = raw
        if let hash = unquotedCommentIndex(value) {
            value = String(value[value.startIndex..<hash]).trimmingCharacters(in: .whitespaces)
        }
        if value.count >= 2,
           (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
           (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    /// 行尾注释：只在 ` #` 之后才算，避免把路径里的 `#` 当注释。
    private static func unquotedCommentIndex(_ value: String) -> String.Index? {
        var previous: Character = " "
        for index in value.indices {
            let char = value[index]
            if char == "#", previous == " " {
                return index
            }
            previous = char
        }
        return nil
    }
}
