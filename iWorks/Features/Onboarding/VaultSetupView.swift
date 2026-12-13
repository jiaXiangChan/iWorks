import AppKit
import SwiftUI

/// 选库 + 目录映射确认（功能规格 1.1 的第 2–3 步，最小可用版）。
///
/// 两条硬要求：
/// - 选完目录**立即开始后台扫描**，用户在确认规则时扫描已经在跑；
/// - 规则只提案、不自动写入 —— 用户点「完成」才落到配置。
struct VaultSetupView: View {
    /// 只用于首次启动（无库）；设置里「换库」也可以复用，此时允许取消。
    var allowCancel: Bool = false
    var presentedAsSheet: Bool = false
    /// 已经有一个库时（设置页「按当前库重新识别」），直接跳过选择、进入规则确认。
    var initialURL: URL? = nil
    var onFinished: () -> Void = {}

    @EnvironmentObject private var vault: VaultService
    @EnvironmentObject private var config: ConfigStore
    @Environment(\.dismiss) private var dismiss

    @State private var stage: Stage = .welcome
    @State private var proposal: RuleProposal.Result?
    @State private var draftRules: [AssetRule] = []
    @State private var isProposing = false
    @State private var errorMessage: String?
    @State private var didAutoStart = false

    private enum Stage {
        case welcome
        case confirm
    }

    private var theme: ThemeTokens { .current }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch stage {
                    case .welcome: welcome
                    case .confirm: confirm
                    }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
            }
            Divider().overlay(theme.border)
            footer
        }
        .frame(minWidth: 620, minHeight: 520)
        .background(theme.canvas)
        .onAppear(perform: autoStartIfNeeded)
    }

    /// 设置页带着现有库进来时，跳过选择直接进入规则确认。
    private func autoStartIfNeeded() {
        guard !didAutoStart, let initialURL else { return }
        didAutoStart = true
        adopt(initialURL)
    }

    /// 上次用过的库仍然可读 —— 给一个一键继续的入口，免得每次都要在访达里
    /// 摸进 `~/Library/Mobile Documents`（那个目录在访达里是隐藏的）。
    private var reusableVault: URL? {
        guard let url = config.config.vaultURL, FileAccess.isReachable(url) else { return nil }
        return url
    }

    // MARK: - 欢迎

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("iWorks")
                .font(.system(size: 13, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(theme.textSecondary)

            Text("在你已有的库上加一层")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            Text("不导入、不转换、不搬文件。iWorks 直接读你现在的 Markdown 文件夹，只把「我有什么、做到哪了、今天该干什么」串起来。")
                .font(.system(size: 14))
                .lineSpacing(5)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                bullet("folder", "选一个库文件夹", "Obsidian 库或普通 Markdown 文件夹都行，有两层以上目录结构识别会更准。")
                bullet("magnifyingglass", "立刻开始扫描", "选完不等后面步骤，扫描在后台跑，你继续配置就能看到进度。")
                bullet("square.stack.3d.up", "确认分类规则", "iWorks 会按目录名猜一份映射规则，可以逐条改。文件不会被移动，也不会被改名。")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard()

            if let errorMessage {
                InlineErrorBanner(message: errorMessage)
            }

            HStack(spacing: 10) {
                if let reusable = reusableVault {
                    Button {
                        adopt(reusable)
                    } label: {
                        Label("继续使用这个库", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .keyboardShortcut(.defaultAction)

                    Button("重新选择…") { pickFolder() }
                } else {
                    Button {
                        pickFolder()
                    } label: {
                        Label("选择库文件夹…", systemImage: "folder")
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 4)

            if let path = config.config.vaultPath {
                Text(path)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.head)
            }
        }
    }

    private func bullet(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(theme.structureSoft)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 确认规则

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("确认目录映射")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            if let proposal {
                Text("\(proposal.kind.title) · 扫到 \(proposal.markdownCount) 篇 Markdown")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)
                Text(proposal.kind.note)
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isProposing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在识别目录结构…")
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }

            if case .scanning = vault.phase {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("后台正在扫描库，进度不受影响，可以先确认规则。")
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }

            if let proposal, !proposal.unmatchedDirectories.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("这些目录没命中关键词", systemImage: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                    Text(proposal.unmatchedDirectories.joined(separator: "、"))
                        .font(.caption)
                        .foregroundStyle(theme.textPrimary)
                        .textSelection(.enabled)
                    Text("它们会归到「其他」，不会单独出现在分类卡里。你可以现在改类型，也可以之后在设置里改。")
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(theme.goldWash)
                .clipShape(RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous))
            }

            VStack(spacing: 6) {
                ForEach($draftRules) { $rule in
                    ruleRow(rule: $rule)
                }
            }

            if let errorMessage {
                InlineErrorBanner(message: errorMessage)
            }
        }
    }

    private func ruleRow(rule: Binding<AssetRule>) -> some View {
        let value = rule.wrappedValue
        return HStack(spacing: 10) {
            Image(systemName: value.symbolName)
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary)
                .frame(width: 16)
            Text(value.pattern)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(value.isFallback ? theme.textSecondary : theme.structure)
                .frame(width: 210, alignment: .leading)
            Picker("", selection: rule.type) {
                ForEach(AssetType.ruleSelectable, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .labelsHidden()
            .frame(width: 96)
            TextField("显示名", text: rule.name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 130)
            Spacer()
            if value.isFallback {
                Text("兜底")
                    .font(.caption2)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusControl, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: 10) {
            Button("在访达中查看数据目录") {
                NSWorkspace.shared.open(RuntimePaths.appSupport)
            }
            .buttonStyle(.link)
            .font(.caption)

            Spacer()

            if allowCancel {
                Button("取消") { finish(cancelled: true) }
            }

            switch stage {
            case .welcome:
                if allowCancel {
                    Button("稍后再说") { finish(cancelled: true) }
                }
            case .confirm:
                Button("重新选择…") {
                    stage = .welcome
                    proposal = nil
                }
                Button("完成") { saveRules() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isProposing || draftRules.isEmpty)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - 动作

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "选择"
        panel.message = "选择你已有的 Markdown 库（Obsidian 库或普通文件夹）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        adopt(url)
    }

    private func adopt(_ url: URL) {
        errorMessage = nil
        isProposing = true
        stage = .confirm

        // 不等向导走完：选完目录立刻开始后台扫描（功能规格 1.1 硬要求）
        Task { await vault.adoptVault(url) }

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                RuleProposal.propose(vaultURL: url)
            }.value
            await MainActor.run {
                proposal = result
                draftRules = RulesEditorView.normalize(result.rules)
                isProposing = false
                if !result.hasContent {
                    errorMessage = "这个目录里没有找到 .md 文件（点号开头的目录会被跳过）。如果这是 Obsidian 的容器目录，请选到真正存放笔记的那一层。"
                }
            }
        }
    }

    private func saveRules() {
        let normalized = RulesEditorView.normalize(draftRules)
        let issues = RuleEngine.validate(normalized)
        guard issues.isEmpty else {
            errorMessage = issues.first?.message ?? "规则有问题"
            return
        }
        Task {
            await vault.applyRules(normalized)
            await MainActor.run {
                config.mutate { $0.onboardingCompleted = true }
                finish(cancelled: false)
            }
        }
    }

    private func finish(cancelled: Bool) {
        if cancelled {
            config.mutate { $0.onboardingCompleted = true }
        }
        onFinished()
        if presentedAsSheet { dismiss() }
    }
}
