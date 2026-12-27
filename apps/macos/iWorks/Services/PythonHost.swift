import AppKit
import Darwin
import Foundation

/// 托管 Python 后端子进程（TAS 3.3 / 6.1 / 6.3）。
///
/// 职责边界：
/// - 只管「拉起 / 探活 / 回收」与端口冲突识别，不碰业务；
/// - 已有实例在监听同一端口且健康检查通过时，不重复启动（SERVICE-008）；
///   `attached` 标记表示进程不是本 App 拉起的，退出时也不杀掉它；
/// - 退出 App / 系统关机时同步回收（SIGTERM → 3 秒 → SIGKILL），
///   避免残留进程占住端口导致下次启动假死。
final class PythonHost {

    enum HostError: LocalizedError {
        case backendMissing(String)
        case pythonMissing
        case portInUse(Int)
        case launchFailed(String)
        case healthTimeout(seconds: Int)
        case alreadyStarting

        var errorDescription: String? {
            switch self {
            case .backendMissing(_):
                return "服务组件不完整，请重新安装应用后重试。"
            case .pythonMissing:
                return "未找到运行环境，请重新安装应用后重试。"
            case .portInUse(let port):
                return "端口 \(port) 已被占用，请更换端口后重试。"
            case .launchFailed(_):
                return "服务启动失败，请查看运行日志或重新启动应用。"
            case .healthTimeout(seconds: _):
                return "服务启动超时，请稍后重试或查看运行日志。"
            case .alreadyStarting:
                return "服务正在启动中，请稍候。"
            }
        }
    }

    private(set) var port: Int
    private(set) var process: Process?
    private(set) var attached = false
    private var logHandle: FileHandle?
    private var terminationObserver: NSObjectProtocol?
    /// SERVICE-008：同一时刻只允许一次 start 在飞，避免并发调用拉起两个进程。
    private var starting = false
    /// 本次启动开始时 launcher.log 的字节位置，失败时只读本次追加的内容。
    private var launchLogOffset: UInt64 = 0

    init(port: Int) {
        self.port = port
        // 退出路径是同步的，不能依赖 async 任务收尾
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.stop()
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }
    var isRunning: Bool { (process?.isRunning ?? false) || attached }
    var ownsProcess: Bool { process?.isRunning ?? false }
    var pid: Int32? { process?.processIdentifier }

    private var healthClient: APIClient { APIClient(baseURL: baseURL) }

    // MARK: - 生命周期

    func start() async throws {
        guard !starting else { throw HostError.alreadyStarting }
        starting = true
        defer { starting = false }

        if attached {
            if await healthClient.health() { return }
            attached = false
        }

        if let running = process, running.isRunning {
            if await healthClient.health() { return }
            stop()
        }

        guard let entry = RuntimePaths.backendEntry else {
            throw HostError.backendMissing(RuntimePaths.backendCandidates.first?.path ?? "backend")
        }
        guard let backendRoot = RuntimePaths.backendRoot else {
            throw HostError.backendMissing(entry.deletingLastPathComponent().path)
        }
        guard let python = RuntimePaths.pythonExecutable else { throw HostError.pythonMissing }

        if !isPortFree(port) {
            if await healthClient.health() {
                attached = true
                return
            }
            throw HostError.portInUse(port)
        }

        try RuntimePaths.ensureDirectories()
        let handle = try openLauncherLog()

        let task = Process()
        task.executableURL = python
        task.arguments = [
            entry.path,
            "--port", String(port),
            "--data-dir", RuntimePaths.appSupport.path,
        ]
        task.currentDirectoryURL = backendRoot
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONUNBUFFERED"] = "1"
        // 打包后的后端位于已签名的 App 包内：禁止写 __pycache__，否则会破坏代码签名封条
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        // 隔离开发机上的用户级包与外部 Python 配置，只用 App 内置标准库
        environment["PYTHONNOUSERSITE"] = "1"
        environment["PYTHONUTF8"] = "1"
        environment.removeValue(forKey: "PYTHONHOME")
        environment.removeValue(forKey: "PYTHONPATH")
        environment.removeValue(forKey: "PYTHONSTARTUP")
        environment["IWORKS_DATA_DIR"] = RuntimePaths.appSupport.path
        if let frontend = RuntimePaths.frontendDirectory {
            environment["IWORKS_FRONTEND_DIR"] = frontend.path
        }
        task.environment = environment
        task.standardOutput = handle
        task.standardError = handle

        do {
            try task.run()
        } catch {
            closeLauncherLog()
            throw HostError.launchFailed(error.localizedDescription)
        }

        process = task
        do {
            try await waitForHealth(seconds: 25)
        } catch {
            stop()
            throw error
        }
    }

    /// 停止本 App 拉起的后端；`attached` 只断开引用，不杀别人的进程。
    func stop() {
        defer {
            process = nil
            attached = false
            closeLauncherLog()
        }
        guard let running = process, running.isRunning else { return }

        running.terminate()
        let deadline = Date().addingTimeInterval(3)
        while running.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if running.isRunning {
            kill(running.processIdentifier, SIGKILL)
        }
    }

    func updatePort(_ newPort: Int) {
        guard newPort != port else { return }
        stop()
        port = newPort
    }

    // MARK: - 内部

    private func waitForHealth(seconds: Int) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(seconds))
        while Date() < deadline {
            if Task.isCancelled { throw CancellationError() }
            if let running = process, !running.isRunning {
                let code = running.terminationStatus
                if let detail = recentFailureDetail() {
                    throw HostError.launchFailed("后端进程已退出（退出码 \(code)）：\(detail)")
                }
                throw HostError.launchFailed("后端进程已退出（退出码 \(code)），请查看 logs/backend.log")
            }
            if await healthClient.health() { return }
            try await Task.sleep(nanoseconds: 400_000_000)
        }
        throw HostError.healthTimeout(seconds: seconds)
    }

    // MARK: - 失败原因（SERVICE-010）

    /// 后端异常退出时找一条可读原因：优先 backend.log 最近一条 ERROR/FATAL 记录，
    /// 其次 launcher.log 本次启动追加的最后一行（例如 Python traceback 尾行）。
    private func recentFailureDetail() -> String? {
        let logURL = RuntimePaths.logsDirectory.appendingPathComponent("backend.log")
        for line in tailLines(of: logURL).reversed() {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let level = object["level"] as? String,
                  ["ERROR", "FATAL", "CRITICAL"].contains(level.uppercased()) else { continue }
            let body = (object["message"] as? String) ?? (object["error"] as? String) ?? ""
            if !body.isEmpty {
                let event = object["event"] as? String
                return String(((event.map { "\($0)：" } ?? "") + body).prefix(240))
            }
        }
        if let last = appendedLauncherTail().last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return String(last.prefix(240))
        }
        return nil
    }

    private func tailLines(of url: URL, maxBytes: Int = 24_576) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// 只读本次启动之后追加到 launcher.log 的内容，避免上一轮残留误导。
    private func appendedLauncherTail(maxBytes: Int = 8_192) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: RuntimePaths.launcherLogFile) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > launchLogOffset else { return [] }
        let window = UInt64(maxBytes)
        let start = size > window ? max(launchLogOffset, size - window) : launchLogOffset
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private func isPortFree(_ port: Int) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return true }
        defer { close(descriptor) }

        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    private func openLauncherLog() throws -> FileHandle {
        let url = RuntimePaths.launcherLogFile
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        launchLogOffset = handle.offsetInFile
        logHandle = handle
        return handle
    }

    private func closeLauncherLog() {
        try? logHandle?.close()
        logHandle = nil
    }
}
