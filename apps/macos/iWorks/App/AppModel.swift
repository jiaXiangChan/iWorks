import AppKit
import Combine
import Foundation
import SwiftUI

/// 桌面管理层的状态中枢（TAS 2.1 第一层 / PRD 4.2–4.5、4.10、5.x）。
///
/// 不承载业务：所有数据都通过本机 API 取，进程生命周期交给 `PythonHost`，
/// 恢复策略交给 `ServiceManager`。界面只读这里的 @Published。
@MainActor
final class AppModel: ObservableObject {

    // MARK: - 服务
    @Published private(set) var state: ServiceState = .stopped
    @Published private(set) var serviceMessage = "尚未启动"
    @Published private(set) var lastError: String?
    @Published private(set) var status: ServiceStatus?
    @Published private(set) var systemInfo: SystemInfo?

    // MARK: - 配置 / 数据源
    @Published private(set) var config: AppConfig?
    @Published private(set) var dataSourceReport: DataSourceReport?
    @Published var vaultPath: String = ""
    @Published var ignoreDirs: [String] = []
    @Published var vaultPollSeconds: Int = 30
    @Published var autoRefreshSeconds: Int = 60
    @Published var calendarNames: [String] = []
    @Published private(set) var systemCalendars: [String] = []
    @Published var port: Int
    @Published var assetRules: [AssetRule] = []

    // MARK: - 权限
    @Published private(set) var startupState: LaunchAtLoginState = .unavailable
    /// START-006：最近一次开启/关闭自启动失败的原因（成功后清空）。
    @Published private(set) var startupError: String?
    @Published private(set) var calendarPermission: CalendarManager.Permission = .unknown
    @Published private(set) var notificationStatus = "未申请"

    // MARK: - 初始化 / 自检
    @Published private(set) var setup: SetupSnapshot?
    @Published private(set) var checks: SetupChecks?
    @Published private(set) var legacyImport: LegacyImportResult?
    @Published private(set) var configNotice: String?
    @Published private(set) var showOnboarding = false
    @Published private(set) var setupBusy = false

    @Published private(set) var busy = false

    // MARK: - 主窗口导航

    /// 主窗口左侧导航滑轨的选中项（nil 时按「iWorks 监控」处理）。
    @Published var selectedSection: SidebarSection? = .monitor

    private var host: PythonHost
    private var lifecycle = ServiceManager()
    private var monitorTask: Task<Void, Never>?
    private var calendarAgent = CalendarAgent()
    private var userStopped = false
    private var transition = false
    private var launcherSettings: RuntimePaths.LauncherSettings
    private var onboardingWindow: NSWindow?
    private var onboardingAutoShown = false
    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = RuntimePaths.loadLauncherSettings()
        launcherSettings = settings
        port = settings.port
        host = PythonHost(port: settings.port)
        startupState = StartupManager.state
        calendarPermission = CalendarManager.currentStatus()
        observePermissions()

