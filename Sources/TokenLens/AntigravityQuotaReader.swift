import Darwin
import Foundation

enum AntigravityQuotaError: String, Codable, LocalizedError, Equatable {
    case missing, outdated, customDirectory, authentication, apiKey, unavailable, invalid, timeout

    var requiresManualRetry: Bool {
        switch self {
        case .missing, .outdated, .customDirectory, .authentication, .apiKey, .invalid: true
        case .timeout, .unavailable: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .missing: tr("未找到 Antigravity CLI。可在 Antigravity 的设置 → Models 查看额度。")
        case .outdated: tr("查询额度需要 Antigravity CLI 1.5.22 或更新版本。")
        case .customDirectory: tr("当前选择的是其他记录目录。请切回本机默认目录以查询 CLI 登录账户。")
        case .authentication: tr("请先在 Antigravity CLI 中登录要查询的 Google 账户。")
        case .apiKey: tr("Gemini API Key 的用量可在 Google AI Studio 查看。")
        case .unavailable: tr("CLI 暂时无法取得账户额度，请检查网络或在 Antigravity 设置 → Models 查看。")
        case .invalid: tr("CLI 返回了无法识别的额度格式。")
        case .timeout: tr("查询 Antigravity 额度超时，请稍后重试。")
        }
    }

    /// Diagnostics can contain account identifiers or paths. Return a fixed message to the UI.
    static func classify(_ data: Data) -> Self {
        let text = String(decoding: data, as: UTF8.self).lowercased()
        if ["api key", "api-key", "api_key"].contains(where: text.contains) { return .apiKey }
        if ["not authenticated", "unauthenticated", "authentication required", "not logged in", "not signed in", "sign in", "sign-in", "log in", "login required", "no credential"].contains(where: text.contains) { return .authentication }
        return .unavailable
    }
}

extension AntigravityQuota {
    static func executable() -> URL? {
        let fm = FileManager.default
        let bins = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let directories = [fm.homeDirectoryForCurrentUser.appending(path: ".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"] + bins
        return directories.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).appending(path: "agy") }.first { url in
            fm.isExecutableFile(atPath: url.path)
                && (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    /// Run from a background task after an explicit refresh. agy reads its own signed-in profile.
    static func read(root: String) throws -> Self {
        let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gemini")
        let local = URL(fileURLWithPath: SourceLocator.resolved(root)).resolvingSymlinksInPath().standardizedFileURL.path
        let supported = ([base] + AntigravityFiles.names.map { base.appending(path: $0.1) }).map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        guard supported.contains(local) else { throw AntigravityQuotaError.customDirectory }
        guard let binary = executable() else { throw AntigravityQuotaError.missing }
        return try read(binary: binary)
    }

    static func read(binary: URL, timeout: TimeInterval = 15) throws -> Self {
        let version = try command(binary, ["--version"], timeout: min(4, timeout))
        guard supportsUsage(version) else { throw AntigravityQuotaError.outdated }
        // Old clients can interpret positional arguments as prompts. Never fall back to a prompt.
        let payload = try command(binary, ["usage", "--json"], timeout: timeout)
        return try parseUsage(payload, at: .now)
    }

    static func supportsUsage(_ data: Data) -> Bool {
        let output = String(decoding: data, as: UTF8.self)
        guard let match = output.range(of: #"(?<![0-9.])[0-9]+\.[0-9]+\.[0-9]+(?![0-9.])"#, options: .regularExpression) else { return false }
        let pieces = output[match].split(separator: ".").compactMap { Int($0) }
        return pieces.count == 3 && !pieces.lexicographicallyPrecedes([1, 5, 22])
    }

    /// Drain both streams so a noisy or incompatible CLI cannot block on its diagnostics pipe.
    private static func command(_ binary: URL, _ arguments: [String], timeout: TimeInterval) throws -> Data {
        try Task.checkCancellation()
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { throw AntigravityQuotaError.unavailable }
        defer {
            try? output.fileHandleForReading.close()
            try? errors.fileHandleForReading.close()
            if process.isRunning {
                process.terminate()
                if exited.wait(timeout: .now() + .milliseconds(200)) == .timedOut, process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            process.waitUntilExit()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var fds = [output.fileHandleForReading, errors.fileHandleForReading].map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        var buffers = [Data(), Data()], bytes = [UInt8](repeating: 0, count: 8192)
        while true {
            try Task.checkCancellation()
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw AntigravityQuotaError.timeout }
            let ready = poll(&fds, nfds_t(fds.count), Int32(min(100, ceil(remaining * 1000))))
            if ready < 0 && errno == EINTR { continue }
            guard ready >= 0 else { throw AntigravityQuotaError.unavailable }
            for index in fds.indices where fds[index].revents != 0 {
                let count = Darwin.read(fds[index].fd, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count >= 0, buffers[index].count + count <= 262_144 else { throw AntigravityQuotaError.invalid }
                if count == 0 { fds[index].fd = -1 }
                else { buffers[index].append(contentsOf: bytes.prefix(count)) }
            }
            if fds.allSatisfy({ $0.fd < 0 }), !process.isRunning { break }
        }
        guard process.terminationStatus == 0 else { throw AntigravityQuotaError.classify(buffers[0] + buffers[1]) }
        return buffers[0]
    }
}

/// A visible quota card schedules at most one wake for a real activity change or a reported reset.
/// The store shares this policy across the homepage, source inspector and menu.
struct AntigravityQuotaRefreshPolicy {
    var attemptedAt: Date?
    var manualRetryOnly = false

    func next(snapshot: AntigravityQuota?, activity: Date?, now: Date) -> Date? {
        guard !manualRetryOnly else { return nil }
        if attemptedAt == nil, snapshot?.isStale(at: now) ?? true { return now }
        let baseline = max(attemptedAt ?? .distantPast, snapshot?.observed ?? .distantPast)
        let cooldown = baseline.addingTimeInterval(300)
        let changed = activity.map { $0 > baseline && $0 <= now } == true ? cooldown : nil
        let reset = snapshot?.buckets.compactMap { bucket -> Date? in
            guard !bucket.disabled, let date = bucket.reset, date > baseline else { return nil }
            return max(cooldown, date)
        }.min()
        return [changed, reset].compactMap { $0 }.min()
    }
}
