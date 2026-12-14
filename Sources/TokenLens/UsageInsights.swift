import Foundation

/// Locally observed rules have a lower time bound. Earlier requests have no
/// historical price here. Hold today's exchange rate fixed for both valuations.
struct ObservedPrices: Codable, Sendable {
    let date: Date
    let local: [PriceRule]
    let online: [PriceRule]

    func matches(_ other: Self) -> Bool {
        local.elementsEqual(other.local) { $0.hasSameTerms(as: $1) }
            && online.elementsEqual(other.online) { $0.hasSameTerms(as: $1) }
    }
}

struct ModeGroup: Hashable, Sendable {
    let model: String
    let client: Client
    let effort: String?
    let thinking: String?
    let speed: String?

    init(_ e: UsageEvent) {
        model = e.model
        client = e.client
        effort = e.mode.effort
        thinking = e.mode.thinking
        speed = e.mode.speed ?? (e.fast ? "fast" : nil)
    }

    var label: String {
        let level = effort.map(RequestMode.effortLabel) ?? (thinking.map {
            $0 == "disabled" ? tr("关闭思考") : ($0 == "adaptive" ? tr("自适应") : tr("思考"))
        } ?? tr("强度未知"))
        return level + " · " + (speed.map(RequestMode.speedLabel) ?? tr("速度未知"))
    }
}

struct ModeSample: Sendable {
    var totals = Totals()
    var firstTokenMs = 0.0
    var turns = 0
    var meanCost: Double? {
        totals.unpriced == 0 && totals.requests > 0 ? totals.cost / Double(totals.requests) : nil
    }
}

struct PeriodEvidence: Sendable {
    var totals = Totals()
    var components: [CostCategory: Double] = [:]
    var byModel: [String: Double] = [:]
    var byProject: [String: Double] = [:]
    var child = PricedAmount()
    var accelerated = PricedAmount()
    var cacheIssues: [String: Int] = [:]
    var missed = 0
    var pendingTokens = 0
    var blocked = 0
    var retries = 0

    mutating func include(_ e: UsageEvent, charge: LedgerCharge, book: PriceBook, project: String) {
        totals.add(e, cost: charge)
        for part in book.knownComponents(e, charge: charge) { components[part.category, default: 0] += part.amount }
        if let amount = charge.known {
            byModel[e.model, default: 0] += amount
            byProject[project, default: 0] += amount
        }
        if let root = e.rootTurnID, let turn = e.turnID, root != turn { child.add(charge) }
        if let speed = e.mode.speed {
            if ["fast", "priority", "ultrafast"].contains(speed) { accelerated.add(charge) }
        } else if e.fast { accelerated.add(charge) }
        if let reason = e.mode.cacheIssue { cacheIssues[reason, default: 0] += 1 }
        missed += e.mode.cacheMissedTokens ?? 0
        pendingTokens += e.mode.unattributedTokens ?? 0
        blocked += e.deepSeekWeb?.blocked ?? 0
    }
}

struct YearProgress: Sendable {
    var year = 0
    var activeDays = 0
    var longestRun = 0
    var projects = Set<String>()
    var milestones: [ProjectMilestone] = []
    var closedMonths = 0
    var withinBudget = 0
    var bestCacheDay: (date: Date, share: Double)?
    var budget: Double?
}

/// Built only when the review is opened. Group by response evidence, never by
/// account plan or a preference saved after a request.
struct UsageInsights: Sendable {
    var current = PeriodEvidence()
    var previous = PeriodEvidence()
    var modes: [ModeGroup: ModeSample] = [:]
    var year = YearProgress()
    var historical = 0.0
    var revalued = 0.0
    var comparable = 0
    var currency: Currency = .usd
    var interval = DateInterval()
    var scope = ""
    var canCompare: Bool {
        previous.totals.requests > 0 && current.totals.unpriced == 0 && previous.totals.unpriced == 0
    }

