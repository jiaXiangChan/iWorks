import AppKit

/// 只在 App 生命周期边界做事：退出时同步回收 Python 子进程。
/// 不接管窗口 —— 界面全部由 SwiftUI 的 Scene 管理（纯 SwiftUI 下其余钩子都用不上）。
///
/// 为什么必须做：子进程会占住 8787 端口，若 App 退出不回收，下次启动会假死等健康检查超时。
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 由 App 在启动时注入。退出是同步路径，不能指望 async 任务跑完。
    var onWillTerminate: (@MainActor () -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
