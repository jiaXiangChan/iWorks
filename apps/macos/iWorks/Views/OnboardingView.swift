import SwiftUI

/// 首次配置引导（PRD APP-006）：在桌面端软件窗口内完成，共三步。
///
/// 1. 确认运行环境自检与旧版本配置（可一键导入旧配置，只读原文件）；
/// 2. 配置 Obsidian Vault：先测试连接，通过后才允许保存（DATA-008）；
/// 3. 汇总并说明开机自启动默认关闭（START-001…004），完成后写引导完成标记。
///
/// 浏览器只作为工作台，不再承载引导或配置界面。
struct OnboardingView: View {
    @ObservedObject var model: AppModel

    @State private var step = 0
    @State private var vaultInput = ""
    @State private var testedPath = ""
    @State private var testReport: DataSourceReport?
    @State private var testPassed = false
    @State private var testing = false
    @State private var finishing = false
    @State private var localError: String?

    private let titles = ["欢迎使用 iWorks", "配置 Obsidian Vault", "准备就绪"]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case 0: welcomeStep
                    case 1: vaultStep
                    default: finishStep
                    }
                    if let error = localError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(minWidth: 640, minHeight: 540)
        .onAppear {
            vaultInput = model.vaultPath
            Task { await model.loadSetup() }
        }
        .onChange(of: vaultInput) { _ in
            if testReport != nil {
                testReport = nil
                testedPath = ""
                testPassed = false
                localError = nil
            }
        }
    }

    // MARK: - 头部 / 底部

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("首次配置引导 · \(step + 1) / \(titles.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(titles[min(step, titles.count - 1)])
                    .font(.title2.bold())
            }
            Spacer()
            Text("v\(model.setup?.version ?? model.systemInfo?.app.version ?? "—")")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            ForEach(0..<titles.count, id: \.self) { index in
                Capsule()
                    .fill(index == step ? Color.accentColor
                          : (index < step ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.22)))
                    .frame(width: 22, height: 4)
            }
            Spacer()
            if step < 2 {
                Button("稍后再说") { model.dismissOnboarding() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            if step > 0 {
                Button("上一步") {
                    step -= 1
                    localError = nil
                }
            }
            Button(nextTitle) { advance() }
                .buttonStyle(.borderedProminent)
                .disabled(nextDisabled)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var nextTitle: String {
        switch step {
        case 0: return "下一步"
        case 1: return "保存并继续"
        default: return "完成"
        }
    }

    private var trimmedInput: String {
        vaultInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nextDisabled: Bool {
        switch step {
        case 1:
            return testing || trimmedInput.isEmpty || !testPassed || testedPath != trimmedInput
        case 2:
            return finishing
        default:
            return false
        }
    }

    // MARK: - 步骤 1：环境与旧配置

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("首次配置引导共三步：确认运行环境与旧数据 → 指定 Obsidian Vault → 完成。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                summaryTile(label: "软件版本", value: "v\(model.setup?.version ?? model.systemInfo?.app.version ?? "—")")
                summaryTile(label: "启动次数", value: "第 \(model.setup?.bootCount ?? 1) 次")
                summaryTile(label: "初始化", value: model.setup?.initCompletedAt == nil ? "进行中" : "已完成")
            }

            card {
                HStack {
                    Text("运行环境自检").font(.headline)
                    Spacer()
                    if let checks = model.checks ?? model.setup?.checks {
                        Text("\(checks.summary.ok)/\(checks.summary.total) 通过")
                            .font(.caption)
                            .foregroundStyle(checks.ok ? .green : .orange)
                    }
                }
                if let checks = model.checks ?? model.setup?.checks {
                    ForEach(checks.items) { item in
                        checkRow(item)
                    }
                    if let fails = checks.items.first(where: \.isFailure) {
                        Text("存在未通过项（\(fails.label)）；你可以继续使用软件，稍后在「设置 › 运行环境」重新检测。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("正在读取自检结果…").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("重新检测") { Task { await model.rerunChecks() } }
                        .disabled(model.setupBusy || model.state.isBusy)
                    Spacer()
                }
            }

            card {
                HStack {
                    Text("旧版本配置").font(.headline)
                    Spacer()
                    if model.setup?.legacy.detected == true {
                        Text("检测到").font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("未发现").font(.caption).foregroundStyle(.secondary)
                    }
                }
                legacyContent
            }
        }
    }

    @ViewBuilder
    private var legacyContent: some View {
        if let legacy = model.setup?.legacy {
            if legacy.detected, let source = legacy.source {
                InfoLine(label: "旧配置", value: source.configFile ?? "—", mono: true)
                InfoLine(label: "旧数据目录", value: source.dataDir, mono: true)
                InfoLine(label: "修改时间", value: source.modifiedAt ?? "—", mono: true)
                let present = (source.sections ?? []).filter(\.exists).map(\.label)
                InfoLine(label: "已有内容", value: present.isEmpty ? "—" : present.joined(separator: "、"))
                Button("导入旧配置") { Task { await model.importLegacyConfig() } }
                    .disabled(model.setupBusy || model.state.isBusy)
                if let result = model.legacyImport {
                    Text(result.applied
                         ? "已导入 \(result.plan?.mapped.count ?? 0) 项，原文件未被修改。"
                         : (result.reason ?? "旧配置中没有可迁移字段"))
                        .font(.caption)
                        .foregroundStyle(result.applied ? .green : .secondary)
                    if result.applied {
                        ForEach(Array((result.plan?.mapped ?? []).enumerated()), id: \.offset) { _, item in
                            Text("\(item.label ?? item.field)：\(item.field)\(item.adjusted.map { " · \($0)" } ?? "")")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let restart = result.requiresRestart, !restart.isEmpty {
                        Text("需重启服务后生效：\(restart.joined(separator: "、"))")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            } else {
                Text(legacy.note ?? "未发现旧版本配置，将从全新配置开始。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("正在扫描旧版本配置…").font(.caption).foregroundStyle(.secondary)
        }
        Text("只读取旧版本配置，不修改原文件，也不移动 Obsidian 文件；仅导入当前版本支持的项目。")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func checkRow(_ item: SetupCheck) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(item.isFailure ? Color.red : (item.isWarning ? Color.orange : Color.green))
                .frame(width: 7, height: 7)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(.callout)
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if !item.hint.isEmpty {
                    Text(item.hint).font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            Text(item.statusTitle).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - 步骤 2：Vault 路径

    private var vaultStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("指定 Obsidian Vault 的文件夹路径。iWorks 只读取该目录下的 Markdown 与素材，不会移动、改名或删除原始文件。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            card {
                Text("Vault 路径").font(.headline)
                PathPickerField(
                    placeholder: "点击打开访达，选择 Obsidian Vault 文件夹",
                    path: vaultInput
                ) {
                    chooseVaultFolder()
                }
                HStack(spacing: 8) {
                    Button(testing ? "检测中…" : "测试连接") { Task { await testVault() } }
                        .disabled(testing || trimmedInput.isEmpty)
                    if testPassed {
                        Label("已通过检测", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }
                if let report = testReport {
                    Divider()
                    InfoLine(label: "路径", value: report.path, mono: true)
                    InfoLine(label: "存在 / 目录", value: "\(report.exists ? "是" : "否") / \(report.isDir ? "是" : "否")")
                    InfoLine(label: "读取 / 写入", value: "\(report.readable ? "可读" : "不可读") / \(report.writable ? "可写" : "只读")")
                    InfoLine(label: "Markdown 文件", value: report.mdFiles.map { "\($0)\(report.truncated ? "+" : "") 篇" } ?? "—")
                    InfoLine(label: "结论", value: report.isUsable ? "可用" : (report.error ?? "不可用"))
                }
            }

            Text("请先点「测试连接」并通过，再保存并继续。目录暂时不可访问时会给出提示，但不会影响其他功能；也可以点「稍后再说」，稍后在「设置 › 数据源」中继续配置。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 步骤 3：完成

    private var finishStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("必要配置已就绪，可以在浏览器中打开工作台开始使用。")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                summaryTile(label: "运行环境", value: (model.checks?.ok ?? false) ? "自检通过" : "有未通过项")
                summaryTile(label: "Vault", value: model.vaultPath.isEmpty ? "尚未配置" : model.vaultPath)
                summaryTile(label: "访问地址", value: model.workbenchURL.absoluteString)
            }

            card {
                Text("开机自启动").font(.headline)
                Text("默认不开启。需要随系统登录自动启动时，可在「设置 › 权限」中打开「登录时自动启动」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let onboarding = model.setup?.onboarding, onboarding.completed {
                card {
                    Text("引导已完成").font(.headline)
                    Text("重新打开引导不会重置首次完成时间（\(onboarding.completedAt ?? "—")）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 动作

    @MainActor
    private func chooseVaultFolder() {
        let current = vaultInput.trimmingCharacters(in: .whitespacesAndNewlines)
        var start: URL?
        for raw in [current, model.vaultPath] where start == nil {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let expanded = (trimmed as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
               isDirectory.boolValue {
                start = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        if start == nil {
            start = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        }
        guard let url = FolderPicker.chooseFolder(
            title: "选择 Obsidian Vault 文件夹",
            message: "iWorks 只读取你选择的目录，不会移动、改名或删除原始笔记。",
            startingAt: start
        ) else { return }
        vaultInput = url.path
    }

    private func advance() {
        switch step {
        case 0:
            localError = nil
            step = 1
        case 1:
            Task { await saveVault() }
        default:
            Task { await finish() }
        }
    }

    private func testVault() async {
        let path = trimmedInput
        guard !path.isEmpty else {
            localError = "请先选择 Obsidian Vault 文件夹"
            return
        }
        testing = true
        defer { testing = false }
        let report = await model.testDataSource(path)
        testReport = report
        testedPath = path
        testPassed = report?.isUsable == true
        localError = testPassed ? nil : (report?.error ?? "路径未通过检测，请修正后再继续")
    }

    private func saveVault() async {
        let path = trimmedInput
        guard testPassed, testedPath == path else {
            localError = "请先测试连接并通过后再继续"
            return
        }
        if await model.saveVaultPath(path) {
            localError = nil
            step = 2
        } else {
            localError = model.lastError ?? "保存 Vault 路径失败"
        }
    }

    private func finish() async {
        finishing = true
        defer { finishing = false }
        if await model.completeOnboarding() {
            model.dismissOnboarding()
            model.openMainWindow()
        } else {
            localError = model.lastError ?? "完成配置引导失败"
        }
    }

    // MARK: - 小部件

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
            )
    }

    private func summaryTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct InfoLine: View {
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 10)
            Text(value)
                .font(mono ? .system(.caption, design: .monospaced) : .caption)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
