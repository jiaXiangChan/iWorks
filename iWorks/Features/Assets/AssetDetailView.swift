import SwiftUI

/// 资产详情：只读预览 + 本地备注 + 命中规则。
///
/// 「为什么归到这一类」必须能回答 —— 每篇都能看到命中的是第几条规则（功能规格 2.3）。
struct AssetDetailView: View {
    let record: AssetRecord

    @EnvironmentObject private var vault: VaultService
    @EnvironmentObject private var config: ConfigStore

    @State private var bodyText: String?
    @State private var readFailed = false
    @State private var note = ""
    @State private var loadedNote = ""
    @State private var loaded = false
    @State private var saveState: SaveState = .idle
    @State private var saveTask: Task<Void, Never>?

    private enum SaveState: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    private var theme: ThemeTokens { .current }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                metadata
                ruleRow
                Divider().overlay(theme.border)
                preview
                Divider().overlay(theme.border)
                noteSection
            }
            .padding(18)
        }
        .background(theme.canvas)
        .task(id: record.id) { load() }
    }

    // MARK: - 头

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(record.path)
                .font(.caption2)
                .foregroundStyle(theme.textSecondary)
                .textSelection(.enabled)
                .lineLimit(2)
            HStack(spacing: 8) {
                Button("在编辑器中打开") {
                    AssetActions.openInEditor(record: record, vaultURL: vault.vaultURL)
                }
                Button("在访达中显示") {
                    AssetActions.revealInFinder(record: record, vaultURL: vault.vaultURL)
                }
                Button("复制路径") {
                    AssetActions.copyPath(record: record)
                }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                labeled("分类", typeName)
                labeled("状态", record.status ?? "—")
                labeled("大小", ByteCountFormatter.string(fromByteCount: record.size, countStyle: .file))
                labeled("修改", Self.dayFormatter.string(from: record.modifiedDate))
            }
            if !record.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(record.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2)
                            .foregroundStyle(theme.structureSoft)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.lavender)
                            .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(theme.textSecondary)
            Text(value)
                .font(.caption)
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var ruleRow: some View {
        if let hit = vault.reason(for: record) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption2)
                    .foregroundStyle(theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("这条规则命中")
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary)
                    Text(hit.explanation)
                        .font(.caption)
                        .foregroundStyle(theme.structure)
                        .textSelection(.enabled)
                }
                Spacer()
            }
            .padding(10)
            .background(theme.goldWash.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous))
        }
    }

    // MARK: - 预览

    @ViewBuilder
    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("正文预览（只读）")
                .font(.caption)
                .foregroundStyle(theme.textSecondary)

            if readFailed {
                InlineErrorBanner(message: "读不到这个文件，可能已被移动或正在被其他程序写入。")
            } else if let bodyText {
                if bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("这篇文件没有正文。")
                        .font(.callout)
                        .foregroundStyle(theme.textSecondary)
                } else {
                    MarkdownDocumentView(markdown: bodyText)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    // MARK: - 备注

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("备注")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                Text("只存在本地，不会写回你的库")
                    .font(.caption2)
                    .foregroundStyle(theme.textSecondary.opacity(0.8))
                Spacer()
                switch saveState {
                case .saving:
                    Text("保存中…")
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary)
                case .saved:
                    Text("已保存")
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary)
                case .failed(let message):
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(theme.accent)
                case .idle:
                    EmptyView()
                }
            }

            TextEditor(text: $note)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 90)
                .padding(8)
                .background(theme.card)
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                )
                .onChange(of: note) { _, _ in scheduleSave() }
        }
    }

    // MARK: - 数据

    private func load() {
        loaded = false
        bodyText = nil
        readFailed = false
        note = vault.note(for: record.id) ?? ""
        loadedNote = note
        saveState = .idle

        guard let url = AssetActions.absoluteURL(for: record, vaultURL: vault.vaultURL) else {
            readFailed = true
            loaded = true
            return
        }
        if let text = (try? String(contentsOf: url, encoding: .utf8))
            ?? (try? String(contentsOf: url, encoding: .isoLatin1)) {
            bodyText = Frontmatter.parse(text).body
        } else {
            readFailed = true
        }
        loaded = true
    }

    /// 600ms 防抖：输入过程中不反复写库，停手即落盘（空内容 = 删除备注）。
    private func scheduleSave() {
        guard loaded, note != loadedNote else { return }
        saveTask?.cancel()
        saveState = .saving
        let text = note
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            do {
                try vault.setNote(text, for: record.id)
                loadedNote = text
                saveState = .saved
            } catch {
                saveState = .failed(error.localizedDescription)
            }
        }
    }

    private var typeName: String {
        vault.rules.first { $0.type == record.type && !$0.isFallback }?.displayName
            ?? record.type.displayName
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}
