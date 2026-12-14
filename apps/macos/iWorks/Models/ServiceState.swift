import SwiftUI

/// 服务状态枚举，rawValue 与 TAS 6.2 / 后端接口保持一致（英文，便于日志对读）。
enum ServiceState: String {
    case stopped = "Stopped"
    case starting = "Starting"
    case running = "Running"
    case degraded = "Degraded"
    case restarting = "Restarting"
    case error = "Error"

    var title: String {
        switch self {
        case .stopped: return "已停止"
        case .starting: return "启动中"
        case .running: return "正常运行"
        case .degraded: return "部分异常"
        case .restarting: return "重启中"
        case .error: return "启动失败"
        }
    }

    var menuBarSymbol: String {
        switch self {
        case .stopped: return "circle.dashed"
        case .starting, .restarting: return "arrow.triangle.2.circlepath"
        case .running: return "circle.fill"
        case .degraded: return "exclamationmark.circle"
        case .error: return "xmark.octagon"
        }
    }

    var tint: Color {
        switch self {
        case .stopped: return .secondary
        case .starting, .restarting: return .orange
        case .running: return .green
        case .degraded: return .orange
        case .error: return .red
        }
    }

    var isActive: Bool { self == .running || self == .degraded }
    var isBusy: Bool { self == .starting || self == .restarting }
}
