import AppKit
import SwiftUI

/// 菜单栏菜单（PRD 4.5 TRAY-001…008）。
struct StatusMenuView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(TrayManager.summary(state: model.state, port: model.port))

        Divider()

        Button("打开主窗口") { model.openMainWindow() }
            .keyboardShortcut(",", modifiers: .command)

        Button("打开工作台") { model.openWorkbench() }
            .keyboardShortcut("o", modifiers: .command)

        if model.state.isActive || model.state.isBusy {
            Button("重启服务") { Task { await model.restart() } }
                .disabled(model.state.isBusy)
            Button("停止服务") { Task { await model.stop() } }
                .disabled(model.state.isBusy)
        } else {
            Button("启动服务") { Task { await model.start() } }
                .disabled(model.state.isBusy)
        }

        if let error = model.lastError {
            Divider()
            Text("最近错误：\(error)")
        }

        if model.setup?.onboarding?.completed == false {
            Button("首次配置引导…") { model.presentOnboarding() }
                .disabled(!model.state.isActive)
        }

        Divider()

        Button("查看日志") { model.openLogDirectory() }

        Divider()

        Button("退出 Wayne OS") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
