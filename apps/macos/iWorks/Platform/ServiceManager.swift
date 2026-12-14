import Foundation

/// 服务生命周期策略（TAS 6.3）。
///
/// 与 `PythonHost` 分工：Host 负责进程本身，本类型只决定「异常后该不该拉起、隔多久」。
/// 规则：
/// - 用户主动停止后不再自动拉起（PRD SERVICE-004 / TAS 6.3）；
/// - 连续失败 3 次后停手，保留错误给界面，避免无限快速重启；
/// - 退避 2s → 4s → 8s。
struct ServiceManager {

    private(set) var consecutiveFailures = 0
    let maxAttempts = 3

    mutating func recordHealthy() {
        consecutiveFailures = 0
    }

    mutating func recordFailure() {
        consecutiveFailures += 1
    }

    func shouldAutoRestart(userStopped: Bool) -> Bool {
        !userStopped && consecutiveFailures < maxAttempts
    }

    var backoff: TimeInterval {
        min(8, pow(2, Double(max(1, consecutiveFailures))))
    }

    var failureHint: String {
        "连续 \(consecutiveFailures) 次启动失败，已停止自动恢复，请查看日志后手动重启。"
    }
}
