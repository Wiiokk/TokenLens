import Foundation

/// Public releases require no local accounts, app credentials or shell tools.
enum UpdateClient {
    static func check(currentVersion: String) async throws -> UpdateRelease? {
        let data = try await fetch(UpdateRelease.latestURL)
        return try UpdateRelease.latest(from: data, currentVersion: currentVersion)
    }

    enum Transfer: Equatable, Sendable {
        case downloading(UpdateProgress)
        case verifying
    }

    static func prepare(_ release: UpdateRelease, installed: URL, version: String, build: String,
                        report: @escaping @MainActor @Sendable (Transfer) -> Void) async throws -> StagedUpdate {
        let stage = try StagedUpdate(installed: installed, version: version, build: build)
        do {
            let zip = stage.folder.appendingPathComponent(release.archive)
            let signature = try await fetch(release.downloadURL.appendingPathExtension("sig"), expected: 64)
            let archive = try await fetch(release.downloadURL, expected: release.size, report: report)
            try Task.checkCancellation()
            await report(.verifying)
            try release.verify(archive, signature: signature)
            try Task.checkCancellation()
            try archive.write(to: zip, options: .withoutOverwriting)
            try await run("/usr/bin/ditto", ["-x", "-k", zip.path, stage.folder.path],
                          in: stage.folder, failure: .invalidApp)
            try stage.validate(release)
            try await run("/usr/bin/codesign", ["--verify", "--strict", "--deep", stage.candidate.path],
                          in: stage.folder, failure: .invalidApp)
            return stage
        } catch {
            stage.discard()
            throw error
        }
    }

    static func configuration(archive: Bool) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = archive ? 90 : 30
        config.timeoutIntervalForResource = archive ? 600 : 30
        return config
    }

    // Metadata is bounded even for a chunked response. For binary assets, also
    // require the exact size stated by the release before checking the signature.
    static func fetch(_ url: URL, expected: Int64? = nil, configuration override: URLSessionConfiguration? = nil,
                      report: (@MainActor @Sendable (Transfer) -> Void)? = nil) async throws -> Data {
        try Task.checkCancellation()
        let api = url == UpdateRelease.latestURL
        let limit = expected ?? 1_048_576
        guard (1...134_217_728).contains(limit), api == (expected == nil),
              api || url.absoluteString.hasPrefix(UpdateRelease.releasesURL.absoluteString + "/download/")
        else { throw UpdateIssue.metadata }
        var request = URLRequest(url: url)
        request.setValue("Token-Lens", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue(api ? "application/vnd.github+json" : "application/octet-stream", forHTTPHeaderField: "Accept")
        let (chunks, sink) = AsyncThrowingStream<Data, Error>.makeStream()
        let delegate = ResponseStream(sink: sink, limit: limit, asset: !api)
        let session = URLSession(configuration: override ?? configuration(archive: report != nil),
                                 delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        // Send empty ticks only while downloading the ZIP, so a stalled connection
        // still updates the moving average. All UI changes run in the caller's task.
        let timer = report.map { _ in
            Task {
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(500))
                    sink.yield(Data())
                }
            }
        }
        defer { timer?.cancel() }
        var meter = UpdateProgress.Meter(total: limit, at: .now)
        var previous: UpdateProgress?
        var data = Data()
        session.dataTask(with: request).resume()
        for try await chunk in chunks {
            try Task.checkCancellation()
            data.append(chunk)
            guard let report, !data.isEmpty, previous == nil || chunk.isEmpty || data.count == limit else { continue }
            let next = meter.sample(bytes: Int64(data.count), at: .now)
            if previous != next {
                previous = next
                await report(.downloading(next))
            }
        }
        try Task.checkCancellation()
        if let expected, data.count != expected { throw UpdateIssue.verification }
        return data
    }

    static func allowsAssetRedirect(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return ["release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com"].contains(host)
    }

    /// A single data task owns this delegate. Its byte count is confined to
    /// URLSession's serial delegate queue. Reject excess bytes before enqueuing.
    private final class ResponseStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let sink: AsyncThrowingStream<Data, Error>.Continuation
        let limit: Int64
        let asset: Bool
        private var received: Int64 = 0

        init(sink: AsyncThrowingStream<Data, Error>.Continuation, limit: Int64, asset: Bool) {
            self.sink = sink
            self.limit = limit
            self.asset = asset
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard asset, let url = request.url, UpdateClient.allowsAssetRedirect(url) else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                sink.finish(throwing: UpdateIssue.fetch)
                completionHandler(.cancel)
                return
            }
            let length = response.expectedContentLength
            guard length <= limit, !asset || length < 0 || length == limit else {
                sink.finish(throwing: asset ? UpdateIssue.verification : UpdateIssue.metadata)
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            received += Int64(data.count)
            guard received <= limit else {
                sink.finish(throwing: asset ? UpdateIssue.verification : UpdateIssue.metadata)
                dataTask.cancel()
                return
            }
            sink.yield(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                sink.finish(throwing: (error as? URLError)?.code == .timedOut ? UpdateIssue.timeout : UpdateIssue.fetch)
            } else {
                sink.finish()
            }
        }
    }

    static func run(_ path: String, _ arguments: [String], in folder: URL,
                    timeout: Int = 30, failure: UpdateIssue = .fetch) async throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { throw failure }
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        do {
            while process.isRunning {
                guard ContinuousClock.now < deadline else { throw UpdateIssue.timeout }
                try await Task.sleep(for: .milliseconds(150))
            }
            try Task.checkCancellation()
        } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
        guard process.terminationStatus == 0 else { throw failure }
    }
}