        Task { await bootstrap() }
    }

    /// 监听日历授权变化与 App 重新激活（用户从系统设置返回时刷新权限状态）。
    private func observePermissions() {
        NotificationCenter.default.publisher(for: CalendarManager.permissionDidChangeNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    self.applyCalendarPermission(CalendarManager.currentStatus())
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.refreshPermissions()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - 派生展示

    var uptimeText: String {
        guard let seconds = status?.uptimeSeconds else { return "—" }
        let total = max(0, seconds)
        let day = total / 86400
        let hour = (total % 86400) / 3600
        let minute = (total % 3600) / 60
        if day > 0 { return "\(day) 天 \(hour) 小时" }
        if hour > 0 { return "\(hour) 小时 \(minute) 分" }
        if minute > 0 { return "\(minute) 分" }
        return "\(total) 秒"
    }

    var workbenchURL: URL { host.baseURL }
    var usingExternalInstance: Bool { host.attached }

    var appName: String {
        (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleName"] as? String)
            ?? "iWorks"
    }

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    private var client: APIClient {
        APIClient(baseURL: host.baseURL, token: RuntimePaths.apiToken())
    }

    // MARK: - 启动 / 停止 / 重启

    func bootstrap() async {
        await refreshPermissions()
        await start()
        // 手动打开（非登录项）时直接进入主窗口；首次引导未完成时由引导窗口接管；
        // 启动失败必须打开主窗口展示失败原因（SERVICE-010）。
        let launchedAtLogin = AppDelegate.launchedAsLoginItem
        if !showOnboarding && (!launchedAtLogin || state == .error) {
            openMainWindow()
        }
    }

    func start() async {
        guard !busy else { return }
        busy = true
        transition = true
        state = .starting
        serviceMessage = "正在启动服务…"
        lastError = nil
        calendarAgent.stop()
        defer {
            busy = false
            transition = false
        }

        do {
            try await host.start()
            guard await client.health() else {
                throw PythonHost.HostError.healthTimeout(seconds: 5)
            }
            lifecycle.recordHealthy()
            userStopped = false
            state = .running
            serviceMessage = "服务已就绪"
            await refreshStatus()
            await loadConfig()
            await loadSetup()
            startMonitoring()
            // 系统日历代理：服务就绪后开始长轮询命令并按间隔自动同步日程快照
            calendarAgent.start(client: client)
        } catch {
            lifecycle.recordFailure()
            state = .error
            serviceMessage = "启动失败"
            lastError = error.localizedDescription
            calendarAgent.stop()
            startMonitoring()
        }
    }

    func stop() async {
        guard !busy else { return }
        transition = true
        userStopped = true
        calendarAgent.stop()
        let attached = host.attached
        host.stop()
        status = nil
        state = .stopped
        serviceMessage = "服务已停止"
        transition = false
    }

    func restart() async {
        guard !busy else { return }
        transition = true
        userStopped = false
        state = .restarting
        serviceMessage = "正在重启服务…"
        calendarAgent.stop()
        host.stop()
        transition = false
        await start()
    }

    func applyPort() async {
        guard (1024...65535).contains(port) else {
            lastError = "端口需在 1024 到 65535 之间"
            return
        }
        launcherSettings.port = port
        RuntimePaths.saveLauncherSettings(launcherSettings)
        host.updatePort(port)
        await restart()
    }

    // MARK: - 状态刷新

    private func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self else { return }
                await self.poll()
            }
        }
    }

    private func poll() async {
        guard !busy, !transition else { return }

        if host.isRunning {
            guard await client.health() else {
                if state.isActive {
                    state = .degraded
                    serviceMessage = "健康检查失败，服务可能无响应"
                }
                return
            }
            if let latest = try? await client.serviceStatus() {
                status = latest
                state = latest.state == "degraded" ? .degraded : .running
                serviceMessage = latest.degradedTasks.isEmpty ? "服务运行中" : "部分任务异常"
            } else if !state.isActive {
                state = .running
                serviceMessage = "服务运行中"
            }
            return
        }

        // 进程已不在：只在「之前是运行态」时判为崩溃，避免用户主动停止后被拉起
        guard !userStopped, state.isActive || state.isBusy else { return }
        lifecycle.recordFailure()
        guard lifecycle.shouldAutoRestart(userStopped: userStopped) else {
            state = .error
            serviceMessage = "已停止自动恢复"
            lastError = lifecycle.failureHint
            return
        }

        state = .restarting
        serviceMessage = "服务异常中断，\(Int(lifecycle.backoff)) 秒后自动恢复"
        lastError = "服务已中断，正在自动恢复"
        try? await Task.sleep(nanoseconds: UInt64(lifecycle.backoff * 1_000_000_000))
        guard !userStopped else { return }
        await start()
    }

    func refreshStatus() async {
        guard host.isRunning, await client.health() else { return }
        if let latest = try? await client.serviceStatus() {
            status = latest
            state = latest.state == "degraded" ? .degraded : .running
        }
        if let info = try? await client.systemInfo() {
            systemInfo = info
        }
    }

    // MARK: - 配置

    func loadConfig() async {
        guard host.isRunning else { return }
        do {
            let envelope = try await client.config()
            applyConfig(envelope)
            try await alignPort(with: envelope.config.service.port)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func applyConfig(_ envelope: ConfigEnvelope) {
        config = envelope.config
        let workspace = envelope.config.workspace
        vaultPath = workspace.vaultPath
        ignoreDirs = workspace.ignoreDirs
        let polling = envelope.config.polling
        vaultPollSeconds = polling.vaultPollSeconds
        autoRefreshSeconds = polling.autoRefreshSeconds
        calendarNames = envelope.config.calendar.names
    }

    /// 启动参数里的端口是「管理层事实」，后端配置里的端口是「持久化事实」。
    /// 两者不一致时以管理层为准写回，避免下次启动读到旧端口。
    private func alignPort(with configPort: Int) async throws {
        guard configPort != port else { return }
        let envelope = try await client.updateConfig(ConfigPatch(service: .init(port: port)))
        config = envelope.config
    }

    @discardableResult
    func saveVaultPath(_ value: String? = nil) async -> Bool {
        let path = (value ?? vaultPath).trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let envelope = try await client.updateConfig(ConfigPatch(workspace: .init(vaultPath: path)))
            applyConfig(envelope)
            configNotice = nil
            serviceMessage = "Vault 路径已保存"
            lastError = nil
            return true
        } catch {
            configNotice = nil
            lastError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func testDataSource(_ value: String? = nil) async -> DataSourceReport? {
        let path = (value ?? vaultPath).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            lastError = "请先选择 Vault 文件夹"
            return nil
        }
        do {
            let report = try await client.testDataSource(path: path)
            dataSourceReport = report
            lastError = nil
            return report
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// 读取资产分类规则列表（与 Web 端分类卡片使用同一份规则文件）。
    func loadAssetRules() async {
        guard host.isRunning else { return }
        do {
            let envelope = try await client.assetRules()
            assetRules = envelope.rules
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// 新增分类规则并立即重分类；成功后刷新列表。
    @discardableResult
    func addAssetRule(path: String, name: String, icon: String, iconColor: String, seq: Int) async -> Bool {
        guard host.isRunning else {
            lastError = "服务未运行，暂不能保存分类规则"
            return false
        }
        do {
            let envelope = try await client.addAssetRule(
                AssetRuleDraft(path: path, name: name, icon: icon, iconColor: iconColor, seq: seq)
            )
            assetRules = envelope.rules
            configNotice = "分类规则已添加"
            lastError = nil
            return true
        } catch {
            configNotice = nil
            lastError = error.localizedDescription
            return false
        }
    }

    /// 移除指定序号的分类规则。
    func removeAssetRule(at index: Int) async {
        guard host.isRunning else {
            lastError = "服务未运行，暂不能修改分类规则"
            return
        }
        do {
            let envelope = try await client.removeAssetRule(index: index)
            assetRules = envelope.rules
            configNotice = "分类规则已移除"
            lastError = nil
        } catch {
            configNotice = nil
            lastError = error.localizedDescription
        }
    }

    /// 编辑指定序号的分类规则并立即重分类；成功后刷新列表。
    @discardableResult
    func updateAssetRule(
        at index: Int,
        path: String,
        name: String,
        icon: String,
        iconColor: String,
        seq: Int
    ) async -> Bool {
        guard host.isRunning else {
            lastError = "服务未运行，暂不能修改分类规则"
            return false
        }
        do {
            let envelope = try await client.updateAssetRule(
                index: index,
                draft: AssetRuleDraft(path: path, name: name, icon: icon, iconColor: iconColor, seq: seq)
            )
            assetRules = envelope.rules
            configNotice = "分类规则已更新"
            lastError = nil
            return true
        } catch {
            configNotice = nil
            lastError = error.localizedDescription
            return false
        }
    }

    /// 清空页面提示与错误（打开新增 / 编辑表单前调用）。
    func clearMessages() {
        configNotice = nil
        lastError = nil
    }

    /// 保存数据源与轮询配置（浏览器只作工作台，配置统一在桌面端软件完成）。
    func saveWorkspaceConfig() async {
        guard host.isRunning else {
            lastError = "服务未运行，暂不能保存配置"
            return
        }
        let patch = ConfigPatch(
            workspace: .init(
                vaultPath: vaultPath.trimmingCharacters(in: .whitespacesAndNewlines),
                ignoreDirs: ignoreDirs
            ),
            polling: .init(
                vaultPollSeconds: vaultPollSeconds,
                autoRefreshSeconds: autoRefreshSeconds
            ),
            calendar: .init(names: calendarNames)
        )
        do {
            let envelope = try await client.updateConfig(patch)
            applyConfig(envelope)
            let restart = envelope.requiresRestart ?? []
            let notice = restart.isEmpty
                ? "配置已保存"
                : "配置已保存；\(restart.joined(separator: "、")) 需重启服务生效"
            configNotice = notice
            serviceMessage = notice
            lastError = nil
            // 日历选择变化后立即补一次快照，让 Web 端尽快只显示所选日历
            calendarAgent.syncSnapshotNow(client: client)
        } catch {
            configNotice = nil
            lastError = error.localizedDescription
        }
    }

    // MARK: - 权限

    // MARK: - 初始化 / 自检

    /// 读取首次启动与自检状态（APP-003/004/005）。只在启动成功与用户手动触发时调用：
    /// 后端这一步会扫旧项目目录，不能放进 4 秒轮询里。
    func loadSetup() async {
        guard host.isRunning else { return }
        do {
            let snapshot = try await client.setup()
            setup = snapshot
            checks = snapshot.checks
            if snapshot.onboarding?.completed == false, !onboardingAutoShown {
                onboardingAutoShown = true
                presentOnboarding()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - 首次配置引导（APP-006，桌面端承载）

    /// 打开桌面端三步配置引导窗口；首次启动未完成时自动弹出，也可从设置/菜单栏重开。
    func presentOnboarding() {
        guard modelReadyForSetup else { return }
        showOnboarding = true
        if let window = onboardingWindow, window.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        onboardingWindow?.close()
        onboardingWindow = nil

        let controller = NSHostingController(rootView: OnboardingView(model: self))
        let window = NSWindow(contentViewController: controller)
        window.title = "iWorks 首次配置引导"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 720, height: 640))
        window.minSize = NSSize(width: 640, height: 540)
        window.center()
        onboardingWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 「稍后再说」或完成后收起引导窗口；不写完成标记。
    func dismissOnboarding() {
        showOnboarding = false
        onboardingWindow?.orderOut(nil)
    }

    private var modelReadyForSetup: Bool {
        host.isRunning || state.isActive || state.isBusy
    }

    /// 标记首次配置引导完成（source = macos）；后端幂等，保留首次完成时间。
    @discardableResult
    func completeOnboarding() async -> Bool {
        guard host.isRunning else {
            lastError = "服务未运行，暂不能完成配置引导"
            return false
        }
        do {
            _ = try await client.completeOnboarding(source: "macos")
            await loadSetup()
            lastError = nil
            serviceMessage = "首次配置引导已完成"
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func rerunChecks() async {
        guard host.isRunning, !setupBusy else { return }
        setupBusy = true
        defer { setupBusy = false }
        do {
            let report = try await client.runChecks()
            checks = report
            serviceMessage = report.ok ? "自检全部通过" : "自检存在未通过项"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func importLegacyConfig() async {
        guard host.isRunning, !setupBusy else { return }
        setupBusy = true
        defer { setupBusy = false }
        do {
            let result = try await client.importLegacy()
            legacyImport = result
            if result.applied {
                serviceMessage = "已导入旧配置 \(result.plan?.mapped.count ?? 0) 项"
                configNotice = "已导入旧配置 \(result.plan?.mapped.count ?? 0) 项"
                await loadConfig()
            } else {
                serviceMessage = result.reason ?? "旧配置中没有可迁移字段"
            }
            lastError = nil
            await loadSetup()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshPermissions() async {
        await Task.yield()
        startupState = StartupManager.state
        applyCalendarPermission(CalendarManager.currentStatus())
        notificationStatus = NotificationManager.statusTitle(await NotificationManager.authorizationStatus())
        refreshSystemCalendars()
    }

    /// 读取系统日历名称列表，供「数据源」页选择要同步/展示的日历。
    func refreshSystemCalendars() {
        systemCalendars = CalendarManager.availableCalendars()
    }

    /// 更新日历授权状态；从未授权变为可用时立即补同步一次日程。
    private func applyCalendarPermission(_ status: CalendarManager.Permission) {
        let previous = calendarPermission
        if calendarPermission != status {
            calendarPermission = status
        }
        if status.isUsable {
            refreshSystemCalendars()
        } else {
            systemCalendars = []
        }
        if !previous.isUsable, status.isUsable, host.isRunning {
            calendarAgent.syncSnapshotNow(client: client)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try StartupManager.setEnabled(enabled)
            launcherSettings.launchAtLogin = enabled
            RuntimePaths.saveLauncherSettings(launcherSettings)
            startupState = StartupManager.state
            startupError = nil
            lastError = nil
            serviceMessage = startupState == .requiresApproval
                ? "登录项已注册，等待系统确认"
                : (enabled ? "已开启登录时自动启动" : "已关闭登录时自动启动")
        } catch {
            let reason = StartupManager.describeFailure(error)
            startupState = StartupManager.state
            startupError = reason
            lastError = "无法\(enabled ? "开启" : "关闭")自启动：\(reason)"
        }
    }

    func requestCalendarAccess() async {
        let wasUsable = calendarPermission.isUsable
        let granted = await CalendarManager.requestAccess()
        let status = CalendarManager.currentStatus()
        applyCalendarPermission(status)
        if granted || status.isUsable {
            serviceMessage = wasUsable ? "日历权限已授权" : "日历权限已授予，正在同步系统日历"
            lastError = nil
        } else {
            serviceMessage = status.guidance
            lastError = nil
        }
    }

    func requestNotificationAccess() async {
        let granted = await NotificationManager.requestAuthorization()
        notificationStatus = NotificationManager.statusTitle(await NotificationManager.authorizationStatus())
        if granted {
            await NotificationManager.send(title: "iWorks", body: "通知通道已就绪。")
        } else {
            serviceMessage = "通知权限未授予；其他功能不受影响"
        }
    }

    // MARK: - 系统动作

    func openWorkbench() {
        NSWorkspace.shared.open(workbenchURL)
    }

    /// 日志统一在浏览器查看：`http://127.0.0.1:<端口>/log`。
    func openLogViewer() {
        NSWorkspace.shared.open(host.baseURL.appendingPathComponent("log"))
    }

    /// 打开 / 置前桌面端主窗口。
    ///
    /// SwiftUI 的 `openWindow` 只在视图层级可用，这里通过通知交给
    /// `MenuBarExtra` 的标签视图执行，避免依赖在新系统上已失效的
    /// `showSettingsWindow:` / `showPreferencesWindow:` 选择器。
    func openMainWindow() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .openMainWindowRequested, object: nil)
        }
    }

    /// 退出路径（同步）：取消监控并回收子进程。
    func shutdownSynchronously() {
        monitorTask?.cancel()
        monitorTask = nil
        calendarAgent.stop()
        host.stop()
    }
}

extension Notification.Name {
    /// 请求打开 / 置前桌面端主窗口。
    static let openMainWindowRequested = Notification.Name("wayne.iworks.openMainWindow")
}
