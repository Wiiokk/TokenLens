import Darwin
import Foundation

/// Only observations from the configured Codex directory enter this index.
struct CodexQuotaLog: Sendable {
    let root: String
    private var accounts: [String: [String: CodexQuota]] = [:]
    private var windows = Set<QuotaReading>()
    var work = CodexWorkLedger()
    private(set) var historyDigest = 0
    private let recentSince = Date.now.addingTimeInterval(-48 * 3600)
    private var recentWindows: [QuotaReading] = []
    var latestSamples: [CodexQuota] { accounts.values.flatMap { $0.values } }
    private(set) var lastUsage: [String: Date] = [:]

    private(set) var recentFiles: [(path: String, modified: Date)] = []

    mutating func observeFile(_ path: String, modified: Date) {
        guard path.hasSuffix(".jsonl"), modified > recentSince,
              recentFiles.count < 6 || modified > recentFiles.last!.modified else { return }
        recentFiles.append((path, modified))
        recentFiles.sort { $0.modified > $1.modified }
        if recentFiles.count > 6 { recentFiles.removeLast() }
    }

    mutating func recordUsage(account: String?, at date: Date?) {
        guard let account, let date else { return }
        lastUsage[account] = max(lastUsage[account] ?? .distantPast, date)
    }

    init(root: String) { self.root = root }

    mutating func add(_ quota: CodexQuota, history: Bool = true) {
        let account = quota.accountKey ?? ""
        let pool = quota.poolID
        if accounts[account]?[pool].map({ Self.prefer(quota, over: $0) }) ?? true {
            accounts[account, default: [:]][pool] = quota
        }
        if history {
            for reading in QuotaReading.points(quota, root: root, pool: pool) where windows.insert(reading).inserted {
                historyDigest ^= reading.hashValue
                if reading.date >= recentSince { recentWindows.append(reading) }
            }
        }
    }

    /// Two writers may record different snapshots in the same millisecond. Use a stable
    /// whole snapshot for that tie so switching from the tail reader to the index cannot
    /// change the display. History still retains both, and a direct read at this time wins.
    private static func prefer(_ candidate: CodexQuota, over current: CodexQuota) -> Bool {
        if candidate.observedAt != current.observedAt {
            // Full scans visit files out of order. A later write from an older
            // week must lose to the new cycle in either insertion order.
            let newer = candidate.observedAt > current.observedAt
            let replay = newer ? candidate.isOlderWeek(than: current) : current.isOlderWeek(than: candidate)
            return replay ? !newer : newer
        }
        if candidate.windows.count != current.windows.count { return candidate.windows.count > current.windows.count }
        for (a, b) in zip(candidate.windows, current.windows) where a != b {
            // Windows arrive in primary, secondary order. When both describe the same
            // window, use the more conservative reported percentage in a log-only tie.
            return (a.id, a.minutes ?? 0, a.usedPercent, a.resetsAt ?? .distantPast)
                 > (b.id, b.minutes ?? 0, b.usedPercent, b.resetsAt ?? .distantPast)
        }
        let a = (candidate.planType ?? "", candidate.planType == nil ? 0 : 1, candidate.limitID ?? "")
        let b = (current.planType ?? "", current.planType == nil ? 0 : 1, current.limitID ?? "")
        if a != b { return a > b }
        if (candidate.credits?.balance != nil) != (current.credits?.balance != nil) { return candidate.credits?.balance != nil }
        if (candidate.credits != nil) != (current.credits != nil) { return candidate.credits != nil }
        return candidate.fingerprint > current.fingerprint
    }

    /// Without a direct identity, prefer the most recent general pool in this directory.
    private var logAnchor: CodexQuota? {
        let general = latestSamples.filter(\.supportsCodexWork)
        return CodexQuota.latest(general) ?? CodexQuota.latest(accounts.values.flatMap { $0.values })
    }

    func reports(direct: CodexAccountLimits?) -> [ReportedQuota] {
        if let direct {
            guard direct.root == root else { return [] }
            guard let account = direct.accountKey else { return direct.buckets }
            let logs = accounts[account] ?? [:]
            var reports = direct.buckets
            for (pool, snapshot) in logs.sorted(by: { $0.key < $1.key }) where snapshot.observedAt > direct.observedAt {
                // Do not manufacture a second meter from an old-format log once
                // an account read has explicitly identified the sole shared pool.
                if pool == "codex", reports.contains(where: { $0.id == "shared" }),
                   !direct.buckets.contains(where: { $0.id == "codex" }) { continue }
                if let index = reports.firstIndex(where: { $0.id == pool }) {
                    guard !snapshot.isOlderWeek(than: reports[index].snapshot) else { continue }
                    reports[index] = ReportedQuota(id: pool, label: reports[index].label, snapshot: snapshot)
                } else {
                    reports.append(Self.report(snapshot))
                }
            }
            return reports
        }
        guard let anchor = logAnchor else { return [] }
        guard let account = anchor.accountKey else { return [Self.report(anchor)] }
        return (accounts[account] ?? [:]).values.sorted {
            ($0.poolID == anchor.poolID ? 0 : 1, $0.poolID) < ($1.poolID == anchor.poolID ? 0 : 1, $1.poolID)
        }.map(Self.report)
    }

