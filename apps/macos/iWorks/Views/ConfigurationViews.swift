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
                    Text("Vault 路径")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("/Users/you/Documents/Obsidian Vault", text: $model.vaultPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .disableAutocorrection(true)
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

                CaptionNote(text: "只读写用户选择的目录，不移动、不复制、不删除原始笔记；修改路径前建议先测试连接（DATA-008）。")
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
                    dirField("笔记目录", "如：10_Wiki", text: $model.notesDir)
                    dirField("文案目录", "如：20_Creations", text: $model.contentDir)
                    dirField("灵感目录", "如：00_Inbox", text: $model.inspirationDir)
                    dirField("素材目录", "如：40_System/44_Attachments", text: $model.materialDir)
                }
                CaptionNote(text: "相对于 Vault 的目录名，留空表示尚未配置；目录暂时不可访问只提示告警，不阻断保存。")
            }
        }
    }

    private func dirField(_ label: String, _ placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: .monospaced))
                .disableAutocorrection(true)
        }
    }

    // MARK: 轮询

    private var pollingCard: some View {
        Card(title: "轮询与刷新", icon: "clock") {
            VStack(alignment: .leading, spacing: 12) {
                pollingRow(
                    label: "Vault 轮询间隔（秒）",
                    note: "后端扫描 Vault 变更的节奏",
                    value: $model.vaultPollSeconds
                )
                Divider()
                pollingRow(
                    label: "页面自动刷新（秒）",
                    note: "浏览器工作台轮询状态的最短间隔",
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
                CaptionNote(text: "保存后立即写入本地配置；端口在「iWorks 监控」中修改并自动重启服务（CONFIG-002/003）。")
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

                let paths = model.systemInfo?.paths ?? [:]
                VStack(spacing: 8) {
                    KVRow(label: "用户数据", value: paths["data_dir"] ?? "—", mono: true)
                    KVRow(label: "配置", value: paths["config_dir"] ?? "—", mono: true)
                    KVRow(label: "数据库", value: paths["database"] ?? "—", mono: true)
                    KVRow(label: "日志", value: paths["logs"] ?? "—", mono: true)
                    KVRow(label: "缓存", value: paths["cache"] ?? "—", mono: true)
                    KVRow(label: "备份", value: paths["backups"] ?? "—", mono: true)
                    KVRow(label: "前端资源", value: paths["frontend"] ?? "—", mono: true)
                }

                CaptionNote(text: "所有配置、首次配置引导、系统信息与日志都在桌面端软件中完成；浏览器只作为工作台展示业务页面。")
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
                    text: "三步引导：环境与旧数据 → Vault 实测 → 完成。首次启动未完成时自动弹出；重新打开不会重置首次完成时间（APP-006）。"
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
                    KVRow(
                        label: "数据版本",
                        value: model.setup.map { "schema v\($0.schemaVersion)" } ?? "—",
                        mono: true
                    )
                }
                CaptionNote(text: "首次启动只做一次：建目录、建库、写配置、生成访问令牌；之后每次启动只累加次数（APP-003）。")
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
                    text: "自检只读探测程序文件、数据目录、数据库、日志、令牌权限与端口；失败项不阻断启动，但会在这里标出原因与修复建议（APP-004 / SERVICE-010）。"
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
                    text: "只读取旧项目的 settings.yaml，不修改原文件、不移动 Obsidian 文件；仅映射 Vault 路径、端口与轮询间隔，其余键保持原样（APP-005 / TAS 7.3）。"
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
                subtitle: "登录项自启动、日历与通知的系统授权状态。未授权的权限不会影响其他功能运行（PERM-006）。"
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
                        Text("默认关闭，需在此明确开启（START-001…005）")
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
                CaptionNote(text: "EventKit 读取系统日历用于简报与摄影排期；拒绝授权不影响其他模块（PERM-006）。")
                HStack(spacing: 8) {
                    Button("申请日历权限") {
                        Task { await model.requestCalendarAccess() }
                    }
                    .buttonStyle(.bordered)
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
                subtitle: "后端运行日志与启动输出（JSON Lines，5MB 轮转、保留 3 份）。"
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
                CaptionNote(text: "backend.log 由后端写入，launcher.log 记录子进程启动输出；更多历史日志点「打开日志目录」。")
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

    private var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    private var architecture: String {
        var size = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return "—" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &buffer, &size, nil, 0) == 0 else { return "—" }
        return String(cString: buffer)
    }

    private var backendPlatform: String {
        guard let info = model.systemInfo else { return "—" }
        let osVersion = info.platform.osVersion ?? info.platform.machine
        return "\(info.platform.system) \(osVersion) · \(info.platform.machine)"
    }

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
                    Text("原生桌面管理层 + 本地 Python 后端 + 浏览器工作台")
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
                    KVRow(label: "Bundle ID", value: Bundle.main.bundleIdentifier ?? "—", mono: true)
                    KVRow(label: "后端版本", value: model.systemInfo?.app.version ?? "—", mono: true)
                    KVRow(label: "后端平台", value: backendPlatform, mono: true)
                    KVRow(
                        label: "数据版本",
                        value: model.status.map { "schema v\($0.schemaVersion)" } ?? "—",
                        mono: true
                    )
                }
            }

            Card(title: "运行环境", icon: "cpu") {
                VStack(spacing: 9) {
                    KVRow(label: "当前系统", value: "macOS \(systemVersion) · \(architecture)")
                    KVRow(label: "CPU 核心", value: model.systemInfo?.platform.cpuCount.map(String.init) ?? "—")
                    KVRow(
                        label: "Python",
                        value: model.systemInfo?.platform.python ?? RuntimePaths.pythonExecutable?.path ?? "未找到",
                        mono: true
                    )
                    Divider().padding(.vertical, 2)
                    KVRow(label: "数据目录", value: RuntimePaths.appSupport.path, mono: true)
                    KVRow(label: "后端目录", value: RuntimePaths.backendRoot?.path ?? "未找到", mono: true)
                    KVRow(label: "后端入口", value: RuntimePaths.backendEntry?.path ?? "未找到", mono: true)
                    KVRow(label: "前端资源", value: RuntimePaths.frontendDirectory?.path ?? "未找到", mono: true)
                }
            }

            Card(title: "依赖与许可", icon: "shippingbox") {
                VStack(spacing: 9) {
                    KVRow(label: "第三方依赖", value: "无（仅 Python 标准库 + macOS 系统框架）")
                    KVRow(label: "更新检查", value: "未接入更新源（本版本不包含在线更新）")
                    KVRow(label: "开源许可", value: "见仓库 LICENSE")
                }
            }

            CaptionNote(text: "需求基线：docs/PRD.md · 技术架构：docs/TAS.md · 接口：docs/API.md")
        }
    }
}
