import Foundation

/// 后端 REST 客户端。
///
/// S1 只用于健康检查；S2 起各模块原生化时，请求从这里长出来（列表、保存、状态写回）。
struct APIClient {
    let baseURL: URL

    /// `GET /api/health`。后端未就绪时返回 false 而非抛错 —— 轮询期间「还没起来」是常态。
    func health() async -> Bool {
        guard let url = URL(string: "\(baseURL.absoluteString)/api/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }
}
