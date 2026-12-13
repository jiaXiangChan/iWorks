import Foundation

/// 侧栏导航项。
///
/// S1：每一项对应旧版 `www/page/<rawValue>.html`，由 WKWebView 加载；
/// S3：逐项替换成原生视图，本枚举作为唯一映射表保持不变。
enum AppPage: String, CaseIterable, Identifiable {
    case briefing
    case launcher
    case assets
    case content
    case photo
    case learn
    case calendar
    case reminders
    case doc

    var id: String { rawValue }

    /// 主导航：S1 全部走 Web，S3 起逐项原生化。
    static let primary: [AppPage] = [
        .briefing, .launcher, .assets, .content, .photo, .learn, .calendar, .reminders,
    ]

    /// 工具区：排版强依赖 DOM，永久保留 Web（见 docs/数据层设计.md）。
    static let tools: [AppPage] = [.doc]

    var title: String {
        switch self {
        case .briefing: return "今天"
        case .launcher: return "启动器"
        case .assets: return "资产"
        case .content: return "内容"
        case .photo: return "摄影"
        case .learn: return "学习"
        case .calendar: return "日历"
        case .reminders: return "提醒"
        case .doc: return "排版"
        }
    }

    var symbol: String {
        switch self {
        case .briefing: return "sun.horizon"
        case .launcher: return "square.grid.2x2"
        case .assets: return "archivebox"
        case .content: return "text.alignleft"
        case .photo: return "camera"
        case .learn: return "book"
        case .calendar: return "calendar"
        case .reminders: return "bell"
        case .doc: return "doc.richtext"
        }
    }

    /// 旧版页面文件名。服务端把页面挂在根路径（`/briefing.html`），不是 `/page/`。
    var legacyFile: String { "\(rawValue).html" }
}
