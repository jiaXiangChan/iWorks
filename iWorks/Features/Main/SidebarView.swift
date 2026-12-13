import SwiftUI

/// 侧栏：主导航 + 工具区 + 底部「当前库 + 设置」。
///
/// 底部放的是「你连的是哪个库」，比放任何品牌信息都更有用（设计与主题规范 2.2）。
struct SidebarView: View {
    @Binding var selection: AppPage

    @EnvironmentObject private var config: ConfigStore

    var body: some View {
        List(selection: optionalSelection) {
            Section("工作台") {
                ForEach(AppPage.primary) { page in
                    row(page)
                }
            }
            Section("工具") {
                ForEach(AppPage.tools) { page in
                    row(page)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            vaultFooter
        }
    }

    private func row(_ page: AppPage) -> some View {
        Label(page.title, systemImage: page.symbol)
            .tag(page)
    }

    private var vaultFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(config.config.vaultURL?.lastPathComponent ?? "未连接库")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Markdown 库")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .help("设置（⌘,）")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
    }

    /// List 的单选绑定要求可选类型；项目状态里保持非可选，避免调用侧到处解包。
    private var optionalSelection: Binding<AppPage?> {
        Binding(
            get: { selection },
            set: { newValue in
                if let newValue { selection = newValue }
            }
        )
    }
}
