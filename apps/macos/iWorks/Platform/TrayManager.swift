import Foundation

/// 菜单栏呈现（TAS 4.2 / PRD 4.5）。
///
/// 托盘本身由 SwiftUI 的 `MenuBarExtra` 实现，这里只统一「状态 → 图标 / 文案」的映射，
/// 保证菜单栏、设置页、日志里的状态措辞一致。
enum TrayManager {

    static func symbol(for state: ServiceState) -> String {
        state.menuBarSymbol
    }

    static func summary(state: ServiceState, port: Int) -> String {
        switch state {
        case .running: return "服务运行中 · 127.0.0.1:\(port)"
        case .degraded: return "部分任务异常 · 127.0.0.1:\(port)"
        case .starting: return "服务启动中…"
        case .restarting: return "服务重启中…"
        case .stopped: return "服务已停止"
        case .error: return "服务异常"
        }
    }
}
