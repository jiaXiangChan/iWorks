import SwiftUI

/// 主题令牌（纸面工作台，默认主题）。
///
/// 业务视图**不许写死颜色** —— 全部从这里取（设计与主题规范 3.1 / 3.2）。
/// 墨面顶栏与照片主题后续接入时，只需换一份令牌，不改视图。
struct ThemeTokens {
    let canvas: Color
    let card: Color
    let border: Color
    let structure: Color
    let structureSoft: Color
    let accent: Color
    let textPrimary: Color
    let textSecondary: Color
    let lavender: Color
    let goldWash: Color
    let radiusCard: CGFloat
    let radiusControl: CGFloat

    static let paper = ThemeTokens(
        canvas: Color(hex: 0xF7F5F0),
        card: Color.white,
        border: Color(hex: 0xE4DFD2),
        structure: Color(hex: 0x26215C),
        structureSoft: Color(hex: 0x3C3489),
        accent: Color(hex: 0xEF9F27),
        textPrimary: Color(hex: 0x1C1B2A),
        textSecondary: Color(hex: 0x908DA3),
        lavender: Color(hex: 0xEFEDFB),
        goldWash: Color(hex: 0xFBF4E6),
        radiusCard: 14,
        radiusControl: 8
    )

    /// 当前生效的主题。V1 先固定纸面；主题切换在「主题与外观」模块接入。
    static var current: ThemeTokens { .paper }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 卡片外观：白底 + 细描边 + 大圆角。全 App 统一，避免每页各写一套。
struct PaperCard: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(ThemeTokens.current.card)
            .clipShape(RoundedRectangle(cornerRadius: ThemeTokens.current.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: ThemeTokens.current.radiusCard, style: .continuous)
                    .stroke(ThemeTokens.current.border, lineWidth: 1)
            )
    }
}

extension View {
    func paperCard(padding: CGFloat = 16) -> some View {
        modifier(PaperCard(padding: padding))
    }
}

/// 空状态：说清「为什么空 + 下一步做什么」，不写「暂无数据」。
struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var actions: [EmptyStateAction] = []

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(ThemeTokens.current.textSecondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(ThemeTokens.current.textPrimary)
            Text(message)
                .font(.callout)
                .foregroundStyle(ThemeTokens.current.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if !actions.isEmpty {
                HStack(spacing: 10) {
                    ForEach(actions) { action in
                        Button(action.title, action: action.run)
                    }
                }
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

struct EmptyStateAction: Identifiable {
    let id = UUID()
    let title: String
    let run: () -> Void
}

/// 内联错误条：全局约定是「内联呈现 + 可复制详情」，不弹窗轰炸。
struct InlineErrorBanner: View {
    let message: String
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(ThemeTokens.current.accent)
            Text(message)
                .font(.callout)
                .foregroundStyle(ThemeTokens.current.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let onDismiss {
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(ThemeTokens.current.textSecondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(ThemeTokens.current.goldWash)
        .clipShape(RoundedRectangle(cornerRadius: ThemeTokens.current.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ThemeTokens.current.radiusControl, style: .continuous)
                .stroke(ThemeTokens.current.accent.opacity(0.35), lineWidth: 1)
        )
    }
}
