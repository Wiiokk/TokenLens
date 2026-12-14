import Foundation
import Testing
@testable import TokenLens

/// Exercise the transport without a network, CLI login, or executable fixture.
private final class UpdateFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.scheme == "https",
              request.value(forHTTPHeaderField: "Authorization") == nil,
              request.value(forHTTPHeaderField: "Cookie") == nil else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }
        if url.lastPathComponent == "timeout" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let status = url.lastPathComponent == "throttled" ? 429 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("ab".utf8))
        guard url.lastPathComponent != "paused" else { return }
        client?.urlProtocol(self, didLoad: Data("cd".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct UpdateClientTests {
    private var configuration: URLSessionConfiguration {
        let config = UpdateClient.configuration(archive: true)
        config.protocolClasses = [UpdateFixture.self]
        return config
    }

    private var download: URL { UpdateRelease.releasesURL.appendingPathComponent("download") }

    @Test func publicRequestHasNoStoredCredentialsOrCookies() async throws {
        let config = configuration
        #expect(config.httpCookieStorage == nil)
        #expect(!config.httpShouldSetCookies)
        #expect(config.urlCredentialStorage == nil)
        #expect(config.urlCache == nil)
        #expect(config.timeoutIntervalForResource == 600)
        let data = try await UpdateClient.fetch(UpdateRelease.latestURL, configuration: config)
        #expect(data == Data("abcd".utf8))
    }

    @Test func onlyAcceptsGitHubAssetHostsOverHTTPS() {
        #expect(UpdateClient.allowsAssetRedirect(URL(string: "https://release-assets.githubusercontent.com/path?x=1")!))
        for url in ["http://release-assets.githubusercontent.com", "https://objects.githubusercontent.com.example.org",
                    "https://example.org@objects.githubusercontent.com", "https://objects.githubusercontent.com:1234",
                    "https://github.com/owner/other-repo"] {
            #expect(!UpdateClient.allowsAssetRedirect(URL(string: url)!))
        }
    }

    @MainActor @Test func samplesBytesOfTheArchiveOnly() async throws {
        var values: [UpdateProgress] = []
        let data = try await UpdateClient.fetch(download.appendingPathComponent("sample.zip"), expected: 4,
                                                configuration: configuration) { event in
            if case let .downloading(sample) = event { values.append(sample) }
        }
        #expect(data == Data("abcd".utf8))
        #expect(values.last?.received == 4)
        #expect(values.allSatisfy { $0.received <= 4 && $0.total == 4 })
    }

    @Test func rejectsFailedOrIncorrectlySizedResponses() async throws {
        for size: Int64 in [3, 5] {
            await #expect(throws: UpdateIssue.verification) {
                _ = try await UpdateClient.fetch(download.appendingPathComponent("sample.zip"), expected: size,
                                                  configuration: configuration)
            }
        }
        await #expect(throws: UpdateIssue.fetch) {
            _ = try await UpdateClient.fetch(download.appendingPathComponent("throttled"), expected: 4,
                                              configuration: configuration)
        }
        await #expect(throws: UpdateIssue.timeout) {
            _ = try await UpdateClient.fetch(download.appendingPathComponent("timeout"), expected: 4,
                                              configuration: configuration)
        }
    }

    @Test func cancellationInterruptsAStalledTransfer() async throws {
        let task = Task {
            try await UpdateClient.fetch(download.appendingPathComponent("paused"), expected: 4, configuration: configuration)
        }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
