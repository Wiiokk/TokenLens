import Foundation

/// A balance key belongs only in the Authorization header of this one endpoint.
enum DeepSeekBalanceClient {
    private static let endpoint = URL(string: "https://api.deepseek.com/user/balance")!

    static func acceptsKey(_ value: String) -> Bool {
        value.hasPrefix("sk-") && value.utf8.count > 3 && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func request(key: String) throws(DeepSeekBalance.BalanceError) -> URLRequest {
        guard acceptsKey(key) else {
            throw .init(message: tr("格式不对：DeepSeek 的 API Key 以 sk- 开头"))
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
    }

    static func fetch(key: String) async throws(DeepSeekBalance.BalanceError) -> DeepSeekBalance {
        let request = try request(key: key)
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            return try parse(data, response: response)
        } catch let error as DeepSeekBalance.BalanceError {
            throw error
        } catch {
            // Transport errors may contain URLs or request details. Never surface them to the UI.
            throw .init(message: tr("未收到有效的余额查询响应"))
        }
    }

    static func parse(_ data: Data, response: URLResponse) throws -> DeepSeekBalance {
        guard let http = response as? HTTPURLResponse, http.url == endpoint else {
            throw DeepSeekBalance.BalanceError(message: tr("未收到有效的余额查询响应"))
        }
        return try DeepSeekBalance.parse(data, status: http.statusCode)
    }

    final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