    static func build(events: [UsageEvent], charges: [LedgerCharge], ledger: ExecutionLedger,
                      scope: UsageScope, book: PriceBook, period: DateInterval, now: Date,
                      catalog: ProjectCatalog = .init(), history: [ObservedPrices] = [],
                      milestones: [ProjectMilestone] = [], budget: Double = 0,
                      calendar: Calendar = .current) -> Self {
        var result = Self()
        result.scope = scope.label
        result.currency = book.display
        let end = max(period.start, min(period.end, now))
        result.interval = DateInterval(start: period.start, end: end)
        let prior = period.start.addingTimeInterval(-result.interval.duration)
        guard events.count == charges.count, let year = calendar.dateInterval(of: .year, for: now),
              let month = calendar.dateInterval(of: .month, for: now) else { return result }
        result.year.year = calendar.component(.year, from: now)
        let schedules = history.filter { $0.date <= end }.sorted { $0.date < $1.date }
        var priceIndex = 0
        var observed: PriceBook?
        var days: [Date: Totals] = [:], months: [Date: Totals] = [:]
        var dayWindow: DateInterval?, monthWindow: DateInterval?
        var seen = Set<String>()
        var sessionTurns = Set<String>()
        let start = events.partitioningIndex { $0.date >= min(year.start, prior) }
        let stop = events.partitioningIndex { $0.date >= now }
        for i in start..<stop {
            if i.isMultiple(of: 256), Task.isCancelled { return result }
            let e = events[i]
            guard (scope.vendor == nil || scope.vendor == e.vendor),
                  (scope.client == nil || scope.client == e.client) else { continue }
            let project = e.sourceProjectID.map(catalog.rootID) ?? e.project
            let charge = charges[i]
            if e.date >= year.start {
                if dayWindow == nil || e.date >= dayWindow!.end { dayWindow = calendar.dateInterval(of: .day, for: e.date) }
                if monthWindow == nil || e.date >= monthWindow!.end { monthWindow = calendar.dateInterval(of: .month, for: e.date) }
                if e.kind == .request, let day = dayWindow?.start {
                    days[day, default: Totals()].add(e, cost: charge)
                    if !project.isEmpty { result.year.projects.insert(project) }
                }
                if let stamp = monthWindow?.start, stamp < month.start {
                    months[stamp, default: Totals()].add(e, cost: charge)
                }
            }
            guard e.date >= prior, e.date < end else { continue }
            let label = catalog.label(project)
            guard e.date >= period.start else {
                result.previous.include(e, charge: charge, book: book, project: label)
                continue
            }
            result.current.include(e, charge: charge, book: book, project: label)
            while priceIndex < schedules.count, schedules[priceIndex].date <= e.date {
                let schedule = schedules[priceIndex]
                observed = PriceBook(rules: schedule.local, usdToCny: book.usdToCny, display: book.display, online: schedule.online)
                priceIndex += 1
            }
            if let current = charge.exact, let old = observed?.cost(e) {
                result.historical += old
                result.revalued += current
                result.comparable += 1
            }
            guard e.kind == .request else { continue }
            let key = ModeGroup(e)
            result.modes[key, default: ModeSample()].totals.add(e, cost: charge)
            if let turn = e.turnID {
                sessionTurns.insert(e.sessionId + "|" + turn)
                if let record = ledger.turns[turn], record.threadID == e.sessionId,
                   let ms = record.firstTokenMs, ms >= 0, ms.isFinite, seen.insert(turn).inserted {
                    result.modes[key, default: ModeSample()].firstTokenMs += ms
                    result.modes[key, default: ModeSample()].turns += 1
                }
            }
        }
        for item in ledger.activities.values where item.kind == .retry {
            guard item.endedAt >= period.start, item.endedAt < end,
                  sessionTurns.contains(item.threadID + "|" + item.turnID) else { continue }
            result.current.retries += 1
        }
        var lastDay: Date?, run = 0
        for day in days.keys.sorted() {
            run = lastDay.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == day ? run + 1 : 1
            result.year.longestRun = max(result.year.longestRun, run)
            lastDay = day
            if let t = days[day], t.requests >= 10, t.promptSum > 0, t.hitRate > (result.year.bestCacheDay?.share ?? 0) {
                result.year.bestCacheDay = (day, t.hitRate)
            }
        }
        result.year.activeDays = days.count
        result.year.milestones = milestones.filter {
            $0.date >= year.start && $0.date <= now && result.year.projects.contains(catalog.rootID($0.projectID))
        }.sorted { $0.date > $1.date }
        if scope == .all, budget > 0 {
            result.year.budget = budget
            for t in months.values where t.unpriced == 0 {
                result.year.closedMonths += 1
                if t.cost <= budget { result.year.withinBudget += 1 }
            }
        }
        return result
    }
}
