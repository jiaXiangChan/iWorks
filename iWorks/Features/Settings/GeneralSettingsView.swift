import AppKit
import SwiftUI

/// 通用设置：运行状态 + 数据目录。
///
/// 界面上**不出现**扫描间隔、去抖、超时这类工程参数（设计与主题规范 1.3 第 10 条）。
struct GeneralSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vault: VaultService

    var body: some View {
        Form {
            Section("库与索引") {
                LabeledContent("库") {
                    Text(model.config.config.vaultURL?.path ?? "未连接")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                LabeledContent("状态") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(statusText)
                    }
                }
                LabeledContent("已索引") {
                    Text("\(vault.stats.total) 篇 Markdown · \(vault.stats.notes) 条备注")
                        .foregroundStyle(.secondary)
                }
                if let error = model.bootstrapError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("数据目录") {
                LabeledContent("位置") {
                    Text(RuntimePaths.appSupport.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                HStack(spacing: 10) {
                    Button("在访达中显示") {
                        NSWorkspace.shared.open(RuntimePaths.appSupport)
                    }
                    Button("打开日志") {
                        NSWorkspace.shared.open(RuntimePaths.logs)
                    }
                    Spacer()
                }
            }

            Section {
                Text("iWorks 只在你的库上做只读扫描与分类；唯一会写库的地方是待办勾选、灵感速记、内容状态这几条受控写路径。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private var statusColor: Color {
        switch vault.phase {
        case .ready: return .green
        case .scanning: return .orange
        case .failed: return .red
        case .unconfigured: return .secondary
        }
    }

    private var statusText: String {
        switch vault.phase {
        case .ready: return "已就绪"
        case .scanning: return "扫描中…"
        case .failed(let message): return "不可用：\(message)"
        case .unconfigured: return "未连接库"
        }
    }
}
