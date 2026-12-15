import AppKit
import Combine
import SwiftUI

/// App 入口（macOS 管理层的唯一入口）。
///
/// 形态：菜单栏常驻（LSUIElement）+ 原生主窗口（左侧导航滑轨 + 右侧工作区）。
/// 主窗口是桌面端唯一的配置与监控入口；浏览器只承载工作台业务页面。
@main
struct IWorksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            StatusMenuView(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.menu)

        Window("Wayne OS Desktop", id: "main") {
            MainWindowView(model: model)
        }
        .defaultSize(width: 1060, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            // 替换系统默认「设置…」：本软件没有独立设置面板，主窗口即管理入口。
            CommandGroup(replacing: .appSettings) {
                Button("打开主窗口") {
                    NotificationCenter.default.post(name: .openMainWindowRequested, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

/// 菜单栏图标兼作主窗口的调度桥：
/// `openWindow` 环境动作只在视图层级可用，`AppModel` 与菜单项都通过通知请求这里执行。
private struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: model.state.menuBarSymbol)
            .onReceive(NotificationCenter.default.publisher(for: .openMainWindowRequested)) { _ in
                openWindow(id: "main")
                DispatchQueue.main.async {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
    }
}
