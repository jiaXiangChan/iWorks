import SwiftUI

/// 主窗口导航项（左侧滑轨 → 右侧工作区）。
enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case monitor
    case dataSources
    case environment
    case permissions
    case logs
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monitor: return "iWorks 监控"
        case .dataSources: return "数据源"
        case .environment: return "运行环境"
        case .permissions: return "权限"
        case .logs: return "日志"
        case .about: return "关于"
        }
    }

    var icon: String {
        switch self {
        case .monitor: return "speedometer"
        case .dataSources: return "folder"
        case .environment: return "checklist"
        case .permissions: return "lock.shield"
        case .logs: return "doc.text"
        case .about: return "info.circle"
        }
    }
}

/// 桌面端主窗口：原生 `NavigationSplitView`（左侧导航滑轨 + 右侧工作区）。
///
/// 配置、运行状态、数据源、自检、日志与系统信息都在这里完成；
/// 浏览器只承载工作台业务页面。
struct MainWindowView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 208, ideal: 224, max: 250)
        } detail: {
            DetailContainer(model: model)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 900, minHeight: 600)
        .tint(BrandTheme.accent)
    }
}

// MARK: - 侧边导航滑轨

private struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            brandHeader

            List(selection: $model.selectedSection) {
                Section("监控") {
                    sidebarRow(.monitor)
                }
                Section("配置") {
                    sidebarRow(.dataSources)
                    sidebarRow(.environment)
                    sidebarRow(.permissions)
                }
                Section("系统") {
                    sidebarRow(.logs)
                    sidebarRow(.about)
                }
            }
            .listStyle(.sidebar)

            Divider()

            statusFooter
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            BrandMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Wayne OS")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Desktop · v\(model.appVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func sidebarRow(_ section: SidebarSection) -> some View {
        Label(section.title, systemImage: section.icon)
            .tag(section)
    }

    /// 侧边栏底部的服务状态摘要：点击回到 iWorks 监控。
    private var statusFooter: some View {
        Button {
            model.selectedSection = .monitor
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.state.tint)
                    .frame(width: 7, height: 7)
                Text(model.state.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text("127.0.0.1:\(model.port)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看 iWorks 监控")
    }
}

// MARK: - 右侧工作区路由

private struct DetailContainer: View {
    @ObservedObject var model: AppModel

    var body: some View {
        switch model.selectedSection ?? .monitor {
        case .monitor:
            MonitorPage(model: model)
        case .dataSources:
            DataSourcesPage(model: model)
        case .environment:
            EnvironmentPage(model: model)
        case .permissions:
            PermissionsPage(model: model)
        case .logs:
            LogsPage(model: model)
        case .about:
            AboutPage(model: model)
        }
    }
}
