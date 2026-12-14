import Darwin
import Foundation

/// Persist only the documented cumulative counters and allowlisted cause codes. The
/// initial observation is a baseline, so opening an existing session cannot turn
/// its historical totals into a new spike.
struct ClaudeCacheSample: Codable, Equatable {
    let observed: Date
    let requests: Int
    let misses: Int
    let expected: Int
    let rewritten: Int
    let lastMiss: Date?
    let causes: [String]

    static let causeNames = [
        "tools_changed": tr("工具清单变化"), "system_prompt_changed": tr("系统提示变化"),
        "ttl_expired_5m": tr("5 分钟缓存过期"), "ttl_expired_1h": tr("1 小时缓存过期"),
        "likely_server_side": tr("可能与服务端有关"), "model_changed": tr("模型变化")
    ]

    static func parse(_ data: Data, at now: Date) -> (session: String, sample: Self)? {
        struct Input: Decodable {
            struct Cache: Decodable {
                struct Diagnosis: Decodable { let causes: [String]? }
                let requests, misses, expected_rebuilds, miss_recache_tokens: Int
                let last_miss_at: Double?
                let last_miss_cause: Diagnosis?
            }
            let session_id: String
            let prompt_cache: Cache?
        }
        guard let input = try? JSONDecoder().decode(Input.self, from: data),
              !input.session_id.isEmpty, input.session_id.utf8.count <= 256,
              let cache = input.prompt_cache, cache.requests >= 0,
              (0...cache.requests).contains(cache.misses),
              (0...cache.requests).contains(cache.expected_rebuilds), cache.miss_recache_tokens >= 0 else { return nil }
        let last = cache.last_miss_at.flatMap { seconds -> Date? in
            guard seconds.isFinite, seconds > 0, seconds <= now.timeIntervalSince1970 + 1 else { return nil }
            return Date(timeIntervalSince1970: seconds)
        }
        let causes = Set((cache.last_miss_cause?.causes ?? []).filter { causeNames[$0] != nil }).sorted()
        return (input.session_id, Self(observed: now, requests: cache.requests, misses: cache.misses,
            expected: cache.expected_rebuilds, rewritten: cache.miss_recache_tokens, lastMiss: last, causes: causes))
    }

    func countersFollow(_ last: Self) -> Bool {
        requests >= last.requests && misses >= last.misses && expected >= last.expected && rewritten >= last.rewritten
    }

    func follows(_ last: Self) -> Bool {
        guard observed >= last.observed else { return false }
        if countersFollow(last) {
            if let current = lastMiss, let prior = last.lastMiss, current < prior { return false }
            return misses > last.misses || expected > last.expected
        }
        // Resuming a CLI may reset counters under the same session ID. Accept a new
        // baseline only with a provider-dated miss newer than our last observation.
        // A delayed older callback cannot then manufacture a second rebuild.
        return lastMiss.map { $0 > last.observed } ?? false
    }

    func marks(after previous: Self?) -> [ClaudeCacheMark] {
        guard let previous, countersFollow(previous) else { return [] }
        var marks: [ClaudeCacheMark] = []
        let delta = misses - previous.misses
        if delta > 0 {
            let date = lastMiss ?? observed
            marks.append(.init(date: date, serial: misses, kind: .miss, count: delta, tokens: rewritten - previous.rewritten,
                               causes: causes, approximateTime: lastMiss == nil))
        }
        if expected > previous.expected {
            // The callback dates observed changes; Claude only timestamps unexpected misses.
            marks.append(.init(date: observed, serial: expected, kind: .expected, count: expected - previous.expected,
                               tokens: nil, causes: [], approximateTime: true))
        }
        return marks
    }
}

struct ClaudeCacheMark: Identifiable, Equatable {
    enum Kind: String { case miss, expected }
    let date: Date
    let serial: Int
    let kind: Kind
    let count: Int
    let tokens: Int?
    let causes: [String]
    let approximateTime: Bool
    var id: String { "\(kind.rawValue)|\(serial)|\(date.timeIntervalSinceReferenceDate)" }
    var title: String { kind == .miss ? tr("缓存未命中") : tr("预期重建") }
    var detail: String {
        if kind == .expected { return tr("观测到 \(count) 次重建 · 压缩或清理工具结果后") }
        var parts = [tr("\(count) 次未命中"), tr("重写 \(Fmt.exact(tokens ?? 0)) tok")]
        let why = causes.compactMap { ClaudeCacheSample.causeNames[$0] }
        if !why.isEmpty { parts.append(tr("最近一次可能原因：") + why.joined(separator: "、")) }
        return parts.joined(separator: " · ")
    }
}

