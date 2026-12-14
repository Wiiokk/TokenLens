import Foundation

/// The origin remains explicit even if the log does not identify the signed-in account.
struct QuotaReading: Hashable, Sendable, Codable {
    let source: String
    let account: String?
    let window: String
    let minutes: Int?
    let date: Date
    let used: Double
    let reset: Date?
    var poolID: String? = nil
    var poolName: String? = nil
    var direct: Bool? = nil
    struct Identity: Hashable {
        let scope, windowKey: String
        let date: Date
    }
    var identity: Identity { Identity(scope: scope, windowKey: windowKey, date: date) }

    static func points(_ quota: CodexQuota, root: String, pool: String, label: String? = nil, direct: Bool = false) -> [Self] {
        quota.windows.map {
            Self(source: root, account: quota.accountKey, window: $0.id, minutes: $0.minutes,
                 date: quota.observedAt, used: $0.usedPercent, reset: $0.resetsAt, poolID: pool, poolName: label, direct: direct)
        }
    }
    var scope: String { source + "|" + (account ?? "?") }
    var windowKey: String { (poolID.map { $0 + "|" } ?? "") + "\(minutes ?? 0)|\(window)" }
    var label: String {
        if window == "seven_day_opus" { return "Opus 每周额度" }
        if window == "seven_day_sonnet" { return "Sonnet 每周额度" }
        let label = CodexQuota.Window(id: window, usedPercent: used, minutes: minutes, resetsAt: reset).label
        return (poolID.map { (poolName ?? CodexAccountLimits.displayName($0)) + " · " } ?? "") + label
    }

    static func claude(_ samples: [PlanSample]) -> [Self] {
        samples.flatMap { sample in
            [(300, sample.fiveHour), (10080, sample.sevenDay)].compactMap { minutes, percent in
                guard let percent, percent.isFinite, (0...100).contains(percent) else { return nil }
                return Self(source: "Claude 桌面", account: sample.accountKey, window: String(minutes), minutes: minutes,
                            date: sample.date, used: percent, reset: nil)
            }
        }
    }

    static func example(now: Date) -> [Self] {
        (0..<32).flatMap { i in
            let t = now.addingTimeInterval(Double(i - 31) * 7200)
            return [Self(source: "Codex 演示", account: "demo", window: "primary", minutes: 300,
                         date: t, used: Double(10 + (i % 3) * 29), reset: t.addingTimeInterval(Double(3 - i % 3) * 7200)),
                    Self(source: "Codex 演示", account: "demo", window: "secondary", minutes: 10080,
                         date: t, used: Double(10 + i * 2), reset: now.addingTimeInterval(86400))]
        }
    }
}

struct QuotaActivity: Identifiable, Sendable {
    var id: Date { date }
    let date: Date
    var projects: [String: Int] = [:]
    var requests: Int { projects.values.reduce(0, +) }
}

struct QuotaHistoryData: Sendable {
    var readings: [QuotaReading] = []
    var activity: [QuotaActivity] = []
    var series: [String: [String: QuotaSeries]] = [:]
    var latestSource: String?

    static func build(readings: [QuotaReading], events: [UsageEvent], interval: DateInterval, vendor: Vendor) -> Self {
        let observations = readings.filter { $0.date >= interval.start && $0.date < interval.end }
        var days: [Date: QuotaActivity] = [:]
        for event in events where event.vendor == vendor && event.kind == .request && ((vendor == .anthropic && event.client == .claudeCode) || (vendor == .openai && event.client == .codex)) &&
            event.date >= interval.start && event.date < interval.end {
            let day = Calendar.current.startOfDay(for: event.date)
            days[day, default: QuotaActivity(date: day)].projects[event.project, default: 0] += 1
        }
        let series = Dictionary(grouping: observations, by: \.scope).mapValues { source in
            Dictionary(grouping: source, by: \.windowKey).mapValues { QuotaSeries($0, interval: interval) }
        }
        return Self(readings: observations, activity: days.values.sorted { $0.date < $1.date }, series: series,
                    latestSource: observations.max { $0.date < $1.date }?.scope)
    }
}

/// Prepared off the main thread so scrubbing never sorts or downsamples the ledger.
struct QuotaSeries: Sendable {
    let points: [QuotaReading]
    let plot: [QuotaReading]
    let resets: [Date]

    init(_ readings: [QuotaReading], interval: DateInterval) {
        points = readings.sorted { $0.date < $1.date }
        resets = Set(points.compactMap(\.reset).filter { $0 >= interval.start && $0 <= interval.end }).sorted()
        if points.count <= 1600 { plot = points; return }
        let bins = Dictionary(grouping: points) { Int($0.date.timeIntervalSince(interval.start) / max(interval.duration, 1) * 400) }
        plot = bins.keys.sorted().flatMap { key -> [QuotaReading] in
            let p = bins[key]!
            return Array(Set([p.first!, p.last!, p.min { $0.used < $1.used }!, p.max { $0.used < $1.used }!]))
                .sorted { $0.date < $1.date }
        }
    }

    func nearest(to date: Date?) -> QuotaReading? {
        guard let date else { return points.last }
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if points[mid].date < date { lo = mid + 1 } else { hi = mid }
        }
        if lo == 0 { return points.first }
        if lo == points.count { return points.last }
        return date.timeIntervalSince(points[lo-1].date) <= points[lo].date.timeIntervalSince(date) ? points[lo-1] : points[lo]
    }
}

/// Published percentages from the existing signed-in Claude connection. Keep revisions in monthly local files.
enum WebQuotaHistory {
    private static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "TokenLens/QuotaObservations")
    private static let lock = NSLock()

    static func append(_ usage: OfficialUsage, organization: String) {
        let windows = [("five_hour", 300, usage.fiveHour), ("seven_day", 10080, usage.sevenDay),
                       ("seven_day_opus", 10080, usage.sevenDayOpus), ("seven_day_sonnet", 10080, usage.sevenDaySonnet)]
        let account = LedgerIndex.key(organization)
        let new = windows.compactMap { name, minutes, w -> QuotaReading? in
            guard let w, w.percent.isFinite, (0...100).contains(w.percent) else { return nil }
            return QuotaReading(source: "claude.ai", account: account, window: name, minutes: minutes, date: usage.fetchedAt,
                                used: w.percent, reset: w.resetsAt)
        }
        guard !new.isEmpty else { return }
        let key = monthKey(usage.fetchedAt)
        lock.lock(); defer { lock.unlock() }
        let url = directory.appending(path: key + ".json")
        var rows = read(url)
        rows.append(contentsOf: new.filter { !rows.suffix(8).contains($0) })
        guard let bytes = try? JSONEncoder().encode(rows) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? bytes.write(to: url, options: .atomic)
    }

    static func observations(in interval: DateInterval) -> [QuotaReading] {
        lock.lock(); defer { lock.unlock() }
        let start = monthKey(interval.start), end = monthKey(interval.end)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter {
            let month = $0.deletingPathExtension().lastPathComponent
            return $0.pathExtension == "json" && month >= start && month <= end
        }.flatMap(read).filter { $0.date >= interval.start && $0.date < interval.end }
    }

    private static func monthKey(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return String(format: "%04d-%02d", cal.component(.year, from: date), cal.component(.month, from: date))
    }

    private static func read(_ url: URL) -> [QuotaReading] {
        guard let bytes = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([QuotaReading].self, from: bytes)) ?? []
    }
}
