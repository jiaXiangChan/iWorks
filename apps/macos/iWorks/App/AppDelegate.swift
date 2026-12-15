import AppKit
import Carbon

/// 进程生命周期钩子（TAS 3.1 / PRD TRAY-008）。
///
/// - 关闭最后一个窗口不退出：主窗口关掉后，菜单栏与后台服务继续运行；
/// - 后端子进程的回收由 `PythonHost` 监听 `willTerminate` 完成（同步路径）。
final class AppDelegate: NSObject, NSApplicationDelegate {

    /// 是否由「登录项」随系统启动拉起。
    ///
    /// 登录项启动保持后台静默（只出现在菜单栏），只有用户主动打开软件时才弹出主窗口。
    static let launchedAsLoginItem: Bool = {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication),
              let prop = event.paramDescriptor(forKeyword: keyAEPropData)
        else { return false }
        return prop.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏常驻：不占用 Dock，主窗口由 SwiftUI `Window` scene 管理
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NotificationCenter.default.post(name: .openMainWindowRequested, object: nil)
        }
        return true
    }
}
