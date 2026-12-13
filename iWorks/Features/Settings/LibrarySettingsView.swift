import AppKit
import SwiftUI

/// 库设置：路径 / 换库 / 目录映射规则 / 强制重扫。
struct LibrarySettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var config: ConfigStore
    @EnvironmentObject private var vault: VaultService

    @State private var showRules = false
    @State private var showRebuildConfirm = false
    @State private var showRepropose = false

    var body: some View {
        Form {
            Section("库") {
                LabeledContent("路径") {
                    Text(config.config.vaultURL?.path ?? "未连接")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                HStack(spacing: 10) {
                    Button("换库…") { model.reopenSetup() }
                    Button("按当前库重新识别目录…") { showRepropose = true }
                        .disabled(config.config.vaultPath == nil)
                    Spacer()
                }
                Text("换库不会删除任何本地数据：备注、规则按新的库重新对应，旧索引会被重建。目录结构变了（新增/改名）也可以用「重新识别」重出一份提案。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("目录映射规则") {
                LabeledContent("规则条数") {
                    Text("\(vault.rules.count) 条（含末尾 `**` 兜底）")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button("编辑规则…") { showRules = true }
                    Button("查看命中的分类") { model.selectedPage = .assets }
                    Spacer()
                }
                Text("规则顺序 = 匹配顺序，第一条命中生效。改完立刻重分类，不需要重启。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("维护") {
                HStack(spacing: 10) {
                    Button("强制全量扫描") { showRebuildConfirm = true }
                        .disabled(vault.phase == .scanning)
                    if vault.phase == .scanning {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                Text("全量扫描会重新读取所有 Markdown。备注、规则与配置不受影响。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showRules) {
            RulesEditorView(rules: vault.rules) { newRules in
                Task { await vault.applyRules(newRules) }
            }
            .environmentObject(vault)
        }
        .sheet(isPresented: $showRepropose) {
            VaultSetupView(
                allowCancel: true,
                presentedAsSheet: true,
                initialURL: config.config.vaultURL
            )
            .environmentObject(vault)
            .environmentObject(config)
        }
        .confirmationDialog(
            "重新读取库里所有 Markdown？文件多时耗时较长，但不会修改你的文件。",
            isPresented: $showRebuildConfirm,
            titleVisibility: .visible
        ) {
            Button("开始全量扫描", role: .destructive) {
                Task { await vault.scan(full: true) }
            }
            Button("取消", role: .cancel) {}
        }
    }
}