    private static func report(_ quota: CodexQuota) -> ReportedQuota {
        ReportedQuota(id: quota.poolID, label: CodexAccountLimits.displayName(quota.poolID), snapshot: quota)
    }

    private static func precedes(_ a: QuotaReading, _ b: QuotaReading) -> Bool {
        // The window key contains interpolated strings. Build it only on a tie.
        if a.date != b.date { return a.date < b.date }
        return (a.windowKey, a.used, a.reset ?? .distantPast) < (b.windowKey, b.used, b.reset ?? .distantPast)
    }

    func history(direct samples: [CodexAccountLimits], since: Date = .distantPast, extra: [CodexQuota] = []) -> [QuotaReading] {
        let direct = samples.last
        if let direct, direct.root != root { return [] }
        var merged = self
        for quota in extra { merged.add(quota, history: false) }
        let anchor = direct == nil ? merged.logAnchor : nil
        let account = direct == nil ? anchor?.accountKey : direct?.accountKey
        // With no account identity we cannot join independent local and RPC observations.
        func accepts(_ row: QuotaReading) -> Bool {
            row.date >= since && row.account == account && (account != nil || row.poolID == anchor?.poolID)
        }
        // Both indexes were already deduplicated at insertion. Hash only
        // the pending tail, which can overlap either index and itself.
        var rows = [QuotaReading]()
        if direct == nil || account != nil {
            rows = since >= recentSince ? recentWindows.filter(accepts) : Array(windows.filter(accepts))
            var tail = Set<QuotaReading>()
            for sample in extra where sample.observedAt >= since && sample.accountKey == account {
                for row in QuotaReading.points(sample, root: root, pool: sample.poolID)
                    where accepts(row) && !windows.contains(row) && tail.insert(row).inserted {
                    rows.append(row)
                }
            }
        }
        // Direct readings supersede logs at the same time. Keep disagreements
        // between direct readings so accounting can invalidate that boundary.
        let snapshots = account == nil ? Array(samples.suffix(1)) : samples
        var directKeys = Set<QuotaReading.Identity>()
        var directRows = Set<QuotaReading>()
        for sample in snapshots where sample.root == root && sample.accountKey == account && sample.observedAt >= since {
            for bucket in sample.buckets {
                for row in QuotaReading.points(bucket.snapshot, root: root, pool: bucket.id, label: bucket.label, direct: true) {
                    directKeys.insert(row.identity)
                    directRows.insert(row)
                }
            }
        }
        if !directRows.isEmpty {
            let times = Set(directRows.map(\.date))
            rows.removeAll { times.contains($0.date) && directKeys.contains($0.identity) }
            rows.append(contentsOf: directRows)
        }
        rows.sort(by: Self.precedes)
        return rows
    }
}

/// Explicit refreshes are infrequent. Keep one compact, atomic file per configured
/// directory. Its last response is also the account selected on the next launch.
struct CodexQuotaJournal {
    let directory: URL
    static let standard = Self(directory: URL.applicationSupportDirectory.appending(path: "TokenLens/CodexQuota"))

    private func file(_ root: String) -> URL { directory.appending(path: LedgerIndex.key(root) + ".json") }

    func read(_ root: String) throws -> [CodexAccountLimits] {
        do {
            return try JSONDecoder().decode([CodexAccountLimits].self, from: Data(contentsOf: file(root)))
                .filter { $0.root == root }.sorted { $0.observedAt < $1.observedAt }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func append(_ sample: CodexAccountLimits) throws -> [CodexAccountLimits] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(file(sample.root).path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { Darwin.close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(.EIO) }
        }
        var samples = try read(sample.root)
        // Replaying a response is idempotent. A conflicting response at the
        // same instant must survive a restart so neither value becomes a fact.
        if samples.contains(where: { $0.observedAt == sample.observedAt && $0 == sample }) { return samples }
        samples.append(sample)
        samples.sort { $0.observedAt < $1.observedAt }
        let cutoff = (samples.last?.observedAt ?? sample.observedAt).addingTimeInterval(-91 * 86_400)
        samples.removeAll { $0.observedAt < cutoff }
        try JSONEncoder().encode(samples).write(to: file(sample.root), options: .atomic)
        return samples
    }
}
