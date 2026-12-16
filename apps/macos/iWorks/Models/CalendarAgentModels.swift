import Foundation

// MARK: - 系统日历代理（桌面端原生层 ⇄ 后端 /api/calendar/*）

/// 后端下发的自动同步提示：默认同步范围（本地时间 `YYYY-MM-DD HH:MM:SS`）+ 自动同步间隔。
struct CalendarSyncHint: Decodable {
    let start: String
    let end: String
    let intervalSeconds: Int
}

/// 长轮询返回的一条待执行命令。`payload` 的字段随 `type` 不同：
/// - `sync`：start / end / force
/// - `create_event`：title / start / end / all_day / notes / calendar
struct CalendarAgentCommand: Decodable {
    struct Payload: Decodable {
        let start: String?
        let end: String?
        let force: Bool?
        let title: String?
        let allDay: Bool?
        let notes: String?
        let calendar: String?
    }

    let id: String
    let type: String
    let payload: Payload?
}

struct CalendarAgentNext: Decodable {
    let command: CalendarAgentCommand?
    let sync: CalendarSyncHint
}

/// 回传命令结果后的确认（只取状态与错误文案）。
struct CalendarAgentAck: Decodable {
    let id: String
    let type: String?
    let status: String?
    let error: String?
}

struct CalendarSnapshotAck: Decodable {
    let saved: Bool
    let count: Int
    let syncedAt: String
}
