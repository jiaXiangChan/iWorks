import SwiftUI

/// 「iWorks 监控」：桌面端首页。
///
/// 一页覆盖运行状态、启停服务、版本与系统环境；
/// 所有数值来自本机后端接口，读取不到时显示占位符，不造数据。
struct MonitorPage: View {
    @ObservedObject var model: AppModel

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

    var body: some View {
        PageScroll {
            header
            serviceHero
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
            subtitle: "本地服务的运行状态、端口与版本信息，启停服务也在这里。"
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
                        label: "版本",
                        value: "v\(model.appVersion)",
                        caption: "服务 \(model.systemInfo?.app.version ?? "—")",
                        mono: false
                    )
                }

                if let error = model.lastError {
                    ErrorCallout(text: error, tint: model.state == .error ? .red : .orange)
                }

                if model.usingExternalInstance {
                    CaptionNote(text: "当前服务由其他程序启动；停止只会断开连接，不会结束该程序。")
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

    // MARK: - 版本与系统环境

    private var versionCard: some View {
        Card(title: "版本与系统信息", icon: "cpu") {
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
                        label: "服务版本",
                        value: model.systemInfo?.app.version ?? "—",
                        caption: "本地服务",
                        mono: false
                    )
                    Divider().padding(.horizontal, 14)
                    MetricTile(
                        label: "系统环境",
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
                    Button("环境配置") { model.selectedSection = .environment }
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
        guard let info = model.systemInfo else { return "等待服务就绪" }
        let cores = info.platform.cpuCount.map { "\($0) 核" } ?? "—"
        return "\(info.platform.machine) · \(cores)"
    }
}
