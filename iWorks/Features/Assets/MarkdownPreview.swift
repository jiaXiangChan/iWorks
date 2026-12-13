import SwiftUI

/// 只读 Markdown 预览。
///
/// 不做完整 CommonMark：只覆盖笔记里真实出现的块（标题 / 段落 / 列表 / 引用 / 代码 / 分隔线 / 图片），
/// 行内用 `AttributedString(markdown:)` 处理加粗、斜体、行内代码与链接。
/// **只读**——资产模块永不写库正文，所以这里连编辑入口都不给。
struct MarkdownDocumentView: View {
    let markdown: String

    private var blocks: [MarkdownBlock] { MarkdownBlock.parse(markdown) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block.kind {
        case .heading(let level, let text):
            Text(inline(text))
                .font(.system(size: headingSize(level), weight: level <= 2 ? .semibold : .medium))
                .foregroundStyle(ThemeTokens.current.textPrimary)
                .padding(.top, level == 1 ? 6 : 2)

        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: 14))
                .lineSpacing(5)
                .foregroundStyle(ThemeTokens.current.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

        case .bullet(let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(ThemeTokens.current.structureSoft)
                    .frame(width: 18, alignment: .trailing)
                Text(inline(text))
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                Rectangle()
                    .fill(ThemeTokens.current.structureSoft.opacity(0.35))
                    .frame(width: 2)
                Text(inline(text))
                    .font(.system(size: 14))
                    .italic()
                    .foregroundStyle(ThemeTokens.current.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .code(let text):
            Text(text)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(ThemeTokens.current.structure)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ThemeTokens.current.lavender)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

        case .rule:
            Rectangle()
                .fill(ThemeTokens.current.border)
                .frame(height: 1)
                .padding(.vertical, 4)

        case .image(let alt):
            Label(alt.isEmpty ? "图片" : "图片：\(alt)", systemImage: "photo")
                .font(.caption)
                .foregroundStyle(ThemeTokens.current.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(ThemeTokens.current.canvas)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 20
        case 2: return 17
        case 3: return 15
        default: return 14
        }
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

/// 块级解析。纯逻辑，可单测。
struct MarkdownBlock: Identifiable {
    enum Kind: Equatable {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String, String)
        case quote(String)
        case code(String)
        case rule
        case image(String)
    }

    let id: Int
    let kind: Kind

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var buffer: [String] = []
        var quoteBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCode = false
        var index = 0

        func flushParagraph() {
            guard !buffer.isEmpty else { return }
            blocks.append(MarkdownBlock(id: blocks.count, kind: .paragraph(buffer.joined(separator: " "))))
            buffer.removeAll()
        }

        func flushQuote() {
            guard !quoteBuffer.isEmpty else { return }
            blocks.append(MarkdownBlock(id: blocks.count, kind: .quote(quoteBuffer.joined(separator: " "))))
            quoteBuffer.removeAll()
        }

        func flushCode() {
            blocks.append(MarkdownBlock(id: blocks.count, kind: .code(codeBuffer.joined(separator: "\n"))))
            codeBuffer.removeAll()
        }

        for raw in text.components(separatedBy: .newlines) {
            index += 1
            let line = raw.replacingOccurrences(of: "\t", with: "    ")

            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    flushCode()
                    inCode = false
                } else {
                    flushParagraph()
                    flushQuote()
                    inCode = true
                }
                continue
            }
            if inCode {
                codeBuffer.append(line)
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                flushQuote()
                blocks.append(MarkdownBlock(id: blocks.count, kind: .rule))
                continue
            }

            if let heading = headingText(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(MarkdownBlock(id: blocks.count, kind: .heading(heading.level, heading.text)))
                continue
            }

            if trimmed.hasPrefix("> ") || trimmed == ">" {
                flushParagraph()
                quoteBuffer.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }

            if let bullet = bulletText(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(MarkdownBlock(id: blocks.count, kind: .bullet(bullet.marker, bullet.text)))
                continue
            }

            if let image = imageAlt(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(MarkdownBlock(id: blocks.count, kind: .image(image)))
                continue
            }

            flushQuote()
            buffer.append(trimmed)
        }

        if inCode { flushCode() }
        flushParagraph()
        flushQuote()
        return blocks
    }

    private static func headingText(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        var rest = Substring(line)
        while rest.hasPrefix("#") {
            level += 1
            rest = rest.dropFirst()
        }
        guard level > 0, level <= 6, rest.hasPrefix(" ") else { return nil }
        return (level, String(rest.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    private static func bulletText(_ line: String) -> (marker: String, text: String)? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return ("•", String(line.dropFirst(2)))
        }
        // 有序列表：1. / 2)
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let rest = line.dropFirst(digits.count)
        if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
            return ("\(digits).", String(rest.dropFirst(2)))
        }
        return nil
    }

    private static func imageAlt(_ line: String) -> String? {
        if line.hasPrefix("![[") {
            return String(line.dropFirst(3).prefix { $0 != "]" })
        }
        if line.hasPrefix("!["), let close = line.firstIndex(of: "]") {
            return String(line[line.index(line.startIndex, offsetBy: 2)..<close])
        }
        return nil
    }
}
