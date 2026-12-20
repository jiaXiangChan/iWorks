import Darwin
import SwiftUI

// MARK: - 数据源

/// 「数据源」：Obsidian Vault、工作区目录、轮询间隔与配置备份。
struct DataSourcesPage: View {
    @ObservedObject var model: AppModel
    @State private var testing = false
    @State private var savingVault = false
    @State private var saving = false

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
                subtitle: "配置 Obsidian Vault、工作区目录与轮询间隔。所有配置写入本地，只读访问用户选择的目录。"
            ) {
                Button {
                    Task { await model.loadConfig() }
                } label: {
                    Label("重新读取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!model.state.isActive)
            }

            vaultCard
            workspaceCard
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

            if !model.configWarnings.isEmpty {
                Card(title: "配置告警", icon: "exclamationmark.triangle") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.configWarnings) { warning in
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 6, height: 6)
                                    .padding(.top, 5)
                                Text(warning.message)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }

            if let error = model.lastError {
                ErrorCallout(text: error)
            }

            storageCard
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

                    Button {
                        Task {
                            savingVault = true
                            await model.saveVaultPath()
                            savingVault = false
                        }
                    } label: {
                        Text(savingVault ? "保存中…" : "保存路径")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmedVault.isEmpty || savingVault || !model.state.isActive)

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

                CaptionNote(text: "点击「选择…」打开访达窗口选择文件夹；只读访问你选择的目录，不会移动、复制或删除原始笔记。修改路径前建议先测试连接。")
            }
        }
    }

    // MARK: 工作区目录

    private var workspaceCard: some View {
        Card(title: "工作区目录", icon: "square.grid.2x2") {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 14, alignment: .top),
                        GridItem(.flexible(), spacing: 14, alignment: .top),
                    ],
                    alignment: .leading,
                    spacing: 12
                ) {
                    dirField("笔记目录", "点击选择笔记目录", value: model.notesDir) { model.notesDir = $0 }
                    dirField("文案目录", "点击选择文案目录", value: model.contentDir) { model.contentDir = $0 }
                    dirField("灵感目录", "点击选择灵感目录", value: model.inspirationDir) { model.inspirationDir = $0 }
                    dirField("素材目录", "点击选择素材目录", value: model.materialDir) { model.materialDir = $0 }
                }
                CaptionNote(text: "工作区目录用于定位 Vault 内的笔记、文案、灵感与素材文件夹；点击「选择…」在访达中指定，留空表示尚未配置，目录暂时不可访问只提示告警，不阻断保存。")
            }
        }
    }

    private func dirField(
        _ label: String,
        _ placeholder: String,
        value: String,
        onPick: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            PathPickerField(placeholder: placeholder, path: value, compact: true) {
                chooseWorkspaceFolder(title: "选择\(label)", current: value, onPick: onPick)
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

    @MainActor
    private func chooseWorkspaceFolder(
        title: String,
        current: String,
        onPick: @escaping (String) -> Void
    ) {
        let start = existingDirectory(current.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? existingDirectory(model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let url = FolderPicker.chooseFolder(
            title: title,
            message: "在访达中选择目录；留空表示尚未配置。",
            startingAt: start
        ) else { return }
        onPick(url.path)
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
                Divider()
                HStack(spacing: 8) {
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

                    Button("重新读取") { Task { await model.loadConfig() } }
                        .buttonStyle(.bordered)
                        .disabled(!model.state.isActive)

                    Spacer(minLength: 0)
                }
                CaptionNote(text: "配置保存后立即生效；端口需在「iWorks 监控」中修改。")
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

    // MARK: 备份与目录

    private var storageCard: some View {
        Card(title: "配置备份与数据目录", icon: "externaldrive") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button {
                        Task { await model.exportConfigBackup() }
                    } label: {
                        Label("导出配置备份", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.state.isActive)

                    Button {
                        model.openDataDirectory()
                    } label: {
                        Label("打开数据目录", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)

                    Spacer(minLength: 0)
                }

                CaptionNote(text: "可导出备份，或打开数据目录查看保存的文件。")
            }
        }
    }
}

// MARK: - 运行环境

/// 「运行环境」：首次配置引导状态、首次启动记录、八项自检与旧版本配置迁移。
struct EnvironmentPage: View {
    @ObservedObject var model: AppModel

    private var canAct: Bool { model.state.isActive && !model.setupBusy }

    private var onboardingCompleted: Bool {
        model.setup?.onboarding?.completed == true
    }

    var body: some View {
        PageScroll {
            PageHeader(
                "运行环境",
                subtitle: "首次初始化记录、八项运行环境自检与旧版本配置迁移。"
            ) {
                Button {
                    Task { await model.loadSetup() }
                } label: {
                    Label("重新读取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!model.state.isActive)
            }

            onboardingCard
            firstBootCard
            checksCard
            legacyCard

            if let error = model.lastError {
                ErrorCallout(text: error)
            }
        }
        .task {
            await model.loadSetup()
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

                CaptionNote(
                    text: "三步引导：环境与旧数据 → Vault 实测 → 完成。首次启动时自动打开；重新打开不会改变首次完成时间。"
                )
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
                CaptionNote(text: "首次启动会完成必要初始化，之后每次启动只记录启动次数。")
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

                CaptionNote(
                    text: "自检会检查运行环境并标出需要处理的项目；即使存在未通过项，也可以继续使用软件。"
                )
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

    // MARK: 旧版本配置

    private var legacyCard: some View {
        Card(title: "旧版本配置", icon: "clock.arrow.circlepath") {
            VStack(alignment: .leading, spacing: 12) {
                if let legacy = model.setup?.legacy {
                    if legacy.detected, let source = legacy.source {
                        VStack(spacing: 8) {
                            KVRow(label: "旧配置", value: source.configFile ?? "—", mono: true)
                            KVRow(label: "旧数据目录", value: source.dataDir, mono: true)
                            KVRow(label: "修改时间", value: AppFormat.dateTime(source.modifiedAt), mono: true)
                            let present = (source.sections ?? []).filter(\.exists).map(\.label)
                            KVRow(
                                label: "已有内容",
                                value: present.isEmpty ? "—" : present.joined(separator: "、")
                            )
                        }
                        HStack(spacing: 8) {
                            Button("导入旧配置") {
                                Task { await model.importLegacyConfig() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!canAct)
                            Spacer(minLength: 0)
                        }
                    } else {
                        Text(legacy.note ?? "未发现旧版本配置")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("尚未扫描")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                if let result = model.legacyImport {
                    InsetBox {
                        VStack(alignment: .leading, spacing: 8) {
                            KVRow(
                                label: "导入结果",
                                value: result.applied
                                    ? "已导入 \(result.plan?.mapped.count ?? 0) 项"
                                    : (result.reason ?? "无可迁移字段"),
                                valueColor: result.applied ? .green : .secondary
                            )
                            ForEach(Array((result.plan?.mapped ?? []).enumerated()), id: \.offset) { _, item in
                                KVRow(label: item.label ?? item.field, value: item.adjusted ?? item.field, mono: true)
                            }
                            if let restart = result.requiresRestart, !restart.isEmpty {
                                Text("需重启服务后生效：\(restart.joined(separator: "、"))")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }

                CaptionNote(
                    text: "只读取旧版本配置，不修改原文件，也不移动 Obsidian 文件；仅导入当前版本支持的项目。"
                )
            }
        }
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
                subtitle: "登录项自启动、日历与通知的授权状态。未授权的权限不会影响其他功能运行。"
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

                CaptionNote(text: model.startupState.detail)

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
                CaptionNote(text: "用于后台任务完成或异常提醒；敏感操作仍以日志为准。")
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

// MARK: - 日志

/// 「日志」：查看 backend.log / launcher.log。
struct LogsPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PageScroll {
            PageHeader(
                "日志",
                subtitle: "查看服务运行日志和启动记录。"
            ) {
                Button {
                    Task { await reload() }
                } label: {
                    Label("读取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)

                Button {
                    model.openLogDirectory()
                } label: {
                    Label("打开日志目录", systemImage: "folder")
                }
                .buttonStyle(.bordered)
            }

            Card(
                title: "日志文件",
                icon: "doc.text",
                trailing: AnyView(
                    Picker("日志文件", selection: $model.selectedLog) {
                        ForEach(model.logFiles, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .onChange(of: model.selectedLog) { _ in
                        Task { await model.loadLog() }
                    }
                )
            ) {
                ScrollView {
                    Text(model.logText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 440)
                .background(
                    BrandTheme.fieldBackground,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(BrandTheme.hairline, lineWidth: 1)
                )
                CaptionNote(text: "可在这里查看运行记录，更多历史记录请点「打开日志目录」。")
            }
        }
        .task {
            await reload()
        }
    }

    private func reload() async {
        model.loadLogFiles()
        await model.loadLog()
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
