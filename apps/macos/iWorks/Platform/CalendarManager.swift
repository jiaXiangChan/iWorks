import EventKit
import Foundation

/// 系统日历权限（TAS 3.1 / PRD PERM-002 / PERM-003）。
///
/// 只申请业务真正需要的读权限；被拒绝时不影响其他模块（PERM-006）。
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
    }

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

    static func requestAccess() async -> Bool {
        let store = EKEventStore()
        if #available(macOS 14.0, *) {
            do {
                return try await store.requestFullAccessToEvents()
            } catch {
                return false
            }
        }
        return await withCheckedContinuation { continuation in
            store.requestAccess(to: .event) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }
}
