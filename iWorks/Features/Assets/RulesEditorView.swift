import SwiftUI

/// 规则编辑（行式编辑器，功能规格 2.3 / 设置页「目录映射规则」共用）。
///
/// 两条硬约束在这里落地：
/// - 顺序 = 匹配顺序，第一条命中生效 → 提供上移 / 下移；
/// - 末尾固定 `**` 兜底，不允许追加到兜底之后 → 兜底行不可删除、不可下移，新增一律插在兜底之前。
struct RulesEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: VaultService

    @State private var draft: [AssetRule]
    @State private var issues: [RuleEngine.Issue] = []
    @State private var isProposing = false
    @State private var showReproposeConfirm = false

    let onSave: ([AssetRule]) -> Void

    init(rules: [AssetRule], onSave: @escaping ([AssetRule]) -> Void) {
        _draft = State(initialValue: RulesEditorView.normalize(rules))
        self.onSave = onSave
    }

    private var theme: ThemeTokens { .current }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(theme.border)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach($draft) { $rule in
                        row(rule: $rule)
                    }
                }
                .padding(16)
            }
            if !issues.isEmpty {
                Divider().overlay(theme.border)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Text("• " + issue.message)
                            .font(.caption)
                            .foregroundStyle(theme.accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            Divider().overlay(theme.border)
            footer
        }
        .frame(width: 760, height: 520)
        .background(theme.canvas)
        .confirmationDialog(
            "重新提案会用库的目录结构覆盖你现在的改动。",
            isPresented: $showReproposeConfirm,
            titleVisibility: .visible
        ) {
            Button("覆盖并重新提案", role: .destructive) { repropose() }
            Button("取消", role: .cancel) {}
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("目录映射规则")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            Text("自上而下第一条命中生效。路径通配支持 `*`（单层）、`**`（跨层）、`?`（单字符），相对库根。前 \(draft.count - 1) 条可调序，末尾 `**` 是兜底。")
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func row(rule: Binding<AssetRule>) -> some View {
        let value = rule.wrappedValue
        let index = draft.firstIndex(where: { $0.id == value.id }) ?? 0
        let isFallback = value.isFallback

        return HStack(spacing: 8) {
            TextField("路径通配，如 10_Wiki/**", text: rule.pattern)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .disabled(isFallback)

            Picker("", selection: rule.type) {
                ForEach(AssetType.ruleSelectable, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .labelsHidden()
            .frame(width: 96)

            TextField("显示名（可留空）", text: rule.name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 130)

            Toggle("隐藏", isOn: rule.hidden)
                .toggleStyle(.checkbox)
                .font(.caption)

            Spacer(minLength: 0)

            if isFallback {
                Text("兜底")
                    .font(.caption2)
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.canvas)
                    .clipShape(Capsule())
            } else {
                Button {
                    move(from: index, offset: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button {
                    move(from: index, offset: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .disabled(index >= draft.count - 2)

                Button {
                    remove(at: index)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(theme.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isFallback ? theme.canvas : theme.card)
        .clipShape(RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("添加规则") { addRule() }
            Button("按库结构重新提案") { showReproposeConfirm = true }
                .disabled(vault.vaultURL == nil || isProposing)
            if isProposing {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("取消") { dismiss() }
            Button("保存并重分类") { save() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    // MARK: - 编辑

    private func addRule() {
        let fallbackIndex = draft.firstIndex(where: \.isFallback) ?? draft.count
        draft.insert(AssetRule(pattern: "", type: .knowledge, seq: (fallbackIndex + 1) * 10), at: fallbackIndex)
    }

    private func remove(at index: Int) {
        guard draft.indices.contains(index), !draft[index].isFallback else { return }
        draft.remove(at: index)
    }

    private func move(from index: Int, offset: Int) {
        // 兜底永远最后：可移动范围截止到倒数第二条
        let target = index + offset
        guard draft.indices.contains(target), target < draft.count - 1, target >= 0 else { return }
        guard !draft[target].isFallback else { return }
        draft.swapAt(index, target)
    }

    // MARK: - 保存

    private func save() {
        let normalized = Self.normalize(draft)
        issues = RuleEngine.validate(normalized)
        guard issues.isEmpty else { return }
        onSave(normalized)
        dismiss()
    }

    /// 补兜底、剔除重复兜底、按顺序重排 seq。
    static func normalize(_ rules: [AssetRule]) -> [AssetRule] {
        var body = rules.filter { !$0.isFallback }
        if body.isEmpty {
            body = [AssetRule(pattern: "**/*.md", type: .other, name: "Markdown")]
        }
        for index in body.indices {
            body[index].seq = (index + 1) * 10
        }
        body.append(AssetRule.fallback(seq: (body.count + 1) * 10))
        return body
    }

    private func repropose() {
        guard let vaultURL = vault.vaultURL else { return }
        isProposing = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                RuleProposal.propose(vaultURL: vaultURL)
            }.value
            await MainActor.run {
                draft = Self.normalize(result.rules)
                issues = []
                isProposing = false
            }
        }
    }
}
