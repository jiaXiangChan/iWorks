import Darwin
import SwiftUI

// MARK: - 数据源

/// 计算文件夹相对 Vault 的路径（如 `40_System` 或 `archive/old`）；Vault 根返回空串，Vault 外回落目录名。
private func relativePathToVault(_ url: URL, vaultPath raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return url.lastPathComponent }
    let vaultPath = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        .standardizedFileURL.path
    let targetPath = url.standardizedFileURL.path
    guard targetPath != vaultPath else { return "" }
    let prefix = vaultPath.hasSuffix("/") ? vaultPath : vaultPath + "/"
    if targetPath.hasPrefix(prefix) {
        return String(targetPath.dropFirst(prefix.count))
    }
    return url.lastPathComponent
}

/// 「数据源」：Obsidian Vault、资产分类规则、忽略目录、日历同步与轮询间隔。
struct DataSourcesPage: View {
    @ObservedObject var model: AppModel
    @State private var testing = false
    @State private var saving = false
    @State private var showingRuleSheet = false

    private var trimmedVault: String {
        model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var vaultReport: DataSourceReport? {
        guard let report = model.dataSourceReport, report.path == trimmedVault else { return nil }
        return report
    }

    var body: some View {
        PageScroll {
            PageHeader(
                "数据源",
                subtitle: "配置 Obsidian Vault、资产分类规则、忽略目录、日历同步与轮询间隔。"
            ) {
                Button {
                    Task {
                        saving = true
                        await model.saveWorkspaceConfig()
                        saving = false
                    }
                } label: {
                    Text(saving ? "保存中…" : "保存配置")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.state.isActive || saving)
            }

            vaultCard
            assetRulesCard
            ignoreDirsCard
            calendarSyncCard
            pollingCard

            if let notice = model.configNotice {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(notice)
                        .font(.system(size: 12))
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let error = model.lastError {
                ErrorCallout(text: error)
            }
        }
        .task {
            await model.refreshPermissions()
            await model.loadAssetRules()
        }
        .sheet(isPresented: $showingRuleSheet) {
            AddAssetRuleSheet(model: model)
        }
    }

    // MARK: Vault

    private var vaultCard: some View {
        Card(title: "Obsidian Vault", icon: "folder") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Vault 文件夹")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    PathPickerField(
                        placeholder: "点击打开访达，选择 Obsidian Vault 文件夹",
                        path: model.vaultPath
                    ) {
                        chooseVaultFolder()
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        Task {
                            testing = true
                            await model.testDataSource()
                            testing = false
                        }
                    } label: {
                        Label(testing ? "检测中…" : "测试连接", systemImage: "waveform.path.ecg")
                    }
                    .buttonStyle(.bordered)
                    .disabled(trimmedVault.isEmpty || testing)

                    Spacer(minLength: 0)
                }

                if let report = vaultReport {
                    InsetBox {
                        VStack(spacing: 8) {
                            KVRow(label: "路径", value: report.path, mono: true)
                            KVRow(
                                label: "存在 / 目录",
                                value: "\(report.exists ? "是" : "否") / \(report.isDir ? "是" : "否")"
                            )
                            KVRow(
                                label: "读取 / 写入",
                                value: "\(report.readable ? "可读" : "不可读") / \(report.writable ? "可写" : "只读")"
                            )
                            KVRow(
                                label: "Markdown",
                                value: report.mdFiles.map { "\($0)\(report.truncated ? "+" : "") 篇" } ?? "—"
                            )
                            KVRow(
                                label: "结论",
                                value: report.isUsable ? "可用" : (report.error ?? "不可用"),
                                valueColor: report.isUsable ? .green : .red
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: 资产分类规则

    private var assetRulesCard: some View {
        Card(title: "资产分类规则", icon: "tag") {
            VStack(alignment: .leading, spacing: 12) {
                if model.assetRules.isEmpty {
                    Text("尚未读取到分类规则")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(model.assetRules.enumerated()), id: \.offset) { index, rule in
                            HStack(alignment: .center, spacing: 10) {
                                Text(rule.displayIcon)
                                    .font(.system(size: 15))
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(rule.displayName)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Text("优先级 \(rule.order)")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(rule.folderPath)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                if !rule.isCatchAll {
                                    Button("移除") {
                                        Task { await model.removeAssetRule(at: index) }
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(BrandTheme.accent)
                                }
                            }
                            .padding(.vertical, 7)
                            if index < model.assetRules.count - 1 {
                                Divider().opacity(0.6)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        model.clearMessages()
                        showingRuleSheet = true
                    } label: {
                        Label("添加分类规则", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.state.isActive)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: 访达选择

    @MainActor
    private func chooseVaultFolder() {
        let current = model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = existingDirectory(current)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let url = FolderPicker.chooseFolder(
            title: "选择 Obsidian Vault 文件夹",
            message: "iWorks 只读取你选择的目录，不会移动、改名或删除原始笔记。",
            startingAt: start
        ) else { return }
        model.vaultPath = url.path
    }

    // MARK: 忽略目录

    private var ignoreDirsCard: some View {
        Card(title: "忽略目录", icon: "eye.slash") {
            VStack(alignment: .leading, spacing: 12) {
                if model.ignoreDirs.isEmpty {
                    Text("未设置忽略目录")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(model.ignoreDirs.enumerated()), id: \.offset) { index, dir in
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .font(.system(size: 12))
                                    .foregroundStyle(BrandTheme.accent)
                                Text(dir)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                Spacer(minLength: 8)
                                Button("移除") {
                                    model.ignoreDirs.removeAll { $0 == dir }
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(BrandTheme.accent)
                            }
                            .padding(.vertical, 7)
                            if index < model.ignoreDirs.count - 1 {
                                Divider().opacity(0.6)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        chooseIgnoreFolders()
                    } label: {
                        Label("添加忽略目录", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @MainActor
    private func chooseIgnoreFolders() {
        let vault = existingDirectory(model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines))
        let start = vault
            ?? existingDirectory(model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let urls = FolderPicker.chooseFolders(
            title: "选择忽略目录",
            message: "选择不需要进入资产中心索引的文件夹，可多选。",
            startingAt: start
        )
        guard !urls.isEmpty else { return }
        for url in urls {
            let item = relativeIgnorePath(for: url)
            if !item.isEmpty, !model.ignoreDirs.contains(item) {
                model.ignoreDirs.append(item)
            }
        }
    }

    /// 忽略目录优先保存为 Vault 内相对路径（如 `40_System` 或 `archive/old`），Vault 外目录回落目录名。
    private func relativeIgnorePath(for url: URL) -> String {
        relativePathToVault(url, vaultPath: model.vaultPath)
    }

    // MARK: 日历同步

    private var calendarSyncCard: some View {
        Card(title: "日历同步", icon: "calendar") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    StatusChip(
                        text: model.calendarNames.isEmpty ? "同步全部日历" : "已选 \(model.calendarNames.count) 个日历",
                        tint: model.calendarNames.isEmpty ? .secondary : .green
                    )
                    Spacer(minLength: 0)
                }

                if !model.calendarPermission.isUsable {
                    Text(model.calendarPermission.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    CaptionNote(text: model.calendarPermission.guidance)
                    HStack(spacing: 8) {
                        if model.calendarPermission.canRequest {
                            Button("申请日历权限") {
                                Task { await model.requestCalendarAccess() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if model.calendarPermission.needsSystemSettings {
                            Button("打开系统设置") {
                                CalendarManager.openSystemSettings()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button("重新检测") {
                            Task { await model.refreshPermissions() }
                        }
                        .buttonStyle(.bordered)
                        Spacer(minLength: 0)
                    }
                } else {
                    let options = calendarOptions
                    if options.isEmpty {
                        Text("尚未读取到系统日历")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(options, id: \.self) { name in
                                Toggle(isOn: calendarBinding(name)) {
                                    Text(name)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.primary)
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            model.refreshSystemCalendars()
                        } label: {
                            Label("刷新日历列表", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var calendarOptions: [String] {
        var names = model.systemCalendars
        for name in model.calendarNames where !names.contains(name) {
            names.append(name)
        }
        return names
    }

    private func calendarBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { model.calendarNames.contains(name) },
            set: { enabled in
                if enabled {
                    if !model.calendarNames.contains(name) {
                        model.calendarNames.append(name)
                    }
                } else {
                    model.calendarNames.removeAll { $0 == name }
                }
            }
        )
    }

    private func existingDirectory(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        let expanded = (raw as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    // MARK: 轮询

    private var pollingCard: some View {
        Card(title: "轮询与刷新", icon: "clock") {
            VStack(alignment: .leading, spacing: 12) {
                pollingRow(
                    label: "资料检查间隔（秒）",
                    note: "检查资料变更的频率",
                    value: $model.vaultPollSeconds
                )
                Divider()
                pollingRow(
                    label: "页面自动刷新（秒）",
                    note: "页面内容自动更新的间隔",
                    value: $model.autoRefreshSeconds
                )
            }
        }
    }

    private func pollingRow(label: String, note: String, value: Binding<Int>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 68)
                .multilineTextAlignment(.trailing)
            Text("秒")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 环境配置

/// 「环境配置」：监听端口、首次配置引导状态、首次启动记录与八项自检。
struct EnvironmentPage: View {
    @ObservedObject var model: AppModel

    private var canAct: Bool { model.state.isActive && !model.setupBusy }

    private var onboardingCompleted: Bool {
        model.setup?.onboarding?.completed == true
    }

    var body: some View {
        PageScroll {
            PageHeader(
                "环境配置",
                subtitle: "监听端口与运行环境自检。"
            ) {
                Button {
                    model.openLogViewer()
                } label: {
                    Label("查看日志", systemImage: "doc.text")
                }
                .buttonStyle(.bordered)
                .disabled(!model.state.isActive)

                Button {
                    Task { await model.loadSetup() }
                } label: {
                    Label("重新读取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!model.state.isActive)
            }

            portCard
            onboardingCard
            firstBootCard
            checksCard

            if let error = model.lastError {
                ErrorCallout(text: error)
            }
        }
        .task {
            await model.loadSetup()
        }
    }

    // MARK: 监听端口

    private var portCard: some View {
        Card(title: "监听端口", icon: "network") {
            VStack(alignment: .leading, spacing: 12) {
                KVRow(
                    label: "监听地址",
                    value: model.status.map { "\($0.host):\($0.port)" } ?? "127.0.0.1:\(model.port)",
                    mono: true
                )

                Divider()

                HStack(spacing: 8) {
                    Text("监听端口")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    TextField("端口", value: $model.port, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 74)
                        .multilineTextAlignment(.trailing)
                    Button("应用并重启") {
                        Task { await model.applyPort() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.state.isBusy)
                }
            }
        }
    }

    // MARK: 首次配置引导

    private var onboardingCard: some View {
        Card(title: "首次配置引导", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    StatusChip(
                        text: onboardingCompleted ? "已完成" : "未完成",
                        tint: onboardingCompleted ? .green : .orange
                    )
                    Spacer(minLength: 0)
                }

                if let onboarding = model.setup?.onboarding, onboarding.completed {
                    VStack(spacing: 8) {
                        KVRow(label: "完成时间", value: AppFormat.dateTime(onboarding.completedAt), mono: true)
                        KVRow(label: "完成来源", value: onboarding.source ?? "—", mono: true)
                    }
                }

                HStack(spacing: 8) {
                    Button("打开首次配置引导") { model.presentOnboarding() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canAct)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: 首次启动

    private var firstBootCard: some View {
        Card(title: "首次启动", icon: "power") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 9) {
                    KVRow(
                        label: "状态",
                        value: model.setup == nil
                            ? "尚未读取"
                            : (model.setup?.firstRun == true ? "本次为首次启动" : "已完成初始化")
                    )
                    KVRow(label: "首次启动时间", value: AppFormat.dateTime(model.setup?.firstRunAt), mono: true)
                    KVRow(label: "初始化完成", value: AppFormat.dateTime(model.setup?.initCompletedAt), mono: true)
                    KVRow(label: "最近启动", value: AppFormat.dateTime(model.setup?.lastBootAt), mono: true)
                    KVRow(label: "启动次数", value: model.setup.map { "第 \($0.bootCount) 次" } ?? "—")
                }
            }
        }
    }

    // MARK: 运行环境自检

    private var checksCard: some View {
        Card(
            title: "运行环境自检",
            icon: "checklist",
            trailing: AnyView(
                Button {
                    Task { await model.rerunChecks() }
                } label: {
                    Label("重新检测", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!canAct)
            )
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if let checks = model.checks ?? model.setup?.checks {
                    HStack(spacing: 8) {
                        StatusChip(
                            text: checks.ok ? "全部通过" : "存在未通过项",
                            tint: checks.ok ? .green : .orange
                        )
                        Text("通过 \(checks.summary.ok) · 注意 \(checks.summary.warn) · 失败 \(checks.summary.fail)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text("检测于 \(AppFormat.shortTime(checks.checkedAt))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(checks.items.enumerated()), id: \.element.id) { index, item in
                            checkRow(item)
                            if index < checks.items.count - 1 {
                                Divider().opacity(0.6)
                            }
                        }
                    }
                } else {
                    Text("尚未读取自检结果")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func checkRow(_ item: SetupCheck) -> some View {
        let tint = checkTint(item)
        return HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label)
                    .font(.system(size: 12.5, weight: .medium))
                Text(item.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !item.hint.isEmpty {
                    Text(item.hint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(item.statusTitle)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tint)
        }
        .padding(.vertical, 8)
    }

    private func checkTint(_ item: SetupCheck) -> Color {
        if item.isFailure { return .red }
        if item.isWarning { return .orange }
        return .green
    }
}

// MARK: - 权限

/// 「权限」：登录项自启动、日历与通知授权。
struct PermissionsPage: View {
    @ObservedObject var model: AppModel

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { model.startupState == .enabled || model.startupState == .requiresApproval },
            set: { model.setLaunchAtLogin($0) }
        )
    }

    private var calendarTint: Color {
        switch model.calendarPermission {
        case .authorized, .fullAccess: return .green
        case .denied: return .red
        case .restricted, .writeOnly: return .orange
        default: return .secondary
        }
    }

    private var notificationTint: Color {
        switch model.notificationStatus {
        case "已授权", "临时授权": return .green
        case "已拒绝": return .red
        default: return .secondary
        }
    }

    var body: some View {
        PageScroll {
            PageHeader(
                "权限",
                subtitle: "登录项自启动、日历与通知授权。"
            ) {
                Button {
                    Task { await model.refreshPermissions() }
                } label: {
                    Label("刷新权限状态", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }

            loginItemCard
            calendarCard
            notificationCard
        }
        .task {
            await model.refreshPermissions()
        }
    }

    private var loginItemCard: some View {
        Card(title: "登录项与自启动", icon: "power") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: launchBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("登录时自动启动")
                            .font(.system(size: 13, weight: .medium))
                        Text("默认关闭，可在此开启")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                VStack(spacing: 8) {
                    KVRow(label: "登录项状态", value: model.startupState.title)
                    KVRow(
                        label: "授权状态",
                        value: model.startupState == .enabled ? "已授权" : model.startupState.title
                    )
                }

                if let failure = model.startupError {
                    ErrorCallout(text: "自启动设置失败：\(failure)")
                }

                HStack(spacing: 8) {
                    Button("打开系统登录项设置") { StartupManager.openSystemSettings() }
                        .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var calendarCard: some View {
        Card(title: "日历", icon: "calendar") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("授权状态")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    StatusChip(text: model.calendarPermission.title, tint: calendarTint)
                }
                if !model.calendarPermission.isUsable {
                    CaptionNote(text: model.calendarPermission.guidance)
                }
                HStack(spacing: 8) {
                    if model.calendarPermission.canRequest {
                        Button("申请日历权限") {
                            Task { await model.requestCalendarAccess() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if model.calendarPermission.needsSystemSettings {
                        Button("打开系统设置") {
                            CalendarManager.openSystemSettings()
                        }
                        .buttonStyle(.borderedProminent)
                        Button("重新检测") {
                            Task { await model.refreshPermissions() }
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var notificationCard: some View {
        Card(title: "通知", icon: "bell") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("授权状态")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    StatusChip(text: model.notificationStatus, tint: notificationTint)
                }
                HStack(spacing: 8) {
                    Button("申请通知权限") {
                        Task { await model.requestNotificationAccess() }
                    }
                    .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

// MARK: - 关于

/// 「关于」：软件版本、系统信息与依赖说明（APP-007）。
struct AboutPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PageScroll {
            HStack(alignment: .center, spacing: 16) {
                BrandMark(size: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.appName)
                        .font(.system(size: 24, weight: .bold))
                    Text("版本 \(model.appVersion) · 构建 \(model.appBuild)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Text("让工作更有条理")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 2)

            Card(title: "版本信息", icon: "info.circle") {
                VStack(spacing: 9) {
                    KVRow(label: "软件名称", value: model.appName)
                    KVRow(label: "版本号", value: "\(model.appVersion)（\(model.appBuild)）", mono: true)
                    KVRow(label: "服务版本", value: model.systemInfo?.app.version ?? "—", mono: true)
                }
            }

            Card(title: "许可", icon: "shippingbox") {
                VStack(spacing: 9) {
                    KVRow(label: "开源许可", value: "见项目 LICENSE 文件")
                }
            }
        }
    }
}

// MARK: - 添加分类规则

/// 「资产分类规则」新增表单：选择 Vault 内文件夹并填写分类名、图标与优先级。
private struct AddAssetRuleSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var folderPath = ""
    @State private var name = ""
    @State private var icon = "📁"
    @State private var seqText: String
    @State private var saving = false
    @State private var localError: String?

    init(model: AppModel) {
        self.model = model
        let next = (model.assetRules.map(\.order).max() ?? 0) + 1
        _seqText = State(initialValue: String(next))
    }

    private var trimmedFolder: String {
        folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedIcon: String {
        let value = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "📁" : value
    }

    private var seqValue: Int? {
        Int(seqText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var canSubmit: Bool {
        guard !trimmedFolder.isEmpty, !trimmedName.isEmpty, !saving else { return false }
        guard let seq = seqValue else { return false }
        return (0...9999).contains(seq)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加分类规则")
                .font(.system(size: 16, weight: .semibold))

            field("文件夹") {
                PathPickerField(placeholder: "选择 Vault 内的文件夹", path: folderPath, compact: true) {
                    chooseFolder()
                }
            }

            field("分类名") {
                TextField("例如：知识", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            field("图标") {
                TextField("例如：📘", text: $icon)
                    .textFieldStyle(.roundedBorder)
            }

            field("优先级") {
                TextField("数字越小越靠前", text: $seqText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
            }

            if let message = localError ?? model.lastError {
                ErrorCallout(text: message)
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saving ? "添加中…" : "添加") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
    }

    @MainActor
    private func chooseFolder() {
        let raw = model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            localError = "请先在数据源中选择 Obsidian Vault"
            return
        }
        let expanded = (raw as NSString).expandingTildeInPath
        let start = URL(fileURLWithPath: expanded, isDirectory: true)
        guard let url = FolderPicker.chooseFolder(
            title: "选择分类文件夹",
            message: "选择需要归入该分类的 Vault 文件夹。",
            startingAt: start
        ) else { return }
        let rel = relativePathToVault(url, vaultPath: raw)
        guard !rel.isEmpty else {
            localError = "请选择 Vault 内的子文件夹"
            return
        }
        localError = nil
        folderPath = rel
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = url.lastPathComponent
        }
    }

    private func submit() async {
        guard let seq = seqValue, (0...9999).contains(seq) else {
            localError = "优先级需为 0 到 9999 的整数"
            return
        }
        localError = nil
        saving = true
        let ok = await model.addAssetRule(
            path: trimmedFolder,
            name: trimmedName,
            icon: trimmedIcon,
            seq: seq
        )
        saving = false
        if ok {
            dismiss()
        } else {
            localError = model.lastError ?? "添加分类规则失败"
        }
    }
}
