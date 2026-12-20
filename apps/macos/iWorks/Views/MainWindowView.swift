import SwiftUI

/// 主窗口导航项（左侧卡片滑轨 → 右侧工作区）。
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

    var subtitle: String {
        switch self {
        case .monitor: return "实时状态及核心日志"
        case .dataSources: return "Vault 与工作区目录"
        case .environment: return "自检与首次配置引导"
        case .permissions: return "自启动、日历与通知"
        case .logs: return "查看运行与启动日志"
        case .about: return "版本与许可信息"
        }
    }

    var icon: String {
        switch self {
        case .monitor: return "waveform.path.ecg"
        case .dataSources: return "folder"
        case .environment: return "slider.horizontal.3"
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
    @State private var hoveredSection: SidebarSection?

    private var activeSection: SidebarSection { model.selectedSection ?? .monitor }

    var body: some View {
        VStack(spacing: 0) {
            brandHeader

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(SidebarSection.allCases) { section in
                        SidebarCard(
                            section: section,
                            isSelected: activeSection == section,
                            isHovered: hoveredSection == section && activeSection != section
                        ) {
                            model.selectedSection = section
                        }
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.16)) {
                                if hovering {
                                    hoveredSection = section
                                } else if hoveredSection == section {
                                    hoveredSection = nil
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)

            Divider()

            statusFooter
        }
        .background(BrandTheme.sidebarBackground)
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            BrandMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("iWorks")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Desktop · v\(model.appVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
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

// MARK: - 侧边栏卡片

/// 侧边栏导航卡片：图标 + 标题 + 说明，选中态带强调底色与左侧竖条，悬浮有轻微位移和阴影。
private struct SidebarCard: View {
    let section: SidebarSection
    let isSelected: Bool
    let isHovered: Bool
    let action: () -> Void

    private var fillColor: Color {
        if isSelected { return BrandTheme.accent.opacity(0.12) }
        if isHovered { return BrandTheme.accent.opacity(0.06) }
        return BrandTheme.cardBackground
    }

    private var borderColor: Color {
        if isSelected { return BrandTheme.accent.opacity(0.38) }
        if isHovered { return BrandTheme.accent.opacity(0.24) }
        return BrandTheme.hairline
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: section.icon)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(isSelected ? BrandTheme.accent : Color.secondary)
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isSelected ? BrandTheme.accent : Color.primary)
                    Text(section.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                fillColor,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(BrandTheme.accent)
                    .frame(width: 3, height: 26)
                    .offset(x: 3)
                    .opacity(isSelected ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(
                color: Color.black.opacity(isHovered ? 0.10 : 0),
                radius: isHovered ? 7 : 0,
                x: 0,
                y: isHovered ? 2 : 0
            )
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.015 : 1)
        .offset(x: isHovered ? 2 : 0)
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .animation(.easeOut(duration: 0.16), value: isSelected)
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
