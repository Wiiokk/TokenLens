import SwiftUI

struct Bucket: Identifiable {
    let date: Date
    var totals = Totals()
    var costByModel: [String: Double] = [:]
    var id: Date { date }
}

struct HeatCell: Identifiable {
    let weekday: Int // 0 = Monday
    let hour: Int
    var tokens = 0
    var requests = 0
    var id: Int { weekday * 24 + hour }
}

struct ModelRow: Identifiable {
    let model: String
    let name: String
    let colorIndex: Int
    let totals: Totals
    var id: String { model }
    var color: Color { Palette.series(colorIndex) }
}

struct ProjectRow: Identifiable {
    let name: String
    let totals: Totals
    let sessions: Int
    let lastActive: Date
    var id: String { name }
}

struct SessionRow: Identifiable {
    let id: String
    let title: String
    let project: String
    let start: Date
    let end: Date
    let totals: Totals
    let models: [String]
}

struct Snapshot {
    var range: TimeRange = .month
    var interval = DateInterval()
    var unit: Calendar.Component = .day
    var totals = Totals()
    var previous: Totals?
    var buckets: [Bucket] = []
    var heat: [HeatCell] = []
    var models: [ModelRow] = []
    var projects: [ProjectRow] = []
    var sessions: [SessionRow] = []
    var activeDays = 0

    var sessionCount: Int { sessions.count }
}

@MainActor
@Observable
final class UsageStore {
    private(set) var range: TimeRange = .month
    private(set) var snapshot = Snapshot()
    private(set) var today = Totals()
    private(set) var lastWeek: [Bucket] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var lastUpdated: Date?
    private(set) var fileCount = 0
    private(set) var eventCount = 0
    /// Bumps when the visible data set changes shape (range switch, first load) to replay chart growth.
    private(set) var revision = 0

    @ObservationIgnored private var events: [UsageEvent] = []
    @ObservationIgnored private var metas: [String: SessionMeta] = [:]
    @ObservationIgnored private var cache: [String: FileParse] = [:]
    @ObservationIgnored private var modelOrder: [String: Int] = [:]
    @ObservationIgnored private var timer: Timer?

    init() {
        Task { await reload() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
    }

    var menuBarTitle: String { hasLoaded ? Fmt.tokens(today.total) : "—" }

    func select(_ range: TimeRange) {
        guard range != self.range else { return }
        self.range = range
        revision += 1
        rebuild()
    }

    func reload() async {
        guard !isLoading else { return }
        isLoading = true
        let previousCache = cache
        let result = await Task.detached(priority: .userInitiated) {
            UsageLoader.load(cache: previousCache)
        }.value

        events = result.events
        metas = result.metas
        cache = result.cache
        fileCount = result.fileCount
        eventCount = result.events.count

        // Colour follows the model, ranked once over all time, so filtering never repaints.
        var allTime: [String: Int] = [:]
        for e in events { allTime[e.model, default: 0] += e.total }
        let ranked = allTime.sorted { $0.value > $1.value }.map(\.key)
        modelOrder = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1, $0) })

        if !hasLoaded { revision += 1 }
        withAnimation(.smooth(duration: 0.6)) {
            rebuild()
            hasLoaded = true
            lastUpdated = .now
        }
        isLoading = false
    }

    private func rebuild() {
        let now = Date()
        snapshot = Self.build(events: events, metas: metas, range: range, now: now, modelOrder: modelOrder)
        let week = Self.build(events: events, metas: metas, range: .week, now: now, modelOrder: modelOrder)
        lastWeek = week.buckets
        today = week.buckets.last?.totals ?? Totals()
    }

    nonisolated static func build(events: [UsageEvent], metas: [String: SessionMeta], range: TimeRange,
                                  now: Date, modelOrder: [String: Int]) -> Snapshot {
        let cal = Calendar.current
        var s = Snapshot()
        s.range = range
        s.interval = range.interval(now: now, earliest: events.first?.date, calendar: cal)
        s.unit = range == .today ? .hour : .day

        // Previous period of equal length, for the delta chip.
        if range != .all {
            let prev = DateInterval(start: s.interval.start.addingTimeInterval(-s.interval.duration),
                                    end: s.interval.start)
            var p = Totals()
            for e in events where e.date >= prev.start && e.date < prev.end { p.add(e) }
            s.previous = p
        }

        // Empty buckets first so the axis is continuous.
        var bucketIndex: [Date: Int] = [:]
        var cursor = s.interval.start
        let lastBucket = range == .today ? now : s.interval.end
        while cursor < lastBucket {
            bucketIndex[cursor] = s.buckets.count
            s.buckets.append(Bucket(date: cursor))
            cursor = cal.date(byAdding: s.unit, value: 1, to: cursor)!
        }

        s.heat = (0..<7).flatMap { d in (0..<24).map { HeatCell(weekday: d, hour: $0) } }

        var byModel: [String: Totals] = [:]
        var byProject: [String: (Totals, Set<String>, Date)] = [:]
        var bySession: [String: (Totals, Date, Date, String, Set<String>)] = [:]

        for e in events where e.date >= s.interval.start && e.date < s.interval.end {
            s.totals.add(e)

            let key = cal.dateInterval(of: s.unit, for: e.date)!.start
            if let i = bucketIndex[key] {
                s.buckets[i].totals.add(e)
                s.buckets[i].costByModel[e.model, default: 0] += e.cost
            }

            let weekday = (cal.component(.weekday, from: e.date) + 5) % 7
            let hour = cal.component(.hour, from: e.date)
            s.heat[weekday * 24 + hour].tokens += e.total
            s.heat[weekday * 24 + hour].requests += 1

            byModel[e.model, default: Totals()].add(e)

            var p = byProject[e.project] ?? (Totals(), [], e.date)
            p.0.add(e); p.1.insert(e.sessionId); p.2 = max(p.2, e.date)
            byProject[e.project] = p

            var ss = bySession[e.sessionId] ?? (Totals(), e.date, e.date, e.project, [])
            ss.0.add(e); ss.1 = min(ss.1, e.date); ss.2 = max(ss.2, e.date); ss.4.insert(e.model)
            bySession[e.sessionId] = ss
        }

        s.activeDays = Set(events.lazy
            .filter { $0.date >= s.interval.start && $0.date < s.interval.end }
            .map { cal.startOfDay(for: $0.date) }).count

        s.models = byModel
            .map { ModelRow(model: $0.key, name: Pricing.displayName($0.key),
                            colorIndex: modelOrder[$0.key] ?? 99, totals: $0.value) }
            .sorted { $0.totals.total > $1.totals.total }

        s.projects = byProject
            .map { ProjectRow(name: $0.key, totals: $0.value.0, sessions: $0.value.1.count, lastActive: $0.value.2) }
            .sorted { $0.totals.total > $1.totals.total }

        s.sessions = bySession
            .map { sid, v in
                let meta = metas[sid]
                let title = meta?.title ?? meta?.firstPrompt ?? "未命名会话"
                let models = v.4.sorted { (modelOrder[$0] ?? 99) < (modelOrder[$1] ?? 99) }.map(Pricing.displayName)
                return SessionRow(id: sid, title: title, project: v.3, start: v.1, end: v.2, totals: v.0, models: models)
            }
            .sorted { $0.end > $1.end }

        return s
    }
}
