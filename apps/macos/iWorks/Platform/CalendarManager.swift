import AppKit
import EventKit
import Foundation

/// 系统日历权限（TAS 3.1 / PRD PERM-002 / PERM-003 / PERM-005）。
///
/// 只申请业务真正需要的读权限；被拒绝时不影响其他模块（PERM-006）。
/// - `currentStatus()`：读取系统授权状态，供权限页与代理判断；
/// - `requestAccess()`：仅在「未申请」时弹出系统授权提示（已拒绝时需引导去系统设置）；
/// - `openSystemSettings()`：macOS 通用「隐私与安全性 › 日历」面板（PERM-005）。
enum CalendarManager {

    enum Permission: String {
        case notDetermined
        case denied
        case restricted
        case authorized
        case fullAccess
        case writeOnly
        case unknown

        var title: String {
            switch self {
            case .notDetermined: return "未申请"
            case .denied: return "已拒绝"
            case .restricted: return "受系统限制"
            case .authorized: return "已授权"
            case .fullAccess: return "完全访问"
            case .writeOnly: return "仅写入"
            case .unknown: return "未知"
            }
        }

        var isUsable: Bool { self == .authorized || self == .fullAccess }

        /// 系统尚未询问过，可以主动弹出授权提示。
        var canRequest: Bool { self == .notDetermined }

        /// 已被拒绝 / 受限 / 仅写入：只能引导用户去系统设置修改。
        var needsSystemSettings: Bool {
            switch self {
            case .denied, .restricted, .writeOnly: return true
            default: return false
            }
        }

        /// 面向用户的用途与处理建议（不出现内部编号与技术术语）。
        var guidance: String {
            switch self {
            case .notDetermined:
                return "尚未获得日历访问权限。同步日程或新建事件时会弹出系统授权提示，也可点击下方按钮主动申请。"
            case .denied:
                return "日历访问已被拒绝。请在桌面端「权限」页点击「打开系统设置」，在「隐私与安全性 › 日历」中允许 iWorks 访问日历。"
            case .restricted:
                return "日历访问受系统限制（可能由屏幕使用时间或设备管理策略限制），请在系统设置中检查权限。"
            case .authorized, .fullAccess:
                return "已获得系统日历访问权限，可同步日程并在系统日历中新建事件。"
            case .writeOnly:
                return "当前仅允许写入日程，无法读取已有日程。请在桌面端「权限」页前往系统设置，将访问权限改为「完全访问」。"
            case .unknown:
                return "暂时无法读取日历授权状态，请稍后刷新或前往系统设置检查。"
            }
        }
    }

    /// 授权状态变化（请求完成 / 系统提示返回）时发出，界面与代理据此刷新状态。
    static let permissionDidChangeNotification = Notification.Name("wayne.iworks.calendarPermissionDidChange")

    /// 同一时刻只允许一个授权请求在飞，避免重复弹窗或重复回调。
    @MainActor private static var inFlightRequest: Task<Bool, Never>?

    static func currentStatus() -> Permission {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorized: return .authorized
        default:
            if #available(macOS 14.0, *) {
                if status == .fullAccess { return .fullAccess }
                if status == .writeOnly { return .writeOnly }
            }
            return .unknown
        }
    }

    /// 申请系统日历访问权限：只有 `notDetermined` 才会弹出系统提示；
    /// 已拒绝 / 受限 / 仅写入时直接返回 false，由调用方引导去系统设置。
    @MainActor
    static func requestAccess() async -> Bool {
        let status = currentStatus()
        if status.isUsable { return true }
        guard status == .notDetermined else {
            NotificationCenter.default.post(name: permissionDidChangeNotification, object: nil)
            return false
        }
        if let inFlight = inFlightRequest {
            return await inFlight.value
        }

        let task = Task<Bool, Never> { @MainActor in
            // 后台常驻应用（LSUIElement）也确保授权提示能出现在前台
            NSApp.activate(ignoringOtherApps: true)
            let store = EKEventStore()
            if #available(macOS 14.0, *) {
                do {
                    return try await store.requestFullAccessToEvents()
                } catch {
                    NSLog("iWorks: 日历授权请求失败 %@", error.localizedDescription)
                    return false
                }
            }
            return await withCheckedContinuation { continuation in
                store.requestAccess(to: .event) { granted, error in
                    if let error {
                        NSLog("iWorks: 日历授权请求失败 %@", error.localizedDescription)
                    }
                    continuation.resume(returning: granted)
                }
            }
        }
        inFlightRequest = task
        let granted = await task.value
        inFlightRequest = nil
        NotificationCenter.default.post(name: permissionDidChangeNotification, object: nil)
        return granted
    }

    /// 读取系统日历名称列表（已授权时返回去重排序后的标题，否则返回空数组）。
    @MainActor
    static func availableCalendars() -> [String] {
        guard currentStatus().isUsable else { return [] }
        let store = EKEventStore()
        var seen = Set<String>()
        var titles: [String] = []
        for calendar in store.calendars(for: .event) {
            let title = (calendar.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, seen.insert(title).inserted else { continue }
            titles.append(title)
        }
        return titles.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 打开系统设置里的日历隐私面板（PERM-005）。
    @MainActor
    static func openSystemSettings() {
        var candidates: [String] = []
        if #available(macOS 14.0, *) {
            candidates = [
                "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            ]
        } else {
            candidates = [
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
                "x-apple.systempreferences:com.apple.PrivacySecurity.extension?Privacy_Calendars",
            ]
        }
        for text in candidates {
            if let url = URL(string: text), NSWorkspace.shared.open(url) { return }
        }
    }
}
