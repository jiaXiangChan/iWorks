import AppKit
import SwiftUI

// MARK: - 品牌标记

/// 侧边栏与关于页共用的品牌标记：深空靛紫渐变底 + 暖金 iW。
struct BrandMark: View {
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [BrandTheme.iconGradientTop, BrandTheme.iconGradientBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
            )
            .overlay(
                Text("iW")
                    .font(.system(size: size * 0.40, weight: .bold, design: .rounded))
                    .foregroundStyle(BrandTheme.gold)
                    .offset(y: -size * 0.01)
            )
            .frame(width: size, height: size)
    }
}

// MARK: - 页面骨架

/// 统一的页面滚动容器：统一左右边距、最大内容宽度与背景。
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content()
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BrandTheme.pageBackground)
    }
}

/// 页面标题区：左侧标题 + 说明，右侧放本页主操作。
struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let trailing: Trailing

    init(_ title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                trailing
            }
            .padding(.top, 4)
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - 卡片

/// 统一的内容卡片：与系统分组设置一致的圆角、描边与语义背景。
struct Card<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    var trailing: AnyView? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if title != nil || trailing != nil {
                HStack(alignment: .center, spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(BrandTheme.accent)
                            .frame(width: 20, height: 20)
                            .background(
                                BrandTheme.accent.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    if let title {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    Spacer(minLength: 8)
                    if let trailing {
                        trailing
                    }
                }
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            BrandTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(BrandTheme.hairline, lineWidth: 1)
        )
    }
}

/// 卡片内的次级分组底色，用于路径、检测结果等嵌套信息。
struct InsetBox<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            BrandTheme.subtleFill,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(BrandTheme.hairline, lineWidth: 1)
        )
    }
}

// MARK: - 访达目录选择

/// 数据源配置统一走系统访达窗口选择文件夹，不提供手输输入框。
enum FolderPicker {

    /// 弹出系统目录选择面板；取消返回 nil。
    @MainActor
    static func chooseFolder(
        title: String,
        message: String? = nil,
        startingAt: URL? = nil
    ) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message ?? ""
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.resolvesAliases = true
        if let startingAt {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: startingAt.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                panel.directoryURL = startingAt
            }
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 弹出系统目录选择面板（可多选目录）；取消返回空数组。
    @MainActor
    static func chooseFolders(
        title: String,
        message: String? = nil,
        startingAt: URL? = nil
    ) -> [URL] {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message ?? ""
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.resolvesAliases = true
        if let startingAt {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: startingAt.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                panel.directoryURL = startingAt
            }
        }
        return panel.runModal() == .OK ? panel.urls : []
    }
}

/// 数据源路径选择卡片：只读展示当前路径，点击弹出访达窗口重新选择。
struct PathPickerField: View {
    let placeholder: String
    let path: String
    var compact: Bool = false
    let action: () -> Void

    @State private var hovering = false

    private var trimmedPath: String {
        path.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isEmpty: Bool { trimmedPath.isEmpty }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(BrandTheme.accent)
                Text(isEmpty ? placeholder : trimmedPath)
                    .font(
                        .system(
                            size: compact ? 12 : 12.5,
                            weight: isEmpty ? .regular : .medium,
                            design: isEmpty ? .default : .monospaced
                        )
                    )
                    .foregroundStyle(isEmpty ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text("选择…")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(BrandTheme.accent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 7 : 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                hovering ? BrandTheme.accent.opacity(0.08) : BrandTheme.fieldBackground,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        hovering ? BrandTheme.accent.opacity(0.45) : BrandTheme.hairline,
                        lineWidth: hovering ? 1.2 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(isEmpty ? placeholder : trimmedPath)
    }
}

// MARK: - 信息行 / 指标 / 状态

/// 左标签右值的键值行，值可选中复制。
struct KVRow: View {
    let label: String
    let value: String
    var mono: Bool = false
    var valueColor: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// 监控页顶部的等宽指标单元。
struct MetricTile: View {
    let label: String
    let value: String
    var caption: String? = nil
    var mono: Bool = true
    var valueColor: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(
                    mono
                        ? .system(size: 19, weight: .semibold, design: .monospaced)
                        : .system(size: 19, weight: .semibold)
                )
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .textSelection(.enabled)
            if let caption {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 小号状态胶囊（圆点 + 文案 + 低饱和底色）。
struct StatusChip: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.10), in: Capsule())
    }
}

/// 说明性小字。
struct CaptionNote: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

/// 错误 / 告警提示条。
struct ErrorCallout: View {
    let text: String
    var tint: Color = .red

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.25), lineWidth: 1)
        )
    }
}
