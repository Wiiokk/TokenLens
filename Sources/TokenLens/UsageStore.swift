import SwiftUI

struct Bucket: Identifiable {
    let date: Date
    var totals = Totals()
    var costByVendor: [Vendor: Double] = [:]
    var tokensByVendor: [Vendor: Int] = [:]
    var costByModel: [String: Double] = [:]
    var tokensByModel: [String: Int] = [:]
    var id: Date { date }
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
    var output: Int { totals.output }
}

struct HeatCell: Identifiable {
    let weekday: Int // 0 = Monday
    let hour: Int
    var tokens = 0
    var requests = 0
    var cost = 0.0
    var id: Int { weekday * 24 + hour }
}

struct ModelRow: Identifiable {
    let model: String
    let name: String
    let vendor: Vendor
    let colorIndex: Int
    let totals: Totals
    let priceNote: String?
    let priced: Bool
    var id: String { model }
    var color: Color { Palette.series(colorIndex) }
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
    var output: Int { totals.output }
    var hitRate: Double { totals.hitRate }
}

struct VendorRow: Identifiable {
    let vendor: Vendor
    let totals: Totals
    var id: Vendor { vendor }
}

struct ProjectRow: Identifiable {
    let name: String
    let totals: Totals
    let sessions: Int
    let lastActive: Date
    let vendors: [Vendor]
    var id: String { name }
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
}

struct SessionRow: Identifiable {
    let id: String
    let title: String
    let project: String
    let client: Client
    let vendor: Vendor
    let start: Date
    let end: Date
    let totals: Totals
    let models: [String]
    let file: String?
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
    var duration: Double { end.timeIntervalSince(start) }
    var clientName: String { client.rawValue }
}

struct BudgetPoint: Identifiable {
    let date: Date
    let spent: Double
    var id: Date { date }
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
    var vendors: [VendorRow] = []
    var projects: [ProjectRow] = []
    var sessions: [SessionRow] = []
    var activeDays = 0

    var sessionCount: Int { sessions.count }
    var peakBucket: Bucket? { buckets.max { $0.tokens < $1.tokens } }
}

struct MonthBudget {
    var spent = 0.0
    var forecast = 0.0
    var daysElapsed = 1
    var daysInMonth = 30
    var points: [BudgetPoint] = []
    var monthKey = ""
}

@MainActor
@Observable
final class UsageStore {
    let settings: AppSettings

    private(set) var range: TimeRange = .month
    private(set) var vendorFilter: Vendor?
    private(set) var snapshot = Snapshot()
    private(set) var today = Totals()
    private(set) var month = MonthBudget()
    private(set) var lastWeek: [Bucket] = []
    private(set) var sources: [SourceStatus] = []
    private(set) var presentVendors: [Vendor] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var lastUpdated: Date?
    private(set) var eventCount = 0
    /// Bumps when the visible data set changes shape (range or filter switch, first load) to replay chart growth.
    private(set) var revision = 0

    @ObservationIgnored private var events: [UsageEvent] = []
    @ObservationIgnored private var costs: [Double?] = []
    @ObservationIgnored private var metas: [String: SessionMeta] = [:]
    @ObservationIgnored private var cache: [String: FileParse] = [:]
    @ObservationIgnored private var modelOrder: [String: Int] = [:]
    @ObservationIgnored private var modelRank: [String: Int] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timerInterval = -1
    @ObservationIgnored private var lastLoadKey = ""

    init(settings: AppSettings) {
        self.settings = settings
        settings.onChange = { [weak self] in self?.settingsChanged() }
        Task {
            await reload()
            await settings.refreshRateIfStale()
            await settings.refreshDeepSeekBalance()
        }
        scheduleTimer()
    }

    var menuBarTitle: String {
        guard hasLoaded else { return "—" }
        switch settings.menuBarMode {
        case .tokens: return Fmt.tokens(today.total)
        case .cost: return Fmt.money(today.cost, digits: today.cost >= 100 ? 0 : 2)
        case .both: return Fmt.tokens(today.total) + " · " + Fmt.money(today.cost, digits: 0)
        case .icon: return ""
        }
    }

    func select(_ range: TimeRange) {
        guard range != self.range else { return }
        self.range = range
        revision += 1
        rebuild()
    }

    func filter(_ vendor: Vendor?) {
        guard vendor != vendorFilter else { return }
        vendorFilter = vendor
        revision += 1
        rebuild()
    }

    private var loadConfig: LoadConfig {
        LoadConfig(claudeEnabled: settings.claudeEnabled, claudePath: settings.claudePath,
                   codexEnabled: settings.codexEnabled, codexPath: settings.codexPath,
                   codexArchived: settings.codexArchived)
    }

    private func settingsChanged() {
        scheduleTimer()
        let key = "\(loadConfig)"
        if key != lastLoadKey && hasLoaded {
            Task { await reload() }
        } else {
            recost()
            withAnimation(.smooth(duration: 0.4)) { rebuild() }
        }
    }

