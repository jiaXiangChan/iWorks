import AppKit
import SwiftUI

/// 桌面端视觉令牌。
///
/// 原则：布局、控件、材质与字体遵循 macOS 原生规范（系统语义色、SF 字体、
/// 原生侧边栏与窗口行为）；品牌只叠加「深空靛紫 + 暖金」做强调与识别，
/// 不改造系统控件的形状与质感。
enum BrandTheme {

    /// 品牌主色：浅色外观用深空靛紫 #3C3489，深色外观提亮以保证对比度。
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.62, green: 0.59, blue: 0.96, alpha: 1)
            : NSColor(srgbRed: 0.235, green: 0.204, blue: 0.537, alpha: 1)
    })

    /// 暖金 #EF9F27：只用于品牌标记等小面积强调，不做大面积填充。
    static let gold = Color(red: 0.937, green: 0.624, blue: 0.153)

    /// 品牌图标底色（深空靛紫渐变）。
    static let iconGradientTop = Color(red: 0.345, green: 0.298, blue: 0.714)
    static let iconGradientBottom = Color(red: 0.173, green: 0.145, blue: 0.420)

    // MARK: - 语义背景（随浅色 / 深色外观自动切换）

    static let pageBackground = Color(nsColor: .windowBackgroundColor)
    static let sidebarBackground = Color(nsColor: .windowBackgroundColor)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let fieldBackground = Color(nsColor: .textBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor).opacity(0.5)
    static let subtleFill = Color.primary.opacity(0.04)
}

/// 时间与展示格式的统一出口，避免各页面各写一套。
enum AppFormat {

    private static let isoParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    static func dateTime(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "—" }
        guard let date = isoParser.date(from: iso) else { return iso }
        return dateTimeFormatter.string(from: date)
    }

    static func shortTime(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "—" }
        guard let date = isoParser.date(from: iso) else { return iso }
        return shortTimeFormatter.string(from: date)
    }
}
