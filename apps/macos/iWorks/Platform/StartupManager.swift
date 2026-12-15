import AppKit
import Foundation
import ServiceManagement

/// 登录项状态（TAS 3.1 / PRD START-003）。
enum LaunchAtLoginState {
    case enabled
    case disabled
    case requiresApproval
    case unavailable

    var title: String {
        switch self {
        case .enabled: return "已开启"
        case .disabled: return "未开启"
        case .requiresApproval: return "等待系统确认"
        case .unavailable: return "系统不支持"
        }
    }

    var detail: String {
        switch self {
        case .enabled: return "登录系统后会自动启动 Wayne OS Desktop。"
        case .disabled: return "不会随系统登录启动，需要手动打开。"
        case .requiresApproval: return "已注册，需在「系统设置 › 通用 › 登录项」中允许。"
        case .unavailable: return "当前系统版本或签名状态不支持注册登录项。"
        }
    }
}

/// 自启动管理：只走 `SMAppService`，不写 LaunchAgents 文件绕过用户授权（TAS 3.1）。
enum StartupManager {

    static var state: LaunchAtLoginState {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .notRegistered: return .disabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .unavailable
        @unknown default: return .unavailable
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// START-006：把注册/注销失败翻译成「原因 + 处理办法」，界面直接展示，不吞错。
    ///
    /// 不猜测 SMAppService 错误码语义（不同系统版本会变），保留系统原始描述与
    /// domain/code 便于排查，再补一条通用修复建议。
    static func describeFailure(_ error: Error) -> String {
        let ns = error as NSError
        let raw = ns.localizedDescription
        let code = "\(ns.domain) \(ns.code)"
        return "\(raw)（\(code)）。请确认应用已放入「应用程序」文件夹并完成签名；也可在「系统设置 › 通用 › 登录项」中手动添加。"
    }

    static func openSystemSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
            "x-apple.systempreferences:com.apple.preferences.users",
        ]
        for text in urls {
            if let url = URL(string: text), NSWorkspace.shared.open(url) { return }
        }
    }
}
