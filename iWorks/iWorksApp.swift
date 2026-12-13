import SwiftUI

/// 应用入口。
///
/// - 窗口与设置全部由 SwiftUI Scene 管理；
/// - 启动只做「建目录 / 读配置 / 开索引 / 后台扫描」，不再拉起 Python；
/// - 未完成首次设置时，主窗口直接进选库向导。
@main
struct iWorksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("iWorks") {
            MainWindowView()
                .environmentObject(model)
                .environmentObject(model.config)
                .environmentObject(model.vault)
                .task { await model.start() }
        }
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("重新运行首次设置…") {
                    model.reopenSetup()
                }
                Divider()
                Button("强制全量扫描") {
                    Task { await model.vault.scan(full: true) }
                }
                .keyboardShortcut("r", modifiers: .command)
            }

            CommandGroup(after: .sidebar) {
                Divider()
                ForEach(Array(AppPage.primary.enumerated()), id: \.offset) { index, page in
                    Button(page.title) {
                        model.selectedPage = page
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.config)
                .environmentObject(model.vault)
        }
    }
}
