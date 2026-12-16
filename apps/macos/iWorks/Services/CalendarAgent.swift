import EventKit
import Foundation

/// 系统日历代理（桌面端原生层，EventKit）。
///
/// 后端坚持零三方依赖（不引入 PyObjC），系统日历的读取与创建统一由桌面端执行：
/// - 服务运行期间长轮询 `GET /api/calendar/agent/next?wait=15` 领取 `sync` / `create_event` 命令，
///   执行后回传 `POST /api/calendar/agent/result`；等待方（浏览器点同步 / 新建事件）在超时前拿到结果；
/// - 手动触发的命令（同步 / 新建）若尚未授权且系统尚未询问过，先触发系统日历授权提示，授权成功后继续执行；
/// - 按后端下发的同步范围与间隔（`sync` 提示）自动上传日程快照 `POST /api/calendar/snapshot`，
///   启动后立即同步一次，之后按间隔（最低 60 秒）周期同步；后台定时同步不主动弹授权提示；
/// - 未授权时不读取也不写入，只把明确的中文原因回传给命令发起方；假空保护由后端兜底。
///
/// 时间字段沿用后端约定：本地时区字符串 `YYYY-MM-DD HH:MM:SS`。
@MainActor
final class CalendarAgent {

    enum AgentError: LocalizedError {
        case unauthorized(String)
        case invalidRequest
        case calendarNotFound(String)
        case noDefaultCalendar
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .unauthorized(let message):
                return message
            case .invalidRequest:
                return "同步范围或事件时间格式不正确"
            case .calendarNotFound(let name):
                return "未找到名为「\(name)」的日历，请检查写入日历设置"
            case .noDefaultCalendar:
                return "系统日历中没有可写入的日历，请先在系统日历中新建一个日历"
            case .saveFailed(let message):
                return "写入系统日历失败：\(message)"
            }
        }
    }

    /// 长轮询等待秒数（后端单次最多 25 秒，代理在线判定窗口 25 秒）。
    private let pollSeconds = 15
    private var task: Task<Void, Never>?
    private var quickSyncTask: Task<Void, Never>?
    private var lastHint: CalendarSyncHint?
    private var isHandlingCommand = false

    var isRunning: Bool { task != nil }

    // MARK: - 生命周期

    func start(client: APIClient) {
        guard task == nil else { return }
        lastHint = nil
        quickSyncTask?.cancel()
        quickSyncTask = nil
        task = Task { [weak self] in
            await self?.runLoop(client: client)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        quickSyncTask?.cancel()
        quickSyncTask = nil
        lastHint = nil
        isHandlingCommand = false
    }

    /// 授权刚通过时立即补一次快照，避免等到下一轮长同步间隔（默认 30 分钟）。
    /// 正在执行命令时跳过（该命令本身会回传最新日程）。
    func syncSnapshotNow(client: APIClient) {
        guard task != nil, !isHandlingCommand, quickSyncTask == nil else { return }
        guard CalendarManager.currentStatus().isUsable else { return }
        guard let hint = lastHint else { return }
        quickSyncTask = Task { [weak self] in
            await self?.performSnapshot(client: client, start: hint.start, end: hint.end)
            self?.quickSyncTask = nil
        }
    }

    // MARK: - 主循环

    private func runLoop(client: APIClient) async {
        var lastSnapshot = Date.distantPast

        while !Task.isCancelled {
            // 首次进入先短轮询拿到同步提示（顺带表明代理在线），不必等长轮询结束才做首次同步
            if lastHint == nil {
                do {
                    let initial = try await client.calendarAgentNext(wait: 0)
                    lastHint = initial.sync
                    if let command = initial.command {
                        let ok = await handle(command, client: client)
                        if command.type == "sync", ok { lastSnapshot = Date() }
                    }
                } catch {
                    if Task.isCancelled { break }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    continue
                }
            }

            guard let current = lastHint else { continue }
            let interval = TimeInterval(max(60, min(current.intervalSeconds, 86400)))
            if Date().timeIntervalSince(lastSnapshot) >= interval {
                // 未授权时不发起后台同步，也不推进 lastSnapshot：授权后下一轮或立即补同步
                if CalendarManager.currentStatus().isUsable {
                    lastSnapshot = Date()
                    await performSnapshot(client: client, start: current.start, end: current.end)
                }
            }

            do {
                let response = try await client.calendarAgentNext(wait: pollSeconds)
                lastHint = response.sync
                if let command = response.command {
                    let ok = await handle(command, client: client)
                    if command.type == "sync", ok { lastSnapshot = Date() }
                }
            } catch {
                if Task.isCancelled { break }
                lastHint = nil
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    // MARK: - 命令执行

    /// 返回命令是否执行成功（仅用于主循环判断是否需要重置快照计时）。
    @discardableResult
    private func handle(_ command: CalendarAgentCommand, client: APIClient) async -> Bool {
        isHandlingCommand = true
        defer { isHandlingCommand = false }
        switch command.type {
        case "sync":
            do {
                try await requestPermissionIfNeeded()
                let events = try fetchEvents(startText: command.payload?.start, endText: command.payload?.end)
                _ = try? await client.calendarAgentResult(commandId: command.id, ok: true, result: ["events": events])
                return true
            } catch {
                _ = try? await client.calendarAgentResult(commandId: command.id, ok: false, error: message(for: error))
                return false
            }
        case "create_event":
            do {
                try await requestPermissionIfNeeded()
                let info = try createEvent(payload: command.payload)
                _ = try? await client.calendarAgentResult(commandId: command.id, ok: true, result: info)
                return true
            } catch {
                _ = try? await client.calendarAgentResult(commandId: command.id, ok: false, error: message(for: error))
                return false
            }
        default:
            _ = try? await client.calendarAgentResult(commandId: command.id, ok: false, error: "不支持的任务类型")
            return false
        }
    }

    /// 用户主动触发的日历操作：未申请时弹出系统授权提示；已拒绝 / 受限时返回系统设置指引。
    private func requestPermissionIfNeeded() async throws {
        let status = CalendarManager.currentStatus()
        if status.isUsable { return }
        if status.canRequest {
            _ = await CalendarManager.requestAccess()
        }
        let latest = CalendarManager.currentStatus()
        guard latest.isUsable else {
            throw AgentError.unauthorized(authorizationMessage(for: latest))
        }
    }

    private func authorizationMessage(for status: CalendarManager.Permission) -> String {
        switch status {
        case .denied, .restricted, .writeOnly:
            return status.guidance
        case .notDetermined:
            return "未授予日历访问权限。请在系统弹出的日历授权提示中允许访问，或前往 Wayne OS Desktop「权限」页申请日历权限后重试。"
        case .unknown:
            return "暂时无法确认日历授权状态，请打开 Wayne OS Desktop「权限」页刷新状态后重试。"
        default:
            return "日历访问未授权，请在「系统设置 › 隐私与安全性 › 日历」中允许 Wayne OS Desktop 访问日历后重试。"
        }
    }

    /// 定时快照：失败（未授权 / 服务暂不可用 / 假空保护）不打断循环，下一轮按间隔重试。
    private func performSnapshot(client: APIClient, start: String, end: String) async {
        do {
            let events = try fetchEvents(startText: start, endText: end)
            _ = try await client.calendarSnapshot(events: events, start: start, end: end)
        } catch {
            /* 后台同步失败不提示，浏览器侧状态文案已给出未连接 / 未同步说明 */
        }
    }

    // MARK: - EventKit

    /// 读取 [start, end) 范围内的系统日程（全部日历；按日历名过滤由后端 `calendar.names` 负责）。
    private func fetchEvents(startText: String?, endText: String?) throws -> [[String: Any]] {
        let permission = CalendarManager.currentStatus()
        guard permission.isUsable else {
            throw AgentError.unauthorized(authorizationMessage(for: permission))
        }
        guard let start = parseDate(startText), let end = parseDate(endText), start < end else {
            throw AgentError.invalidRequest
        }
        let store = EKEventStore()
        let calendars = store.calendars(for: .event)
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        let matched = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(5000)
        return matched.map { event in
            [
                "title": event.title ?? "",
                "location": event.location ?? "",
                "start": Self.dateTimeFormatter.string(from: event.startDate),
                "end": Self.dateTimeFormatter.string(from: event.endDate ?? event.startDate),
                "all_day": event.isAllDay,
                "notes": event.notes ?? "",
                "calendar": event.calendar?.title ?? "",
            ]
        }
    }

    /// 在系统日历中新建一条事件（仅创建，不改不删）。
    private func createEvent(payload: CalendarAgentCommand.Payload?) throws -> [String: Any] {
        let permission = CalendarManager.currentStatus()
        guard permission.isUsable else {
            throw AgentError.unauthorized(authorizationMessage(for: permission))
        }
        guard let payload else { throw AgentError.invalidRequest }
        let title = (payload.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let start = parseDate(payload.start) else { throw AgentError.invalidRequest }

        let calendar = Calendar.current
        let allDay = payload.allDay ?? false
        var startDate = start
        var endDate: Date
        if allDay {
            startDate = calendar.startOfDay(for: start)
            if let rawEnd = parseDate(payload.end) {
                endDate = calendar.startOfDay(for: rawEnd)
            } else {
                endDate = calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86_400)
            }
            if endDate <= startDate {
                endDate = calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86_400)
            }
        } else {
            endDate = parseDate(payload.end) ?? startDate.addingTimeInterval(3_600)
            if endDate <= startDate { endDate = startDate.addingTimeInterval(3_600) }
        }

        let store = EKEventStore()
        let calendars = store.calendars(for: .event)
        let requested = (payload.calendar ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let target: EKCalendar?
        if requested.isEmpty {
            target = store.defaultCalendarForNewEvents
        } else {
            target = calendars.first { $0.title == requested }
                ?? calendars.first { $0.title.caseInsensitiveCompare(requested) == .orderedSame }
            if target == nil { throw AgentError.calendarNotFound(requested) }
        }
        guard let targetCalendar = target else { throw AgentError.noDefaultCalendar }

        let event = EKEvent(eventStore: store)
        event.calendar = targetCalendar
        event.title = title
        event.startDate = startDate
        event.endDate = endDate
        event.isAllDay = allDay
        let notes = (payload.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { event.notes = notes }
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw AgentError.saveFailed(error.localizedDescription)
        }
        return [
            "title": title,
            "start": Self.dateTimeFormatter.string(from: startDate),
            "end": Self.dateTimeFormatter.string(from: endDate),
            "all_day": allDay,
            "calendar": targetCalendar.title ?? "",
            "event_id": event.eventIdentifier ?? "",
        ]
    }

    // MARK: - 工具

    private func message(for error: Error) -> String {
        if let agent = error as? AgentError, let text = agent.errorDescription { return text }
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "日历操作失败" : text
    }

    private func parseDate(_ text: String?) -> Date? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let date = Self.dateTimeFormatter.date(from: raw) { return date }
        if let date = Self.dateOnlyFormatter.date(from: raw) { return date }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: raw) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private static let dateOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
