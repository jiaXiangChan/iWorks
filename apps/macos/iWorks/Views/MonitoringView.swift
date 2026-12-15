import SwiftUI

/// 「iWorks 监控」：桌面端首页。
///
/// 一页覆盖运行状态、运行时长、端口、版本、数据源概览与启停服务；
/// 所有数值来自本机后端接口，读取不到时显示占位符，不造数据。
struct MonitorPage: View {
    @ObservedObject var model: AppModel
    @State private var testingVault = false

    private var stateTint: Color { model.state.tint }

    private var stateHeadline: String {
        switch model.state {
        case .running: return "服务运行正常"
        case .starting: return "正在启动服务"
        case .restarting: return "正在重启服务"
        case .degraded: return "部分任务异常"
        case .stopped: return "服务已停止"
        case .error: return "服务启动失败"
        }
    }

    private var trimmedVault: String {
        model.vaultPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 只展示与当前已保存 Vault 路径匹配的检测结果，避免旧检测结果误导。
    private var vaultReport: DataSourceReport? {
        guard let report = model.dataSourceReport, report.path == trimmedVault else { return nil }
        return report
    }

    var body: some View {
        PageScroll {
            header
            serviceHero
            detailsGrid
            versionCard
        }
        .task {
            await model.refreshStatus()
        }
    }

    // MARK: - 页头

    private var header: some View {
        PageHeader(
            "iWorks 监控",
            subtitle: "本地后端服务的运行状态、端口、数据源与版本信息，启停服务也在这里。"
        ) {
            Button {
                Task { await model.refreshStatus() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(model.state.isBusy)

            Button {
                model.openWorkbench()
            } label: {
                Label("打开工作台", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - 服务状态与启停

    private var serviceHero: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    statusOrb
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stateHeadline)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(model.serviceMessage)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    HStack(spacing: 8) {
                        Button {
                            Task { await model.start() }
                        } label: {
                            Label("启动", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.state.isActive || model.state.isBusy)

                        Button {
                            Task { await model.stop() }
                        } label: {
                            Label("停止", systemImage: "stop.fill")
                        }
                        .buttonStyle(.bordered)
                        .disabled(!model.state.isActive || model.state.isBusy)

                        Button {
                            Task { await model.restart() }
                        } label: {
                            Label("重启", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.state.isBusy)
                    }
                }

                Divider()

                HStack(alignment: .top, spacing: 0) {
                    MetricTile(
                        label: "运行时长",
                        value: model.uptimeText,
                        caption: model.status?.startedAt != nil
                            ? "启动于 \(AppFormat.shortTime(model.status?.startedAt))"
                            : "等待服务就绪",
                        mono: false
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "监听端口",
                        value: String(model.port),
                        caption: "127.0.0.1 · 仅本机"
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "进程 PID",
                        value: model.status.map { String($0.pid) } ?? "—",
                        caption: model.usingExternalInstance ? "外部启动实例" : "由桌面端托管"
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "版本",
                        value: "v\(model.appVersion)",
                        caption: "后端 \(model.systemInfo?.app.version ?? "—")",
                        mono: false
                    )
                }

                if let error = model.lastError {
                    ErrorCallout(text: error, tint: model.state == .error ? .red : .orange)
                }

                if model.usingExternalInstance {
                    CaptionNote(text: "当前后端由外部启动，桌面端只接入：停止只会断开连接，不会结束该进程。")
                }
            }
        }
    }

    private var statusOrb: some View {
        ZStack {
            Circle()
                .fill(stateTint.opacity(0.14))
                .frame(width: 42, height: 42)
            if model.state.isBusy {
                ProgressView()
                    .controlSize(.small)
            } else {
                Circle()
                    .fill(stateTint)
                    .frame(width: 12, height: 12)
            }
        }
    }

    // MARK: - 运行详情 + 数据源

    private var detailsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 16, alignment: .top),
                GridItem(.flexible(), spacing: 16, alignment: .top),
            ],
            alignment: .leading,
            spacing: 16
        ) {
            serviceDetailCard
            dataSourceCard
        }
    }