enum ClaudeCacheReplay {
    static let changed = Notification.Name("local.tokenlens.claude-cache-replay.changed")
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "TokenLens/ClaudeCacheReplay")

    static func demoMarks(from start: Date, to end: Date) -> [ClaudeCacheMark] {
        let span = max(0, end.timeIntervalSince(start))
        return [.init(date: start.addingTimeInterval(span * 0.32), serial: 1, kind: .expected,
                      count: 1, tokens: nil, causes: [], approximateTime: true),
                .init(date: start.addingTimeInterval(span * 0.75), serial: 1, kind: .miss,
                      count: 1, tokens: 82_000, causes: ["tools_changed"], approximateTime: false)]
    }

    private static func file(_ session: String, in directory: URL) -> URL {
        directory.appending(path: LedgerIndex.key(session) + ".jsonl")
    }

    /// The file itself is locked while comparing and appending. Reading its bounded
    /// tail keeps callback cost independent of the length of the session.
    @discardableResult
    static func record(_ data: Data, at now: Date, directory: URL = directory) throws -> String? {
        guard let (session, sample) = ClaudeCacheSample.parse(data, at: now) else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(file(session, in: directory).path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        let end = try handle.seekToEnd()
        let start = end - min(end, 4096)
        try handle.seek(toOffset: start)
        let tail = try handle.readToEnd() ?? Data()
        let complete: Data.SubSequence
        if let newline = tail.lastIndex(of: 10) {
            complete = tail[...newline]
        } else {
            complete = tail.prefix(0)
        }
        // Drop an incomplete final write before appending a complete observation.
        if complete.count != tail.count { try handle.truncate(atOffset: start + UInt64(complete.count)) }
        if let line = complete.split(separator: 10).last {
            let last = try JSONDecoder().decode(ClaudeCacheSample.self, from: line)
            guard sample.follows(last) else { return nil }
        }
        var line = try JSONEncoder().encode(sample)
        line.append(10)
        try handle.write(contentsOf: line)
        return session
    }

    static func marks(for session: String, in directory: URL = directory, interval: DateInterval? = nil) -> [ClaudeCacheMark] {
        guard let data = try? Data(contentsOf: file(session, in: directory), options: .mappedIfSafe) else { return [] }
        var previous: ClaudeCacheSample?
        var result: [ClaudeCacheMark] = []
        for line in data.split(separator: 10) {
            guard let sample = try? JSONDecoder().decode(ClaudeCacheSample.self, from: line) else { continue }
            result += sample.marks(after: previous)
            previous = sample
        }
        return result.filter { mark in interval.map { $0.start <= mark.date && mark.date < $0.end } ?? true }
            .sorted { $0.date < $1.date }
    }

    static func capture(passthrough: Bool) {
        var sample = Data()
        var oversized = false
        while let chunk = try? FileHandle.standardInput.read(upToCount: 64 * 1024), !chunk.isEmpty {
            if passthrough { try? FileHandle.standardOutput.write(contentsOf: chunk) }
            if !oversized && sample.count + chunk.count <= 1024 * 1024 { sample.append(chunk) }
            else { oversized = true }
        }
        let sourceEnabled = UserDefaults.standard.object(forKey: "claudeEnabled") as? Bool ?? true
        guard !oversized, sourceEnabled else { return }
        let now = Date.now
        let profile = ClaudeCodeQuota.profile
        if let quota = ClaudeCodeQuota.parse(sample, at: now, account: ClaudeCodeQuota.accountKey(for: profile)),
           (try? quota.save(to: ClaudeCodeQuota.file(for: profile))) == true {
            DistributedNotificationCenter.default().postNotificationName(ClaudeCodeQuota.changed, object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
        }
        if let session = try? record(sample, at: now) {
            DistributedNotificationCenter.default().postNotificationName(changed, object: LedgerIndex.key(session),
                                                                         userInfo: nil, deliverImmediately: true)
        }
    }
}
