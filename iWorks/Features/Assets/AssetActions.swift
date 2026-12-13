import AppKit
import Foundation

/// 「跳编辑器」「在访达中显示」「复制路径」—— 都走系统接口，不拼脚本。
enum AssetActions {

    /// 优先 Obsidian 深链，未安装则用系统默认程序打开文件。
    static func openInEditor(record: AssetRecord, vaultURL: URL?) {
        guard let fileURL = absoluteURL(for: record, vaultURL: vaultURL) else { return }

        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: fileURL.path)]
        if let url = components.url, NSWorkspace.shared.open(url) {
            return
        }
        NSWorkspace.shared.open(fileURL)
    }

    static func revealInFinder(record: AssetRecord, vaultURL: URL?) {
        guard let fileURL = absoluteURL(for: record, vaultURL: vaultURL) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    static func copyPath(record: AssetRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(record.path, forType: .string)
    }

    static func absoluteURL(for record: AssetRecord, vaultURL: URL?) -> URL? {
        guard let vaultURL else { return nil }
        let url = vaultURL.appendingPathComponent(record.path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 读正文用于预览。读不到就返回 nil，由界面显示可读错误，而不是空白。
    static func readBody(record: AssetRecord, vaultURL: URL?) -> String? {
        guard let url = absoluteURL(for: record, vaultURL: vaultURL),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Frontmatter.parse(text).body
    }
}
