import AppKit
import SwiftUI

/// 主窗口：首次设置门 → 侧栏 + 内容区。
///
/// 内容区按模块逐页原生化：已完成的走原生视图，未完成的显式说明「还没迁移」，
/// **不用假数据、灰色占位卡片糊过去**（设计与主题规范 5）。
struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if model.showsSetup {
                VaultSetupView { model.finishSetup() }
                    .environmentObject(model.vault)
                    .environmentObject(model.config)
            } else {
                workspace
            }
        }
        .frame(minWidth: 1100, minHeight: 720)
    }

    private var workspace: some View {
        NavigationSplitView {
            SidebarView(selection: $model.selectedPage)
                .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 260)
        } detail: {
            detail
        }
        .navigationTitle(model.selectedPage.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let url = model.config.config.vaultURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("在访达中打开库", systemImage: "folder")
                    }
                    .help("在访达中打开当前库：\(url.lastPathComponent)")
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.selectedPage {
        case .assets:
            AssetsView()
                .environmentObject(model.vault)
                .environmentObject(model.config)
        default:
            ModulePlaceholderView(page: model.selectedPage) {
                model.selectedPage = .assets
            }
        }
    }
}

/// 未原生化的模块：说明现状与下一步，不摆假数据。
struct ModulePlaceholderView: View {
    let page: AppPage
    var onGoAssets: () -> Void

    private var theme: ThemeTokens { .current }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: page.symbol)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(theme.textSecondary)
            Text("「\(page.title)」还没迁移到原生界面")
                .font(.title3)
                .foregroundStyle(theme.textPrimary)
            Text("这个模块的规格已经定稿，但还没开始实现。当前可直接使用的是「资产」，它已经把库扫描、分类规则与索引跑通。")
                .font(.callout)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("去「资产」看看", action: onGoAssets)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas)
    }
}
