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
    var windowLabel: String? = nil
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
        if let windowLabel { return windowLabel }
        if window == "seven_day_opus" { return tr("Opus 每周额度") }
        if window == "seven_day_sonnet" { return tr("Sonnet 每周额度") }
        let label = CodexQuota.Window(id: window, usedPercent: used, minutes: minutes, resetsAt: reset).label
        return (poolID.map { (poolName ?? CodexAccountLimits.displayName($0)) + " · " } ?? "") + label
    }

    static func claude(_ samples: [PlanSample]) -> [Self] {
        samples.flatMap { sample in
            [(300, sample.fiveHour), (10080, sample.sevenDay)].compactMap { minutes, percent in
                guard let percent, percent.isFinite, (0...100).contains(percent) else { return nil }
                return Self(source: tr("Claude 桌面"), account: sample.accountKey, window: String(minutes), minutes: minutes,
                            date: sample.date, used: percent, reset: nil)
            }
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
    var counts: [QuotaCountReading] = []
    var activity: [QuotaActivity] = []
    var series: [String: [String: QuotaSeries]] = [:]
    var latestSource: String?
    var resetCards: (scope: String, history: CodexResetCardHistory)?

    static func build(readings: [QuotaReading], events: some Collection<UsageEvent>, interval: DateInterval,
                      vendor: Vendor, hourly: Bool = false, client selectedClient: Client? = nil) -> Self {
        let observations = readings.filter { $0.date >= interval.start && $0.date < interval.end }
        let client: Client = selectedClient ?? (vendor == .openai ? .codex : .claudeCode)
        let calendar = Calendar.current
        var buckets: [Date: QuotaActivity] = [:]
        for (index, event) in events.enumerated() {
            if index.isMultiple(of: 512) && Task.isCancelled { return Self() }
            guard event.client == client, client == .antigravity || event.vendor == vendor, event.kind == .request,
                  event.date >= interval.start && event.date < interval.end else { continue }
            let start = hourly ? calendar.dateInterval(of: .hour, for: event.date)?.start ?? event.date
                               : calendar.startOfDay(for: event.date)
            buckets[start, default: QuotaActivity(date: start)].projects[event.project, default: 0] += 1
        }
        if Task.isCancelled { return Self() }
        // A previous cycle can establish a reset just inside the chosen range. Its readings
        // are for accounting only; the graph and the observation count use the selected dates.
        let evidence = readings.filter { row in
            guard row.date < interval.end else { return false }
            if row.date >= interval.start { return true }
            guard vendor == .openai, row.poolID != nil, let minutes = row.minutes, minutes > 0 else { return false }
            return interval.start.timeIntervalSince(row.date) <= Double(minutes) * 60
        }
        let series = Dictionary(grouping: evidence, by: \.scope).compactMapValues { source in
            let windows = Dictionary(grouping: source, by: \.windowKey).compactMapValues { rows -> QuotaSeries? in
                guard rows.contains(where: { $0.date >= interval.start }) else { return nil }
                return QuotaSeries(rows, interval: interval)
            }
            return windows.isEmpty ? nil : windows
        }
        return Self(readings: observations, activity: buckets.values.sorted { $0.date < $1.date }, series: series,
                    latestSource: observations.max { $0.date < $1.date }?.scope)
    }
}

/// Prepared off the main thread so scrubbing never sorts or downsamples the ledger.
struct QuotaSeries: Sendable {
    let points: [QuotaReading]
    let resets: [Date]
    let trace: [TraceSample]
    let label: String?
    let replenishment: QuotaReplenishment?
    let replenishmentObservations: Set<Date>

    struct TraceSample: Identifiable, Sendable {
        let id: Int
        let run: Int
        let reading: QuotaReading
    }

    init(_ readings: [QuotaReading], interval: DateInterval) {
        let inRange = readings.filter { $0.date >= interval.start && $0.date < interval.end }.sorted { $0.date < $1.date }
        let codex = inRange.first?.poolID != nil
        let changes = codex && inRange.first?.account != nil ? QuotaReplenishment(history: readings, interval: interval) : nil
        // Retain the raw evidence in the journal. Drawing it as another
        // withdrawal after an already confirmed reset would be misleading.
        let echoes = changes?.retiredEchoes ?? []
        let sorted = echoes.isEmpty ? inRange : inRange.filter { !echoes.contains($0.date) }
        points = sorted
        label = (sorted.last(where: { $0.poolName != nil }) ?? sorted.last)?.label
        replenishment = changes
        replenishmentObservations = Set(changes?.events.map(\.observedAt) ?? [])
        func sameReset(_ date: Date?, _ anchor: Date?) -> Bool {
            date == anchor || (codex && CodexQuota.Window.sameReset(date, anchor))
        }
        let reportedResets = Set(sorted.compactMap(\.reset).filter { $0 >= interval.start && $0 < interval.end })
        resets = reportedResets.sorted().reduce(into: []) { dates, next in
            if !sameReset(next, dates.last) { dates.append(next) }
        }

        // Preserve discontinuities even if their neighboring samples are later omitted from the drawing.
        var conflictingDates = Set<Date>()
        if codex, var first = sorted.first {
            for row in sorted.dropFirst() {
                if row.date != first.date { first = row }
                else if row.used != first.used || !sameReset(row.reset, first.reset) { conflictingDates.insert(row.date) }
            }
        }
        var run = 0
        var resetAnchor = sorted.first?.reset
        let samples = sorted.indices.map { i in
            if i > 0 {
                let previous = sorted[i - 1], next = sorted[i]
                let gapLimit = min(3600, Double(next.minutes ?? 240) * 15)
                let newCycle = !sameReset(next.reset, resetAnchor)
                if newCycle { resetAnchor = next.reset }
                if next.source == "Antigravity CLI" && next.account == nil || newCycle || next.used < previous.used || changes?.breaks.contains(next.date) == true
                    || conflictingDates.contains(previous.date) || conflictingDates.contains(next.date)
                    || next.date.timeIntervalSince(previous.date) > gapLimit { run += 1 }
            }
            return TraceSample(id: i, run: run, reading: sorted[i])
        }
        if sorted.count <= 1600 {
            trace = samples
        } else {
            let bins = Dictionary(grouping: samples) {
                Int($0.reading.date.timeIntervalSince(interval.start) / max(interval.duration, 1) * 400)
            }
            trace = bins.keys.sorted().flatMap { key -> [TraceSample] in
                guard let group = bins[key], let first = group.first, let last = group.last,
                      let low = group.min(by: { $0.reading.used < $1.reading.used }),
                      let high = group.max(by: { $0.reading.used < $1.reading.used }) else { return [] }
                return Set([first.id, last.id, low.id, high.id]).sorted().map { samples[$0] }
            }
        }
    }

    func nearest(to date: Date?) -> QuotaReading? {
        guard let date else { return points.last }
        let index = points.partitioningIndex { $0.date >= date }
        if index == 0 { return points.first }
        if index == points.count { return points.last }
        return date.timeIntervalSince(points[index - 1].date) <= points[index].date.timeIntervalSince(date)
            ? points[index - 1] : points[index]
    }

    func adjacent(to date: Date?, forward: Bool) -> QuotaReading? {
        guard !points.isEmpty, let date = date ?? points.last?.date else { return nil }
        let index = forward ? points.partitioningIndex { $0.date > date } : points.partitioningIndex { $0.date >= date } - 1
        return points[min(max(0, index), points.count - 1)]
    }
}

/// Published percentages from the existing signed-in Claude connection. Keep revisions in monthly local files.
enum WebQuotaHistory {
    private static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "TokenLens/QuotaObservations")
    private static let lock = NSLock()

    // The meter and its historical evidence must use the same window identifiers.
    static func readings(_ usage: OfficialUsage, account: String) -> [QuotaReading] {
        let windows = [("five_hour", 300, usage.fiveHour), ("seven_day", 10080, usage.sevenDay),
                       ("seven_day_opus", 10080, usage.sevenDayOpus), ("seven_day_sonnet", 10080, usage.sevenDaySonnet)]
        return windows.compactMap { name, minutes, w -> QuotaReading? in
            guard let w, w.percent.isFinite, (0...100).contains(w.percent) else { return nil }
            return QuotaReading(source: "claude.ai", account: account, window: name, minutes: minutes, date: usage.fetchedAt,
                                used: w.percent, reset: w.resetsAt)
        }
    }

    // The old organization-only hashes are left on disk. A member-specific scope
    // cannot safely claim those readings, even in a currently single-user team.
    static func append(_ usage: OfficialUsage, account: String, directory: URL = Self.directory) {
        let new = readings(usage, account: account)
        guard !new.isEmpty else { return }
        let key = monthKey(usage.fetchedAt)
        lock.lock(); defer { lock.unlock() }
        let url = directory.appending(path: key + ".json")
        // Preserve a journal we cannot decode. It may belong to an earlier build.
        guard var rows = read(url) else { return }
        rows.append(contentsOf: new.filter { !rows.suffix(8).contains($0) })
        guard let bytes = try? JSONEncoder().encode(rows) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? bytes.write(to: url, options: .atomic)
    }

    static func observations(in interval: DateInterval, account: String, directory: URL = Self.directory) -> [QuotaReading] {
        lock.lock(); defer { lock.unlock() }
        let start = monthKey(interval.start), end = monthKey(interval.end)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter {
            let month = $0.deletingPathExtension().lastPathComponent
            return $0.pathExtension == "json" && month >= start && month <= end
        }.flatMap { read($0) ?? [] }.filter { $0.account == account && $0.date >= interval.start && $0.date < interval.end }
    }

    private static func monthKey(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return String(format: "%04d-%02d", cal.component(.year, from: date), cal.component(.month, from: date))
    }

    private static func read(_ url: URL) -> [QuotaReading]? {
        do {
            return try JSONDecoder().decode([QuotaReading].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return nil
        }
    }
}
