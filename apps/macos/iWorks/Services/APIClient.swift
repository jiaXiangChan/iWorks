import Foundation

/// 后端 REST 客户端（TAS 5.1 / 5.3）。
///
/// - 只连 `127.0.0.1`；
/// - Token 每次从 `config/api-token` 读（后端首启生成、0600），不写死在代码或 UserDefaults；
/// - 错误统一解出后端的 `{error:{code,message}}` 信封，界面直接展示中文原因。
struct APIClient {

    enum ClientError: LocalizedError {
        case server(String)
        case transport(String)
        case decoding(String)

        var errorDescription: String? {
            switch self {
            case .server(let message): return message
            case .transport:
                return "无法连接本地服务，请检查服务状态或重新启动应用。"
            case .decoding:
                return "收到的数据格式不正确，请重新启动服务后重试。"
            }
        }
    }

    let baseURL: URL
    var token: String?

    init(baseURL: URL, token: String? = RuntimePaths.apiToken()) {
        self.baseURL = baseURL
        self.token = token
    }

    // MARK: - 基础请求

    /// 健康检查：未就绪是常态，返回 false 而不是抛错。
    func health() async -> Bool {
        guard let url = URL(string: "/api/health", relativeTo: baseURL) else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func serviceStatus() async throws -> ServiceStatus {
        try await get("/api/service/status")
    }

    func systemInfo() async throws -> SystemInfo {
        try await get("/api/system/info")
    }

    func config() async throws -> ConfigEnvelope {
        try await get("/api/config")
    }

    func updateConfig(_ patch: ConfigPatch) async throws -> ConfigEnvelope {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(patch)
        return try await send("/api/config", method: "PUT", body: data)
    }

    func testDataSource(path: String) async throws -> DataSourceReport {
        let payload = try JSONEncoder().encode(["path": path])
        let envelope: DataSourceEnvelope = try await send("/api/datasources/test", method: "POST", body: payload)
        return envelope.report
    }

    // MARK: - 资产分类规则

    func assetRules() async throws -> AssetRulesEnvelope {
        try await get("/api/assets/rules")
    }

    func addAssetRule(_ draft: AssetRuleDraft) async throws -> AssetRulesEnvelope {
        let data = try JSONEncoder().encode(draft)
        return try await send("/api/assets/rules", method: "POST", body: data)
    }

    func updateAssetRule(index: Int, draft: AssetRuleDraft) async throws -> AssetRulesEnvelope {
        let data = try JSONEncoder().encode(draft)
        return try await send("/api/assets/rules/\(index)", method: "PUT", body: data)
    }

    func removeAssetRule(index: Int) async throws -> AssetRulesEnvelope {
        try await send("/api/assets/rules/\(index)", method: "DELETE", body: nil)
    }

    func requestRestart() async throws -> Bool {
        struct Result: Decodable { let requested: Bool }
        let result: Result = try await send("/api/service/restart", method: "POST", body: Data("{}".utf8))
        return result.requested
    }

    // MARK: - 首次启动 / 环境自检（PRD APP-003/004/005）

    func setup() async throws -> SetupSnapshot {
        try await get("/api/setup")
    }

    func runChecks() async throws -> SetupChecks {
        let envelope: SetupChecksEnvelope = try await send(
            "/api/setup/checks", method: "POST", body: Data("{}".utf8)
        )
        return envelope.checks
    }

    func importLegacy() async throws -> LegacyImportResult {
        try await send("/api/setup/import-legacy", method: "POST", body: Data("{}".utf8))
    }

    /// 标记首次配置引导完成（PRD APP-006）；入口来自桌面端软件。
    func completeOnboarding(source: String) async throws -> OnboardingState {
        let payload = try JSONEncoder().encode(["source": source])
        let envelope: OnboardingEnvelope = try await send(
            "/api/setup/onboarding/complete", method: "POST", body: payload
        )
        return envelope.onboarding
    }

    /// 导出配置备份（CONFIG-004）：返回备份文件落盘路径。
    func exportConfig() async throws -> ConfigBackupResult {
        try await send("/api/config/export", method: "POST", body: Data("{}".utf8))
    }

    // MARK: - 系统日历代理（桌面端原生层执行 EventKit）

    /// 长轮询领取一条日历命令，并顺带向服务端表明代理在线；没有命令时最多等 `wait` 秒。
    func calendarAgentNext(wait: Int) async throws -> CalendarAgentNext {
        let seconds = max(0, min(wait, 25))
        return try await send(
            "/api/calendar/agent/next?wait=\(seconds)",
            method: "GET",
            body: nil,
            timeout: TimeInterval(seconds) + 10
        )
    }

    /// 回传命令执行结果；`result` 为 JSON 对象（sync 带 events，create_event 带事件信息）。
    func calendarAgentResult(
        commandId: String,
        ok: Bool,
        error: String? = nil,
        result: [String: Any]? = nil
    ) async throws -> CalendarAgentAck {
        var body: [String: Any] = ["command_id": commandId, "ok": ok]
        if let error, !error.isEmpty { body["error"] = error }
        if let result { body["result"] = result }
        let data = try JSONSerialization.data(withJSONObject: body)
        return try await send("/api/calendar/agent/result", method: "POST", body: data)
    }

    /// 主动上传日程快照（启动 / 定时同步，不经过命令队列）。
    func calendarSnapshot(events: [[String: Any]], start: String, end: String) async throws -> CalendarSnapshotAck {
        let body: [String: Any] = [
            "events": events,
            "range": ["start": start, "end": end],
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        return try await send("/api/calendar/snapshot", method: "POST", body: data)
    }

    // MARK: - 内部

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try await send(path, method: "GET", body: nil)
    }

    private func send<T: Decodable>(
        _ path: String,
        method: String,
        body: Data?,
        timeout: TimeInterval = 8
    ) async throws -> T {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw ClientError.transport("非法地址 \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ClientError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ClientError.transport("无 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            if let envelope = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data) {
                let details = (envelope.error.details?.errors ?? []).map(\.message)
                let message = details.isEmpty
                    ? envelope.error.message
                    : "\(envelope.error.message)：\(details.joined(separator: "；"))"
                throw ClientError.server(message)
            }
            throw ClientError.server("请求失败（HTTP \(http.statusCode)）")
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw ClientError.decoding(error.localizedDescription)
        }
    }
}

private struct APIErrorEnvelope: Decodable {
    struct Inner: Decodable {
        struct ErrorItem: Decodable {
            let field: String?
            let message: String
        }

        struct Details: Decodable {
            let errors: [ErrorItem]?
        }

        let code: String
        let message: String
        let details: Details?
    }

    let error: Inner
}
