import Combine
import Foundation
import SwiftUI

/// App 级状态：配置 / 库服务 / 当前页面 / 首次设置门。
///
/// 这里不再拉起 Python 后端 —— 原生模块自己读写文件与索引。
/// （旧版 `PythonHost` 暂时留着，等「排版工作台」接入 Web 引擎时再用。）
@MainActor
final class AppModel: ObservableObject {

    @Published var selectedPage: AppPage = .assets
    /// 首次设置门：没选库、或用户主动重跑首次设置时为 true。
    @Published var showsSetup: Bool = false
    @Published private(set) var bootstrapError: String?

    let config: ConfigStore
    let vault: VaultService
    private var cancellables: Set<AnyCancellable> = []

    init(config: ConfigStore? = nil) {
        let store = config ?? ConfigStore()
        self.config = store
        self.vault = VaultService(configStore: store)

        // 手改 user.yaml 也要生效：配置变了 → 同步规则 → 重分类（1–2 秒内）。
        store.$config
            .dropFirst()
            .sink { [weak self] newConfig in
                guard let self else { return }
                Task { @MainActor in await self.vault.syncRules(from: newConfig) }
            }
            .store(in: &cancellables)
    }

    func start() async {
        // 单元测试的宿主就是这个 App：不碰真实配置与用户的库，测试自己造临时目录。
        guard !Self.isRunningTests else { return }

        do {
            try RuntimePaths.ensureDirectories()
        } catch {
            bootstrapError = "数据目录建不出来：\(error.localizedDescription)"
        }

        config.startWatching()
        showsSetup = !config.config.onboardingCompleted
        await vault.bootstrap()
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    func finishSetup() {
        showsSetup = false
        config.mutate { $0.onboardingCompleted = true }
    }

    func reopenSetup() {
        showsSetup = true
    }

    var vaultName: String {
        config.config.vaultURL?.lastPathComponent ?? "未连接库"
    }

    var dataDirectory: URL { RuntimePaths.appSupport }
}
