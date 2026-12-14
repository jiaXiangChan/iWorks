import SwiftUI

/// App 入口（macOS 管理层的唯一入口）。
///
/// 形态：菜单栏常驻（LSUIElement），没有 Dock 图标与主窗口；
/// 设置窗口由 `Settings` scene 提供，通过菜单栏「设置…」打开。
/// 工作台本身仍在浏览器里，由本地 Python 服务提供。
@main
struct IWorksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            StatusMenuView(model: model)
        } label: {
            Image(systemName: model.state.menuBarSymbol)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(model: model)
        }
    }
}
