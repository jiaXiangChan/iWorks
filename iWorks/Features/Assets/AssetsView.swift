import SwiftUI

/// 数字资产（功能规格 2.3）：把库里的 `.md` 变成可数、可分类、可回看的资产。
///
/// 三条界面纪律：
/// - 数字全部来自索引，**不补零、不占位**；
/// - 空状态必须解释「为什么空 + 下一步」；
/// - 预览只读，备注只存本地（不写库）。
struct AssetsView: View {
    @EnvironmentObject private var vault: VaultService
    @EnvironmentObject private var config: ConfigStore

    @State private var filter: VaultService.AssetFilter?
    @State private var searchText = ""
    @State private var page = 0
    @State private var records: [AssetRecord] = []
    @State private var total = 0
    @State private var selection: String?
    @State private var detail: AssetRecord?
    @State private var showInspector = false
    @State private var showRules = false
    @State private var showRebuildConfirm = false
    @State private var showSetup = false
    @State private var errorMessage: String?

    private let pageSize = 50

    private var theme: ThemeTokens { .current }
    private var rules: [AssetRule] { vault.rules }
    private var cards: [AssetRule] { vault.stats.categoryCards(from: rules) }

    var body: some View {
        Group {
            switch vault.phase {
            case .unconfigured:
                unconfiguredState
            case .failed(let message):
                failedState(message)
            case .scanning, .ready:
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
        .sheet(isPresented: $showRules) {
            RulesEditorView(rules: rules) { newRules in
                Task { await vault.applyRules(newRules) }
            }
        }
        .sheet(isPresented: $showSetup) {
            VaultSetupView(allowCancel: true, presentedAsSheet: true) {
                showSetup = false
            }
            .environmentObject(vault)
            .environmentObject(config)
        }
        .confirmationDialog(
            "强制全量扫描会重新读取库里所有 Markdown，文件多时耗时较长。备注与配置不受影响。",
            isPresented: $showRebuildConfirm,
            titleVisibility: .visible
        ) {
            Button("开始全量扫描", role: .destructive) {
                Task { await vault.rebuildIndex() }
            }
            Button("取消", role: .cancel) {}
        }
        .task(id: reloadKey) {
            try? await Task.sleep(nanoseconds: 120_000_000)
            load()
        }
    }

    // MARK: - 主内容

    private var content: some View {
        VStack(spacing: 0) {
            header
            metrics
            if case .scanning = vault.phase {
                scanningBanner
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
            }
            categoryStrip
            Divider().overlay(theme.border)
            listHeader
            list
            footer
        }
        .inspector(isPresented: $showInspector) {
            Group {
                if let detail {
                    AssetDetailView(record: detail)
                } else {
                    Text("选一篇 Markdown 查看")
                        .font(.callout)
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .inspectorColumnWidth(min: 340, ideal: 420, max: 620)
        }
        .onChange(of: selection) { _, newValue in
            guard let newValue, let record = records.first(where: { $0.id == newValue }) else { return }
            detail = record
            showInspector = true
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("数字资产")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(vault.vaultURL?.path ?? "还没有选择库")
                    .font(.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .textSelection(.enabled)
            }
            Spacer()
            if let warning = config.loadWarning {
                Label(warning, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
            }
            Button("规则…") { showRules = true }
            Button("换库…") { showSetup = true }
            Button("强制全量扫描") { showRebuildConfirm = true }
                .disabled(vault.phase == .scanning)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            metric(title: "总资产", value: "\(vault.stats.total)", unit: "篇")
            metric(title: "分类", value: "\(cards.filter { vault.stats.count(for: $0.type) > 0 }.count)", unit: "类")
            metric(title: "备注", value: "\(vault.stats.notes)", unit: "条")
            metric(
                title: "最近扫描",
                value: vault.stats.lastScanDate.map { Self.clock.string(from: $0) } ?? "尚未扫描",
                unit: ""
            )
        }
        .padding(.horizontal, 20)
    }

    private func metric(title: String, value: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.structure)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 12)
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(cards) { rule in
                    categoryCard(
                        title: rule.displayName,
                        symbol: rule.symbolName,
                        count: vault.stats.count(for: rule.type),
                        isSelected: filter == .type(rule.type)
                    ) {
                        filter = (filter == .type(rule.type)) ? nil : .type(rule.type)
                        page = 0
                    }
                }
                categoryCard(
                    title: "备注",
                    symbol: "note.text",
                    count: vault.stats.notes,
                    isSelected: filter == .notes
                ) {
                    filter = (filter == .notes) ? nil : .notes
                    page = 0
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 14)
    }

    private func categoryCard(
        title: String,
        symbol: String,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? theme.structureSoft : theme.textSecondary)
                    Spacer()
                    Text("\(count)")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? theme.structure : theme.textPrimary)
                }
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(width: 128, alignment: .leading)
            .background(isSelected ? theme.lavender : theme.card)
            .clipShape(RoundedRectangle(cornerRadius: theme.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusCard, style: .continuous)
                    .stroke(isSelected ? theme.structureSoft.opacity(0.5) : theme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(count == 0 ? "这一类暂时没有文件" : "只看「\(title)」")
    }

    private var listHeader: some View {
        HStack(spacing: 10) {
            Text(currentTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            if filter != nil {
                Button("显示全部") {
                    filter = nil
                    page = 0
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
            }
            Spacer()
            Text("共 \(total) 篇")
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
            TextField("搜索名称或路径", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onChange(of: searchText) { _, _ in page = 0 }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var list: some View {
        if case .scanning = vault.phase, vault.stats.total == 0 {
            ScrollView {
                EmptyStateView(
                    symbol: "arrow.triangle.2.circlepath",
                    title: "正在扫描你的库",
                    message: "扫描只读文件，不会改动任何内容。扫到的文件会一条条出现。"
                )
            }
        } else if vault.stats.total == 0 {
            ScrollView {
                EmptyStateView(
                    symbol: "doc.text.magnifyingglass",
                    title: "这个库里有 0 篇 Markdown",
                    message: "库路径已连上，但没有扫描到 .md 文件。可能是规则把所有文件都归到了「其他」，也可能是选的目录不对。",
                    actions: [
                        EmptyStateAction(title: "检查规则") { showRules = true },
                        EmptyStateAction(title: "重新选择库") { showSetup = true },
                    ]
                )
            }
        } else if records.isEmpty {
            ScrollView {
                EmptyStateView(
                    symbol: "line.3.horizontal.decrease.circle",
                    title: "没有符合条件的资产",
                    message: searchText.isEmpty
                        ? "这一类里暂时没有文件。换一张分类卡，或显示全部。"
                        : "没有名称或路径包含「\(searchText)」的文件。",
                    actions: [
                        EmptyStateAction(title: "显示全部") {
                            filter = nil
                            searchText = ""
                            page = 0
                        },
                    ]
                )
            }
        } else {
            Table(records, selection: $selection) {
                TableColumn("名称") { record in
                    HStack(spacing: 7) {
                        Image(systemName: record.type.symbol)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                        Text(record.name)
                            .lineLimit(1)
                            .foregroundStyle(theme.textPrimary)
                    }
                }
                .width(min: 200, ideal: 320)

                TableColumn("分类") { record in
                    Text(typeName(for: record.type))
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
                .width(80)

                TableColumn("标签") { record in
                    Text(record.tags.prefix(3).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
                .width(min: 90, ideal: 150)

                TableColumn("状态") { record in
                    Text(record.status ?? "—")
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
                .width(64)

                TableColumn("修改时间") { record in
                    Text(Self.clock.string(from: record.modifiedDate))
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                }
                .width(126)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
        }
    }

    private var footer: some View {
        HStack {
            Text(pageText)
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
            Spacer()
            Button("上一页") { page = max(0, page - 1) }
                .disabled(page == 0)
            Button("下一页") { page += 1 }
                .disabled(page + 1 >= pageCount)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(theme.canvas)
    }

    private var scanningBanner: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在扫描库… 列表先显示已有索引，扫描完成后自动刷新。")
                .font(.caption)
                .foregroundStyle(theme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(theme.card)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(theme.border, lineWidth: 1))
    }

    private var unconfiguredState: some View {
        EmptyStateView(
            symbol: "folder.badge.questionmark",
            title: "还没有连接你的库",
            message: "iWorks 不导入、不迁移，只在你已有的 Markdown 文件夹上加一层工作台。选好目录后会立即开始扫描。",
            actions: [EmptyStateAction(title: "选择库文件夹…") { showSetup = true }]
        )
    }

    private func failedState(_ message: String) -> some View {
        VStack(spacing: 14) {
            EmptyStateView(
                symbol: "exclamationmark.triangle",
                title: "资产索引暂不可用",
                message: message,
                actions: [
                    EmptyStateAction(title: "重新选择库") { showSetup = true },
                    EmptyStateAction(title: "重试") { Task { await vault.bootstrap() } },
                ]
            )
        }
    }

    // MARK: - 数据

    private var reloadKey: String {
        let ruleSignature = vault.rules.map { "\($0.pattern):\($0.type.rawValue):\($0.hidden)" }.joined(separator: "|")
        return "\(String(describing: filter))|\(searchText)|\(page)|\(vault.stats.total)|\(vault.stats.lastScanAt)|\(vault.stats.notes)|\(ruleSignature)"
    }

    private var pageCount: Int {
        max(1, Int(ceil(Double(total) / Double(pageSize))))
    }

    private var pageText: String {
        guard total > 0 else { return "" }
        return "第 \(page + 1) / \(pageCount) 页 · 每页 \(pageSize) 篇"
    }

    private var currentTitle: String {
        switch filter {
        case .type(let type): return typeName(for: type)
        case .notes: return "写过备注的资产"
        case nil: return "全部资产"
        }
    }

    private func typeName(for type: AssetType) -> String {
        rules.first(where: { $0.type == type && !$0.isFallback })?.displayName ?? type.displayName
    }

    private func load() {
        do {
            let items = try vault.assets(filter: filter, search: searchText, page: page, pageSize: pageSize)
            let count = try vault.total(filter: filter, search: searchText)

            // 页码越界（删文件、改筛选后）自动回到最后一页，而不是显示空白。
            if items.isEmpty, count > 0, page > 0 {
                page = max(0, Int(ceil(Double(count) / Double(pageSize))) - 1)
                return
            }

            records = items
            total = count
            errorMessage = nil
            if let selection, !items.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()
}
