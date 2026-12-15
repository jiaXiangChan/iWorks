import Darwin
import SwiftUI

/// 设置窗口（PRD 5.1–5.7）。
struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        TabView {
            BasicSettings(model: model)
                .tabItem { Label("基础", systemImage: "gearshape") }
            ServiceSettings(model: model)
                .tabItem { Label("服务", systemImage: "server.rack") }
            DataSettings(model: model)
                .tabItem { Label("数据源", systemImage: "folder") }
            PermissionSettings(model: model)
                .tabItem { Label("权限", systemImage: "lock.shield") }
            SetupSettings(model: model)
                .tabItem { Label("初始化", systemImage: "checklist") }
            LogSettings(model: model)
                .tabItem { Label("日志", systemImage: "doc.text") }
            AboutSettings(model: model)
                .tabItem { Label("关于", systemImage: "info.circle") }
        }
        .padding(18)
        .frame(minWidth: 780, minHeight: 600)
        .task {
            await model.refreshPermissions()
            model.loadLogFiles()
        }
    }
}

// MARK: - 基础

private struct BasicSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("启动") {
                Toggle("登录时自动启动", isOn: Binding(
                    get: { model.startupState == .enabled || model.startupState == .requiresApproval },
                    set: { model.setLaunchAtLogin($0) }
                ))
                InfoRow(label: "登录项状态", value: model.startupState.title)
                InfoRow(label: "授权状态", value: model.startupState == .enabled ? "已授权" : model.startupState.title)
                Text(model.startupState.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let failure = model.startupError {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自启动设置失败")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
                Button("打开系统登录项设置") { StartupManager.openSystemSettings() }
            }

            Section("本地服务") {
                HStack {
                    TextField("端口", value: $model.port, format: .number)
                        .frame(width: 96)
                    Button("应用并重启") { Task { await model.applyPort() } }
                        .disabled(model.state.isBusy)
                    Spacer()
                    Text(model.workbenchURL.absoluteString)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text("仅监听 127.0.0.1；修改端口会写入启动参数并重启后端（SERVICE-009）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("工作台") {
                HStack {
                    Button("在浏览器中打开") { model.openWorkbench() }
                    Button("打开日志目录") { model.openLogDirectory() }
                    Button("打开数据目录") { model.openDataDirectory() }
                    Spacer()
                }
                Text("关闭窗口不会退出软件：菜单栏与后台服务继续运行（TRAY-008）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("配置、首次配置引导、系统信息与日志统一在桌面端软件完成；浏览器只承载工作台业务页面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = model.lastError {
                Section("提示") {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 服务

private struct ServiceSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("当前状态") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(model.state.tint)
                        .frame(width: 8, height: 8)
                    Text(model.state.title).font(.headline)
                    Text(model.serviceMessage)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                InfoRow(label: "PID", value: model.status.map { String($0.pid) } ?? "—", mono: true)
                InfoRow(label: "监听地址", value: model.status.map { "\($0.host):\($0.port)" } ?? "—", mono: true)
                InfoRow(label: "运行时长", value: model.uptimeText)
                InfoRow(label: "启动时间", value: model.status?.startedAt ?? "—", mono: true)
                InfoRow(label: "调度器", value: model.status.map { $0.schedulerRunning ? "运行中" : "未运行" } ?? "—")
                InfoRow(label: "数据版本", value: model.status.map { "schema v\($0.schemaVersion)" } ?? "—", mono: true)
                if let tasks = model.status?.degradedTasks, !tasks.isEmpty {
                    Text("异常任务：\(tasks.joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("控制") {
                HStack(spacing: 10) {
                    Button("启动") { Task { await model.start() } }
                        .disabled(model.state.isActive || model.state.isBusy)
                    Button("停止") { Task { await model.stop() } }
                        .disabled(!model.state.isActive || model.state.isBusy)
                    Button("重启") { Task { await model.restart() } }
                        .disabled(model.state.isBusy)
                    Spacer()
                    Button("刷新状态") { Task { await model.refreshStatus() } }
                }
                if model.usingExternalInstance {
                    Text("当前后端由外部启动，停止只会断开连接，不会结束该进程。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("恢复策略") {
                Text("异常退出后自动重启，最多连续 3 次，退避 2 / 4 / 8 秒；用户手动停止后不再自动拉起（TAS 6.3）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = model.lastError {
                Section("最近错误") {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 数据源

private struct DataSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Obsidian Vault") {
                TextField("Vault 路径", text: $model.vaultPath)
                    .font(.system(.body, design: .monospaced))
                HStack {
                    Button("测试连接") { Task { await model.testDataSource() } }
                    Button("保存路径") { Task { await model.saveVaultPath() } }
                    Spacer()
                }
                if let report = model.dataSourceReport {
                    InfoRow(label: "路径", value: report.path, mono: true)
                    InfoRow(label: "可读 / 可写", value: "\(report.readable ? "是" : "否") / \(report.writable ? "是" : "否")")
                    InfoRow(label: "Markdown", value: report.mdFiles.map { "\($0)\(report.truncated ? "+" : "") 篇" } ?? "—")
                    InfoRow(label: "结论", value: report.isUsable ? "可用" : (report.error ?? "不可用"))
                }
                Text("只读写用户选择的目录，不移动、不复制、不删除原始笔记；通过检测后才建议保存（DATA-008）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("工作区目录") {
                TextField("笔记目录", text: $model.notesDir)
                TextField("文案目录", text: $model.contentDir)
                TextField("灵感目录", text: $model.inspirationDir)
                TextField("素材目录", text: $model.materialDir)
                Text("留空表示尚未配置；目录暂时不可访问只提示告警，不阻断保存。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("轮询与刷新") {
                HStack {
                    Text("Vault 轮询间隔（秒）")
                    Spacer()
                    TextField("", value: $model.vaultPollSeconds, format: .number)
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("页面自动刷新（秒）")
                    Spacer()
                    TextField("", value: $model.autoRefreshSeconds, format: .number)
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Button("保存配置") { Task { await model.saveWorkspaceConfig() } }
                        .disabled(!model.state.isActive)
                    Button("重新读取") { Task { await model.loadConfig() } }
                        .disabled(!model.state.isActive)
                    Spacer()
                }
                Text("保存后立即写入本地配置；服务端口在「基础」页修改并自动重启服务（CONFIG-002/003）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let notice = model.configNotice {
                Section("配置结果") {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if !model.configWarnings.isEmpty {
                Section("配置告警") {
                    ForEach(model.configWarnings) { warning in
                        Text(warning.message)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            if let error = model.lastError {
                Section("最近错误") {
                    Text(error)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            Section("配置备份与数据目录") {
                HStack {
                    Button("导出配置备份") { Task { await model.exportConfigBackup() } }
                        .disabled(!model.state.isActive)
                    Button("打开数据目录") { model.openDataDirectory() }
                    Spacer()
                }
                let paths = model.systemInfo?.paths ?? [:]
                InfoRow(label: "用户数据", value: paths["data_dir"] ?? "—", mono: true)
                InfoRow(label: "配置", value: paths["config_dir"] ?? "—", mono: true)
                InfoRow(label: "数据库", value: paths["database"] ?? "—", mono: true)
                InfoRow(label: "日志", value: paths["logs"] ?? "—", mono: true)
                InfoRow(label: "缓存", value: paths["cache"] ?? "—", mono: true)
                InfoRow(label: "备份", value: paths["backups"] ?? "—", mono: true)
                InfoRow(label: "前端资源", value: paths["frontend"] ?? "—", mono: true)
            }

            Section("操作边界") {
                Text("所有配置、首次配置引导、系统信息与日志都在桌面端软件中完成；浏览器只作为工作台展示业务页面（TAS 2.1）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 权限

private struct PermissionSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("登录项") {
                InfoRow(label: "自启动", value: model.startupState.title)
                InfoRow(
                    label: "授权状态",
                    value: model.startupState == .enabled ? "已授权" : model.startupState.title
                )
                if let failure = model.startupError {
                    Text("失败原因：\(failure)")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("打开系统设置") { StartupManager.openSystemSettings() }
                    Spacer()
                }
                Text(model.startupState.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("日历") {
                InfoRow(label: "授权状态", value: model.calendarPermission.title)
                HStack {
                    Button("申请日历权限") { Task { await model.requestCalendarAccess() } }
                    Spacer()
                }
                Text("EventKit 读取系统日历用于简报与摄影排期；拒绝授权不影响其他模块（PERM-006）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("通知") {
                InfoRow(label: "授权状态", value: model.notificationStatus)
                HStack {
                    Button("申请通知权限") { Task { await model.requestNotificationAccess() } }
                    Spacer()
                }
                Text("用于后台任务完成或异常提醒；敏感操作仍以日志为准。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("刷新权限状态") { Task { await model.refreshPermissions() } }
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 日志

private struct LogSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("日志文件", selection: $model.selectedLog) {
                    ForEach(model.logFiles, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .frame(width: 280)
                Button("读取") { Task { await model.loadLog() } }
                Spacer()
                Button("打开日志目录") { model.openLogDirectory() }
            }

            ScrollView {
                Text(model.logText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
            )

            Text("日志为 JSON Lines，按 5MB 轮转、保留 3 份；backend.log 由后端写，launcher.log 记录子进程启动输出。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .onAppear { model.loadLogFiles() }
    }
}

// MARK: - 关于

private struct AboutSettings: View {
    @ObservedObject var model: AppModel

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private var appName: String {
        (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleName"] as? String)
            ?? "Wayne OS Desktop"
    }

    /// 当前系统版本（去掉系统返回的本地化前缀，保留版本与构建号）。
    private var systemVersion: String {
        let text = ProcessInfo.processInfo.operatingSystemVersionString
        return text.replacingOccurrences(of: "Version ", with: "")
    }

    private var architecture: String {
        var size = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return "—" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &buffer, &size, nil, 0) == 0 else { return "—" }
        return String(cString: buffer)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(appName)
                        .font(.title2.bold())
                    Text("版本 \(version) · 构建 \(build)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("原生管理层 + 本地 Python 后端 + 浏览器工作台")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Group {
                    InfoRow(label: "软件名称", value: appName)
                    InfoRow(label: "版本号", value: "\(version)（\(build)）", mono: true)
                    InfoRow(label: "当前系统", value: "macOS \(systemVersion) · \(architecture)")
                    InfoRow(label: "后端平台", value: backendPlatform, mono: true)
                    InfoRow(label: "CPU 核心", value: model.systemInfo?.platform.cpuCount.map(String.init) ?? "—")
                    InfoRow(label: "Bundle ID", value: Bundle.main.bundleIdentifier ?? "—", mono: true)
                    InfoRow(label: "后端版本", value: model.systemInfo?.app.version ?? "—", mono: true)
                    InfoRow(label: "Python", value: model.systemInfo?.platform.python ?? RuntimePaths.pythonExecutable?.path ?? "未找到", mono: true)
                }

                Divider()

                Group {
                    InfoRow(label: "数据目录", value: RuntimePaths.appSupport.path, mono: true)
                    InfoRow(label: "后端目录", value: RuntimePaths.backendRoot?.path ?? "未找到", mono: true)
                    InfoRow(label: "后端入口", value: RuntimePaths.backendEntry?.path ?? "未找到", mono: true)
                    InfoRow(label: "前端资源", value: RuntimePaths.frontendDirectory?.path ?? "未找到", mono: true)
                }

                Divider()

                Group {
                    InfoRow(label: "第三方依赖", value: "无（仅 Python 标准库 + macOS 系统框架）")
                    InfoRow(label: "更新检查", value: "未接入更新源（本版本不包含在线更新）")
                    InfoRow(label: "开源许可", value: "见仓库 LICENSE")
                }

                Divider()

                Text("需求基线：docs/PRD.md · 技术架构：docs/TAS.md · 接口：docs/API.md")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("桌面管理层已就绪：进程托管、自启动、托盘、配置、日志、异常恢复与首次配置引导。工作台业务模块按 Phase 逐步迁移，未迁移处显示真实空状态；配置全部在软件中完成。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var backendPlatform: String {
        guard let info = model.systemInfo else { return "—" }
        let osVersion = info.platform.osVersion ?? info.platform.machine
        return "\(info.platform.system) \(osVersion) · \(info.platform.machine)"
    }
}

// MARK: - 初始化（首次启动 / 自检 / 旧配置）

private struct SetupSettings: View {
    @ObservedObject var model: AppModel

    private var canAct: Bool { model.state.isActive && !model.setupBusy }

    var body: some View {
        Form {
            Section("首次配置引导（APP-006）") {
                InfoRow(
                    label: "引导状态",
                    value: model.setup?.onboarding?.completed == true ? "已完成" : "未完成"
                )
                if let onboarding = model.setup?.onboarding, onboarding.completed {
                    InfoRow(label: "完成时间", value: onboarding.completedAt ?? "—", mono: true)
                    InfoRow(label: "完成来源", value: onboarding.source ?? "—", mono: true)
                }
                HStack {
                    Button("打开首次配置引导") { model.presentOnboarding() }
                        .disabled(!canAct)
                    Spacer()
                }
                Text("首次启动且引导未完成时，桌面端会自动弹出三步引导窗口；引导、配置与系统信息只在软件里交互，浏览器只承载工作台（APP-006）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("首次启动") {
                InfoRow(
                    label: "状态",
                    value: model.setup == nil ? "尚未读取"
                        : (model.setup?.firstRun == true ? "本次为首次启动" : "已完成初始化")
                )
                InfoRow(label: "首次启动时间", value: model.setup?.firstRunAt ?? "—", mono: true)
                InfoRow(label: "初始化完成", value: model.setup?.initCompletedAt ?? "—", mono: true)
                InfoRow(label: "启动次数", value: model.setup.map { String($0.bootCount) } ?? "—")
                InfoRow(
                    label: "数据版本",
                    value: model.setup.map { "schema v\($0.schemaVersion)" } ?? "—",
                    mono: true
                )
                HStack {
                    Button("重新读取") { Task { await model.loadSetup() } }
                        .disabled(!model.state.isActive)
                    Spacer()
                }
                Text("首次启动只做一次：建目录、建库、写配置、生成访问令牌；之后每次启动只累加次数（APP-003）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("运行环境自检") {
                if let checks = model.checks {
                    InfoRow(
                        label: "结论",
                        value: checks.ok ? "全部通过" : "存在失败项"
                    )
                    InfoRow(
                        label: "通过 / 注意 / 失败",
                        value: "\(checks.summary.ok) / \(checks.summary.warn) / \(checks.summary.fail)"
                    )
                    InfoRow(label: "检测时间", value: checks.checkedAt, mono: true)
                    ForEach(checks.items) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(tint(for: item))
                                .frame(width: 7, height: 7)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label).font(.callout)
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                if !item.hint.isEmpty {
                                    Text(item.hint)
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 8)
                            Text(item.statusTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("尚未读取自检结果").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("重新检测") { Task { await model.rerunChecks() } }
                        .disabled(!canAct)
                    Spacer()
                }
                Text("自检只读探测程序文件、数据目录、数据库、日志、令牌权限与端口；失败项不阻断启动，但会在菜单栏与这里标出原因（APP-004 / SERVICE-010）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("旧版本配置") {
                if let legacy = model.setup?.legacy {
                    if legacy.detected, let source = legacy.source {
                        InfoRow(label: "旧配置", value: source.configFile ?? "—", mono: true)
                        InfoRow(label: "旧数据目录", value: source.dataDir, mono: true)
                        InfoRow(label: "修改时间", value: source.modifiedAt ?? "—", mono: true)
                        let present = (source.sections ?? []).filter(\.exists).map(\.label)
                        InfoRow(label: "已有内容", value: present.isEmpty ? "—" : present.joined(separator: "、"))
                        Button("导入旧配置") { Task { await model.importLegacyConfig() } }
                            .disabled(!canAct)
                    } else {
                        Text(legacy.note ?? "未发现旧版本配置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("尚未扫描").font(.caption).foregroundStyle(.secondary)
                }

                if let result = model.legacyImport {
                    InfoRow(
                        label: "导入结果",
                        value: result.applied
                            ? "已导入 \(result.plan?.mapped.count ?? 0) 项"
                            : (result.reason ?? "无可迁移字段")
                    )
                    ForEach(Array((result.plan?.mapped ?? []).enumerated()), id: \.offset) { _, item in
                        InfoRow(label: item.label ?? item.field, value: item.adjusted ?? item.field, mono: true)
                    }
                    if let restart = result.requiresRestart, !restart.isEmpty {
                        Text("需重启服务后生效：\(restart.joined(separator: "、"))")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Text("只读取旧项目的 settings.yaml，不修改原文件、不移动 Obsidian 文件；仅映射 Vault 路径、端口与轮询间隔，其余键保持原样（APP-005 / TAS 7.3）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = model.lastError {
                Section("最近错误") {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { Task { await model.loadSetup() } }
    }

    private func tint(for item: SetupCheck) -> Color {
        if item.isFailure { return .red }
        if item.isWarning { return .orange }
        return .green
    }
}

// MARK: - 通用行

private struct InfoRow: View {
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(.caption, design: .monospaced) : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
