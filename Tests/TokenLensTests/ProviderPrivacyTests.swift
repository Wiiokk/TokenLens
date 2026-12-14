import Foundation
import Testing
@testable import TokenLens

struct ProviderPrivacyTests {
    @MainActor private final class Reader: ClaudeWebReader {
        let organization = UUID().uuidString
        var fetches: [String] = []
        var onFetch: (() -> Void)?

        func read(_ address: String) async -> (status: Int, text: String)? {
            if address.hasSuffix("/organizations") { return (200, "[{\"uuid\":\"\(organization)\"}]") }
            return (200, #"{"seven_day":{"utilization":20}}"#)
        }

        func fetch(_ path: String) async -> (status: Int, text: String)? {
            fetches.append(path)
            guard let onFetch else { return (200, "[]") }
            onFetch()
            return (200, "[{\"uuid\":\"\(UUID().uuidString)\",\"updated_at\":\"now\"}]")
        }

        func disconnect() async {}
    }

    @MainActor @Test func quotaLoginAndManualRescanRespectChatOptIn() async throws {
        let suite = "local.tokenlens.privacy." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        let reader = Reader()
        let account = ClaudeAccount(reader: reader, defaults: prefs, recordUsage: { _, _ in })

        #expect(!settings.chatEnabled && !settings.loadConfig.chatEnabled)
        await account.refresh(manual: true, signingIn: true)
        await account.syncChats(manual: true)
        #expect(account.isConnected && account.usage?.sevenDay?.percent == 20)
        #expect(reader.fetches.isEmpty && account.chatSync == .idle)

        settings.chatEnabled = true
        #expect(AppSettings(defaults: prefs).chatEnabled)
        await account.refresh(manual: true)
        #expect(reader.fetches.count == 1)
        #expect(reader.fetches.first?.hasSuffix("/chat_conversations?limit=1000") == true)

        // A user switching off while the list is in flight must stop all detail requests.
        reader.onFetch = { settings.chatEnabled = false }
        await account.syncChats(manual: true)
        #expect(reader.fetches.count == 2 && account.chatSync == .idle)
        #expect(!AppSettings(defaults: prefs).chatEnabled)
        await account.syncChats(manual: true)
        #expect(reader.fetches.count == 2)
        prefs.set("true", forKey: "chatEnabled")
        #expect(!ChatLedger.isEnabled(in: prefs))
    }

    @Test func balanceRequestUsesOnlyAnIsolatedOfficialSession() async throws {
        let key = "sk-" + "example"
        let request = try DeepSeekBalanceClient.request(key: key)
        let endpoint = try #require(request.url)
        #expect(endpoint.absoluteString == "https://api.deepseek.com/user/balance")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
        #expect(request.httpBody == nil && !request.httpShouldHandleCookies)
        #expect(request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        #expect(throws: DeepSeekBalance.BalanceError.self) {
            try DeepSeekBalanceClient.request(key: key + "\r\nextra")
        }

        let session = DeepSeekBalanceClient.makeSession()
        defer { session.invalidateAndCancel() }
        let config = session.configuration
        #expect(config.urlCredentialStorage == nil && config.urlCache == nil)
        #expect(config.httpCookieStorage == nil && !config.httpShouldSetCookies)
        #expect(config.requestCachePolicy == .reloadIgnoringLocalCacheData)
        let delegate = try #require(session.delegate as? DeepSeekBalanceClient.RejectRedirects)
        let task = session.dataTask(with: request) // Intentionally never resumed.
        let redirect = try #require(HTTPURLResponse(url: endpoint, statusCode: 307, httpVersion: nil, headerFields: nil))
        for destination in ["https://example.invalid/", "https://api.deepseek.com/other", "http://api.deepseek.com/user/balance"] {
            let url = try #require(URL(string: destination))
            let next: URLRequest? = await withCheckedContinuation { completion in
                delegate.urlSession(session, task: task, willPerformHTTPRedirection: redirect,
                                    newRequest: URLRequest(url: url)) { completion.resume(returning: $0) }
            }
            #expect(next == nil)
            let wrongHost = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            #expect(throws: DeepSeekBalance.BalanceError.self) {
                try DeepSeekBalanceClient.parse(Data(#"{"is_available":true,"balance_infos":[]}"#.utf8), response: wrongHost)
            }
        }
    }

    @Test func balanceErrorsNeverEchoResponseContent() throws {
        let endpoint = try #require(URL(string: "https://api.deepseek.com/user/balance"))
        let privateBody = "fixture text that must stay private"
        for status in [200, 302, 401, 403, 429, 500] {
            let response = try #require(HTTPURLResponse(url: endpoint, statusCode: status, httpVersion: nil, headerFields: nil))
            let failure = #expect(throws: DeepSeekBalance.BalanceError.self) {
                try DeepSeekBalanceClient.parse(Data(privateBody.utf8), response: response)
            }
            #expect(failure?.message.contains(privateBody) == false)
        }
    }
}