    private func scheduleTimer() {
        let interval = settings.refreshSeconds
        guard interval != timerInterval else { return }
        timerInterval = interval
        timer?.invalidate()
        timer = nil
        guard interval > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.reload() }
        }
    }

    func reload() async {
        guard !isLoading else { return }
        isLoading = true
        let config = loadConfig
        lastLoadKey = "\(config)"
        let previousCache = cache
        let result = await Task.detached(priority: .userInitiated) {
            UsageLoader.load(config: config, cache: previousCache)
        }.value

        events = result.events
        metas = result.metas
        cache = result.cache
        sources = result.sources
        eventCount = result.events.count

        // Colour follows the model, ranked once over all time, so filtering never repaints.
        var allTime: [String: Int] = [:]
        for e in events { allTime[e.model, default: 0] += e.total }
        let ranked = allTime.sorted { $0.value > $1.value }.map(\.key)
        // Each vendor's top model wears the vendor colour; other models take the slots vendors don't use.
        let vendorSlot: [Vendor: Int] = [.deepseek: 0, .anthropic: 1, .openai: 2, .other: 6]
        var freeSlots = [3, 4, 5, 7]
        var taken = Set<Vendor>()
        var order: [String: Int] = [:]
        for model in ranked {
            let v = Vendor.detect(model: model, hint: events.first { $0.model == model }?.vendor)
            if !taken.contains(v) {
                taken.insert(v)
                order[model] = vendorSlot[v]
            } else {
                order[model] = freeSlots.isEmpty ? 99 : freeSlots.removeFirst()
            }
        }
        modelOrder = order
        modelRank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1, $0) })
        presentVendors = Vendor.allCases.filter { v in events.contains { $0.vendor == v } }

        recost()
        if !hasLoaded { revision += 1 }
        withAnimation(.smooth(duration: 0.6)) {
            rebuild()
            hasLoaded = true
            lastUpdated = .now
        }
        isLoading = false
        settings.notifyBudgetIfNeeded(spent: month.spent, monthKey: month.monthKey)
    }

    private func recost() {
        let book = settings.priceBook
        costs = events.map { book.cost($0) }
    }

    private func rebuild() {
        let now = Date()
        snapshot = Self.build(events: events, costs: costs, metas: metas, range: range, vendor: vendorFilter,
                              now: now, modelOrder: modelOrder, modelRank: modelRank, book: settings.priceBook)
        let week = Self.build(events: events, costs: costs, metas: metas, range: .week, vendor: nil,
                              now: now, modelOrder: modelOrder, modelRank: modelRank, book: settings.priceBook)
        lastWeek = week.buckets
        today = week.buckets.last?.totals ?? Totals()
        month = Self.budget(events: events, costs: costs, now: now)
    }

    /// Every request of one session, oldest first, with its cost.
    func requests(for sessionId: String) -> [(event: UsageEvent, cost: Double?)] {
        zip(events, costs).filter { $0.0.sessionId == sessionId }.map { ($0.0, $0.1) }
    }

    func filePath(for sessionId: String) -> String? { metas[sessionId]?.file }

    // MARK: Export

    func csvSessions() -> String {
        var lines = ["会话,项目,工具,厂商,模型,开始,结束,请求,新输入,缓存写入,缓存读取,输出,总 Token,费用(\(settings.currency.rawValue))"]
        let df = ISO8601DateFormatter()
        for s in snapshot.sessions {
            let t = s.totals
            let cells: [String] = [s.title, s.project, s.client.rawValue, s.vendor.label, s.models.joined(separator: " / "),
                                   df.string(from: s.start), df.string(from: s.end), "\(t.requests)", "\(t.input)",
                                   "\(t.cacheWrite)", "\(t.cacheRead)", "\(t.output)", "\(t.total)",
                                   String(format: "%.4f", t.cost)]
            lines.append(cells.map(Self.csvCell).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    func csvDaily() -> String {
        var lines = ["日期,请求,新输入,缓存写入,缓存读取,输出,总 Token,费用(\(settings.currency.rawValue))"]
        let df = DateFormatter()
        df.dateFormat = snapshot.unit == .hour ? "yyyy-MM-dd HH:00" : "yyyy-MM-dd"
        for b in snapshot.buckets {
            let t = b.totals
            lines.append([df.string(from: b.date), "\(t.requests)", "\(t.input)", "\(t.cacheWrite)", "\(t.cacheRead)",
                          "\(t.output)", "\(t.total)", String(format: "%.4f", t.cost)].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    private static func csvCell(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    // MARK: Aggregation

    nonisolated static func budget(events: [UsageEvent], costs: [Double?], now: Date) -> MonthBudget {
        let cal = Calendar.current
        let monthInterval = cal.dateInterval(of: .month, for: now)!
        var b = MonthBudget()
        b.daysInMonth = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        b.daysElapsed = cal.component(.day, from: now)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        b.monthKey = f.string(from: now)

        var perDay = [Double](repeating: 0, count: b.daysInMonth)
        for (e, c) in zip(events, costs) where e.date >= monthInterval.start && e.date < monthInterval.end {
            let day = cal.component(.day, from: e.date) - 1
            perDay[day] += c ?? 0
        }
        var running = 0.0
        for day in 0..<b.daysElapsed {
            running += perDay[day]
            b.points.append(BudgetPoint(date: cal.date(byAdding: .day, value: day, to: monthInterval.start)!, spent: running))
        }
        b.spent = running
        // Pace on the elapsed fraction of the month, including today's partial day.
        let elapsed = max(now.timeIntervalSince(monthInterval.start), 3600) / monthInterval.duration
        b.forecast = running / elapsed
        return b
    }

    nonisolated static func build(events: [UsageEvent], costs: [Double?], metas: [String: SessionMeta],
                                  range: TimeRange, vendor: Vendor?, now: Date, modelOrder: [String: Int],
                                  modelRank: [String: Int] = [:], book: PriceBook) -> Snapshot {
        let cal = Calendar.current
        var s = Snapshot()
        s.range = range
        s.interval = range.interval(now: now, earliest: events.first?.date, calendar: cal)
        s.unit = range == .today ? .hour : .day

        if range != .all {
            let prev = DateInterval(start: s.interval.start.addingTimeInterval(-s.interval.duration), end: s.interval.start)
            var p = Totals()
            for (e, c) in zip(events, costs) where e.date >= prev.start && e.date < prev.end
                && (vendor == nil || e.vendor == vendor) {
                p.add(e, cost: c)
            }
            s.previous = p
        }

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
        var byVendor: [Vendor: Totals] = [:]
        var byProject: [String: (Totals, Set<String>, Date, Set<Vendor>)] = [:]
        var bySession: [String: (Totals, Date, Date, String, Set<String>, Client, Vendor)] = [:]
        var days = Set<Date>()

        for (e, c) in zip(events, costs) where e.date >= s.interval.start && e.date < s.interval.end
            && (vendor == nil || e.vendor == vendor) {
            s.totals.add(e, cost: c)
            days.insert(cal.startOfDay(for: e.date))

            let key = cal.dateInterval(of: s.unit, for: e.date)!.start
            if let i = bucketIndex[key] {
                s.buckets[i].totals.add(e, cost: c)
                s.buckets[i].costByVendor[e.vendor, default: 0] += c ?? 0
                s.buckets[i].tokensByVendor[e.vendor, default: 0] += e.total
                s.buckets[i].costByModel[e.model, default: 0] += c ?? 0
                s.buckets[i].tokensByModel[e.model, default: 0] += e.total
            }

            let weekday = (cal.component(.weekday, from: e.date) + 5) % 7
            let cell = weekday * 24 + cal.component(.hour, from: e.date)
            s.heat[cell].tokens += e.total
            s.heat[cell].requests += 1
            s.heat[cell].cost += c ?? 0

            byModel[e.model, default: Totals()].add(e, cost: c)
            byVendor[e.vendor, default: Totals()].add(e, cost: c)

            var p = byProject[e.project] ?? (Totals(), [], e.date, [])
            p.0.add(e, cost: c); p.1.insert(e.sessionId); p.2 = max(p.2, e.date); p.3.insert(e.vendor)
            byProject[e.project] = p

            var ss = bySession[e.sessionId] ?? (Totals(), e.date, e.date, e.project, [], e.client, e.vendor)
            ss.0.add(e, cost: c); ss.1 = min(ss.1, e.date); ss.2 = max(ss.2, e.date); ss.4.insert(e.model)
            bySession[e.sessionId] = ss
        }
        s.activeDays = days.count

        s.models = byModel.map { model, totals in
            let rule = book.rule(for: model)
            return ModelRow(model: model, name: Pricing.displayName(model),
                            vendor: Vendor.detect(model: model, hint: rule?.vendor),
                            colorIndex: modelOrder[model] ?? 99, totals: totals,
                            priceNote: rule.map { $0.match == .contains ? $0.note : ($0.note.isEmpty ? nil : $0.note) } ?? nil,
                            priced: rule != nil)
        }
        .sorted { $0.totals.total > $1.totals.total }

        s.vendors = Vendor.allCases.compactMap { v in byVendor[v].map { VendorRow(vendor: v, totals: $0) } }

        s.projects = byProject.map {
            ProjectRow(name: $0.key, totals: $0.value.0, sessions: $0.value.1.count, lastActive: $0.value.2,
                       vendors: Vendor.allCases.filter($0.value.3.contains))
        }
        .sorted { $0.totals.total > $1.totals.total }

        s.sessions = bySession.map { sid, v in
            let meta = metas[sid]
            let title = meta?.title ?? meta?.firstPrompt ?? (v.5 == .codex ? "Codex 会话" : "未命名会话")
            let models = v.4.sorted { (modelRank[$0] ?? 99) < (modelRank[$1] ?? 99) }.map(Pricing.displayName)
            return SessionRow(id: sid, title: title, project: v.3, client: v.5, vendor: v.6, start: v.1, end: v.2,
                              totals: v.0, models: models, file: meta?.file)
        }
        .sorted { $0.end > $1.end }

        return s
    }
}
