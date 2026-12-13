import AppKit
import SwiftUI
import WebKit

/// WKWebView 容器。
///
/// S1：整个界面由它承载（八个页面 + 排版）；
/// S3：只保留在「排版」一处 —— 排版引擎依赖 DOM，原生无法替代。
struct WebView: NSViewRepresentable {
    let url: URL
    /// 变化即重载。用于 ⌘R / 「重新载入」菜单。
    let reloadToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        // 用公开属性而非 KVC 改 drawsBackground（后者是私有键，改错会崩）
        view.underPageBackgroundColor = .windowBackgroundColor
        view.load(URLRequest(url: url))
        context.coordinator.loadedURL = url
        context.coordinator.loadedToken = reloadToken
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.loadedURL != url || coordinator.loadedToken != reloadToken else { return }
        coordinator.loadedURL = url
        coordinator.loadedToken = reloadToken
        view.load(URLRequest(url: url))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?
        var loadedToken: Int = 0

        /// 站内（127.0.0.1）留在 WebView，外部链接交给默认浏览器。
        /// 不这么做，工作台会退化成浏览器，且外链会顶掉当前工作页。
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let target = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if target.scheme == "http" || target.scheme == "https" {
                let isLocal = target.host == "127.0.0.1" || target.host == "localhost"
                if isLocal {
                    decisionHandler(.allow)
                } else {
                    NSWorkspace.shared.open(target)
                    decisionHandler(.cancel)
                }
                return
            }
            // mailto: / file: 等交给系统
            if target.scheme != "about" {
                NSWorkspace.shared.open(target)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
