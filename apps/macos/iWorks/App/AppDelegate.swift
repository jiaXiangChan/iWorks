import AppKit

/// 进程生命周期钩子（TAS 3.1 / PRD TRAY-008）。
///
/// - 关闭最后一个窗口不退出：设置窗口关掉后，菜单栏与后台服务继续运行；
/// - 后端子进程的回收由 `PythonHost` 监听 `willTerminate` 完成（同步路径）。
final class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏应用：不占用 Dock，窗口由 Settings scene 管理
        NSApp.setActivationPolicy(.accessory)
    }
}
