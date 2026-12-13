import Darwin
import Foundation

enum PythonHostError: LocalizedError {
    case serverMissing(String)
    case pythonMissing(String)
    case launchFailed(String)
    case healthTimeout(seconds: Int)

    var errorDescription: String? {
        switch self {
        case .serverMissing(let path):
            return "找不到后端入口：\(path)"
        case .pythonMissing(let path):
            return "找不到 Python 解释器：\(path)"
        case .launchFailed(let message):
            return "后端启动失败：\(message)"
        case .healthTimeout(let seconds):
            return "后端在 \(seconds) 秒内未就绪，请查看日志"
        }
    }
}

/// 托管 Python 后端子进程（S1 专用）。
///
/// 生命周期与 App 绑定：`start()` 拉起并等到 `/api/health` 通过，退出时 `stop()` 回收。
/// S2 起各模块逐步原生化，本类会随模块迁移而缩小，最终删除。
final class PythonHost {
    private let port: Int
    private var process: Process?
    private var logHandle: FileHandle?
    private var api: APIClient { APIClient(baseURL: baseURL) }

    init(port: Int = 8787) {
        self.port = port
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    var isRunning: Bool {
        process?.isRunning ?? false
    }

    var logURL: URL {
        RuntimePaths.logs.appendingPathComponent("server.log")
    }

    /// 拉起后端并阻塞到健康检查通过。已在运行时直接返回。
    func start() async throws -> URL {
        if isRunning { return baseURL }

        let entry = RuntimePaths.serverEntry
        guard FileManager.default.fileExists(atPath: entry.path) else {
            throw PythonHostError.serverMissing(entry.path)
        }
        let python = RuntimePaths.pythonExecutable
        guard FileManager.default.isExecutableFile(atPath: python.path) else {
            throw PythonHostError.pythonMissing(python.path)
        }

        try RuntimePaths.ensureDirectories()
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: logURL)
        handle.seekToEndOfFile()
        logHandle = handle

        let proc = Process()
        proc.executableURL = python
        proc.arguments = [entry.path]
        proc.currentDirectoryURL = RuntimePaths.serverRoot
        // 子进程输出全部落文件，App 内「打开日志」读的就是这一份
        proc.standardOutput = handle
        proc.standardError = handle

        do {
            try proc.run()
        } catch {
            try? handle.close()
            logHandle = nil
            throw PythonHostError.launchFailed(error.localizedDescription)
        }
        process = proc

        do {
            try await waitForHealth(seconds: 25)
        } catch {
            stop()
            throw error
        }
        return baseURL
    }

    /// 回收子进程：先 SIGTERM 给后端收尾机会，3 秒不退再 SIGKILL。
    /// 同步实现 —— App 退出时异步任务不保证跑完。
    func stop() {
        defer {
            process = nil
            try? logHandle?.close()
            logHandle = nil
        }
        guard let proc = process, proc.isRunning else { return }

        proc.terminate()
        let deadline = Date().addingTimeInterval(3)
        while proc.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
        }
    }

    // MARK: - 健康检查

    private func waitForHealth(seconds: Int) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        while Date() < deadline {
            if Task.isCancelled { throw CancellationError() }
            // 进程若已崩溃就没必要再等满超时
            if let proc = process, !proc.isRunning {
                throw PythonHostError.launchFailed("后端进程已退出，请查看日志")
            }
            if await api.health() { return }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        throw PythonHostError.healthTimeout(seconds: seconds)
    }
}
