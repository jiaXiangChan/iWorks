import Foundation

/// 文件访问的双轨收敛点（数据与存储设计第七节）。
///
/// 当前构建是**公证版语义**（不沙盒）：直接用路径。书签仍然保存 ——
/// 一是沙箱版将来要用同一份配置，二是跨机器/移动目录后还能尝试解析。
enum FileAccess {

    /// 为一个目录生成安全书签。失败不阻断选择（非沙箱版不需要书签也能读）。
    static func makeBookmark(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    /// 解析书签；`isStale == true` 表示目录被移动过，需要重新选择。
    static func resolve(bookmark: Data) -> (url: URL, isStale: Bool)? {
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        return (url, stale)
    }

    /// 成对包住 `startAccessing…` / `stopAccessing…`；非沙箱下 start 返回 false 也照常读。
    static func withAccess<T>(to url: URL, _ body: () throws -> T) rethrows -> T {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    /// 库目录是否仍然存在（授权失效时提示重选，但**不清任何本地数据**）。
    static func isReachable(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