    private var serviceDetailCard: some View {
        Card(title: "运行详情", icon: "server.rack") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 10) {
                    KVRow(
                        label: "监听地址",
                        value: model.status.map { "\($0.host):\($0.port)" } ?? "127.0.0.1:\(model.port)",
                        mono: true
                    )
                    KVRow(label: "启动时间", value: AppFormat.dateTime(model.status?.startedAt), mono: true)
                    KVRow(
                        label: "调度器",
                        value: model.status.map { $0.schedulerRunning ? "运行中" : "未运行" } ?? "—",
                        valueColor: model.status?.schedulerRunning == true ? .primary : .secondary
                    )
                    KVRow(
                        label: "数据版本",
                        value: model.status.map { "schema v\($0.schemaVersion)" } ?? "—",
                        mono: true
                    )
                    KVRow(
                        label: "访问令牌",
                        value: model.status.map { $0.tokenRequired ? "已启用" : "未启用" } ?? "—"
                    )
                    KVRow(label: "恢复策略", value: "异常退出自动重启 · 最多 3 次")
                    if let tasks = model.status?.degradedTasks, !tasks.isEmpty {
                        KVRow(label: "异常任务", value: tasks.joined(separator: "、"), valueColor: .orange)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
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
                    CaptionNote(
                        text: "仅监听 127.0.0.1；修改端口会写入启动参数并重启后端（SERVICE-009）。工作台地址：\(model.workbenchURL.absoluteString)"
                    )
                }
            }
        }
    }

    private var dataSourceCard: some View {
        Card(
            title: "数据源",
            icon: "folder",
            trailing: AnyView(
                Button("配置") { model.selectedSection = .dataSources }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(BrandTheme.accent)
            )
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if trimmedVault.isEmpty {
                    InsetBox {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("尚未配置 Obsidian Vault")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.orange)
                            CaptionNote(text: "请在「数据源」或首次配置引导中指定 Vault 路径。")
                        }
                    }
                } else {
                    InsetBox {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(BrandTheme.accent)
                                Text("Obsidian Vault")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                StatusChip(text: "已配置", tint: .green)
                            }
                            Text(trimmedVault)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }

                if let report = vaultReport {
                    VStack(spacing: 8) {
                        KVRow(
                            label: "可读 / 可写",
                            value: "\(report.readable ? "可读" : "不可读") / \(report.writable ? "可写" : "只读")"
                        )
                        KVRow(
                            label: "Markdown",
                            value: report.mdFiles.map { "\($0)\(report.truncated ? "+" : "") 篇" } ?? "—"
                        )
                        KVRow(
                            label: "检测结论",
                            value: report.isUsable ? "可用" : (report.error ?? "不可用"),
                            valueColor: report.isUsable ? .green : .red
                        )
                    }
                } else {
                    CaptionNote(text: "尚未检测当前 Vault；点击「测试连接」会只读探测路径、权限与 Markdown 数量。")
                }

                let configuredDirs = [model.notesDir, model.contentDir, model.inspirationDir, model.materialDir]
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .count
                if configuredDirs > 0 {
                    CaptionNote(text: "工作区目录已配置 \(configuredDirs) / 4 项。")
                }

                HStack(spacing: 8) {
                    Button {
                        Task {
                            testingVault = true
                            await model.testDataSource()
                            testingVault = false
                        }
                    } label: {
                        Label(testingVault ? "检测中…" : "测试连接", systemImage: "waveform.path.ecg")
                    }
                    .buttonStyle(.bordered)
                    .disabled(trimmedVault.isEmpty || testingVault || !model.state.isActive)

                    Button("配置数据源") { model.selectedSection = .dataSources }
                        .buttonStyle(.bordered)

                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 版本与运行环境

    private var versionCard: some View {
        Card(title: "版本与运行环境", icon: "cpu") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 0) {
                    MetricTile(
                        label: "桌面端版本",
                        value: "v\(model.appVersion)",
                        caption: "构建 \(model.appBuild)",
                        mono: false
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "后端版本",
                        value: model.systemInfo?.app.version ?? "—",
                        caption: "Python 后端服务",
                        mono: false
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "数据版本",
                        value: model.status.map { "schema v\($0.schemaVersion)" } ?? "—",
                        caption: "本地 SQLite",
                        mono: false
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "运行环境",
                        value: platformTitle,
                        caption: platformCaption,
                        mono: false
                    )
                }

                Divider()

                HStack(spacing: 10) {
                    if let checks = model.checks ?? model.setup?.checks {
                        StatusChip(
                            text: checks.ok
                                ? "环境自检 \(checks.summary.ok)/\(checks.summary.total) 通过"
                                : "环境自检：\(checks.summary.fail) 项失败 · \(checks.summary.warn) 项注意",
                            tint: checks.ok ? .green : .orange
                        )
                        Text("检测于 \(AppFormat.shortTime(checks.checkedAt))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未读取环境自检结果")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("重新检测") { Task { await model.rerunChecks() } }
                        .buttonStyle(.bordered)
                        .disabled(!model.state.isActive || model.setupBusy)
                    Button("运行环境") { model.selectedSection = .environment }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private var platformTitle: String {
        guard let info = model.systemInfo else { return "—" }
        if info.platform.system == "Darwin" {
            return "macOS \(info.platform.osVersion ?? info.platform.machine)"
        }
        return "\(info.platform.system) \(info.platform.osVersion ?? info.platform.machine)"
    }

    private var platformCaption: String {
        guard let info = model.systemInfo else { return "等待后端就绪" }
        let cores = info.platform.cpuCount.map { "\($0) 核" } ?? "—"
        return "\(info.platform.machine) · \(cores)"
    }
}
