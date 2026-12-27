import Foundation

extension HomeProvider {
    static func hudProvider(_ client: Client) -> Self {
        switch client {
        case .codex: .chatgpt
        case .claudeCode, .chat: .claude
        case .antigravity: .antigravity
        case .harness: .deepseek
        }
    }
}

struct HUDItem: Identifiable {
    let provider: HomeProvider
    let waiting: [AgentSignal]
    let active: [AgentSignal]
    let replies: [WorkReply]
    var working: Int { active.count - waiting.count }
    let quota: PetStats.Allowance?
    let readings: [PetStats.Allowance]
    let unavailable: String
    var id: String { provider.id }

    static func tightest(_ values: [PetStats.Allowance], now: Date) -> PetStats.Allowance? {
        let fresh = values.filter { !$0.stale && ($0.reset ?? .distantFuture) > now }
        return fresh.filter { $0.remaining != nil }.min { ($0.remaining ?? 100) < ($1.remaining ?? 100) }
            ?? fresh.first { $0.amount != nil }
    }

    /// Reset timestamps tell us when a window ends, not its length. Prefer
    /// the explicitly named short window only, never a weekly reset due soon.
    static func pick(_ values: [PetStats.Allowance], now: Date, shortest: Bool) -> PetStats.Allowance? {
        if shortest, let short = values.first(where: {
            !$0.stale && $0.remaining != nil && ($0.reset ?? .distantFuture) > now &&
            ($0.label == "5 小时" || $0.id.hasSuffix("/session") || $0.id.hasSuffix("-5h"))
        }) { return short }
        return tightest(values, now: now)
    }

    @MainActor init(_ provider: HomeProvider, store: UsageStore, signals: [AgentSignal], now: Date,
                    options: HUDOptions = .init()) {
        self.provider = provider
        let selected = signals.filter { HomeProvider.hudProvider($0.client) == provider && $0.phase != .idle }
        active = selected
        waiting = selected.filter { $0.phase == .waiting }
        replies = store.replies.items.filter { HomeProvider.hudProvider($0.client) == provider }
        var data = PetStats()
        data.scope = provider.scope
        data.updateProviderAllowance(from: store, now: now)
        let fresh = data.allowances.filter { !$0.stale && ($0.reset ?? .distantFuture) > now }
        let limiting = Self.pick(fresh.filter { provider != .chatgpt || $0.codex }, now: now,
                                 shortest: options.shortest && options.writesNumbers)
            ?? Self.tightest(fresh, now: now)
        quota = limiting
        // The limiting window in the rail must also appear on the two-line card.
        if let limiting, !fresh.prefix(2).contains(where: { $0.id == limiting.id }) {
            readings = [limiting] + fresh.filter { $0.id != limiting.id }
        } else { readings = fresh }
        if data.allowances.contains(where: \.stale) || data.quotaMessage.contains("等待新读数") {
            unavailable = tr("等待新读数")
        } else if data.quotaMessage.hasSuffix("数据源已关闭") {
            unavailable = tr("数据源已关闭")
        } else if provider == .deepseek {
            unavailable = tr("暂无余额读数")
        } else {
            unavailable = AppLanguage.current == .chinese ? data.quotaMessage :
                AppLanguage.strings[data.quotaMessage] ?? tr("暂无可用额度窗口")
        }
    }
    var summary: String {
        if !waiting.isEmpty { return tr("等你确认") + " · \(waiting.count)" }
        if let first = replies.first { return first.label + " · \(replies.count)" }
        return working > 0 ? tr("工作中") + " · \(working)" : tr("暂无活动")
    }
    func description(used: Bool) -> String {
        guard let quota else { return "—" }
        let scope = quota.remaining == nil ? "" : (used ? tr("已用") : tr("剩余")) + " "
        return Self.title(quota) + " " + scope + Self.number(quota, used: used)
    }
    static func number(_ item: PetStats.Allowance, used: Bool = false) -> String {
        if let percent = item.remaining {
            return (item.estimated ? "≈" : "") + String(format: "%.1f%%", used ? 100 - percent : percent)
        }
        return item.amount ?? "—"
    }
    static func title(_ item: PetStats.Allowance) -> String {
        let label = localizedLabel(item.label)
        return item.pool.isEmpty ? label : localizedLabel(item.pool) + " · " + label
    }
    func compactValue(used: Bool) -> String {
        guard let quota else { return "—" }
        if let percent = quota.remaining {
            let value = used ? (100 - percent).rounded(.up) : percent.rounded(.down)
            return (quota.estimated ? "≈" : "") + String(Int(value)) + "%"
        }
        if provider == .deepseek, let amount = quota.amount {
            return (quota.label == "CNY" ? "¥" : quota.label == "USD" ? "$" : "") + amount
        }
        return quota.amount ?? "—"
    }
}

/// Rolling windows end at the snapshot time, independent of dashboard filters.
enum HUDSpan: Int, CaseIterable, Sendable {
    case day = 1, week = 7, month = 30
    var label: String { self == .day ? "24h" : "\(rawValue)d" }
    var bins: Int { self == .day ? 24 : rawValue }
    var duration: Double { Double(rawValue) * 86400 }
}
struct HUDWindowStats: Sendable {
    var total = Totals()
    var bins: [Totals]
    init(_ span: HUDSpan) { bins = Array(repeating: Totals(), count: span.bins) }

    mutating func add(_ event: UsageEvent, cost: LedgerCharge, saved: Double, age: TimeInterval, span: HUDSpan) {
        // Each bin covers (start, end], just like the rolling total.
        let index = bins.count - 1 - min(bins.count - 1, max(0, Int(age / (span.duration / Double(bins.count)))))
        total.add(event, cost: cost, saved: saved)
        bins[index].add(event, cost: cost, saved: saved)
    }
}
struct HUDProviderStats: Sendable {
    var periods = Dictionary(uniqueKeysWithValues: HUDSpan.allCases.map { ($0, HUDWindowStats($0)) })
    struct Latest: Sendable, Equatable {
        let date: Date
        let model: String
        let tokens: Int
    }
    var recent = Totals()
    var prior = Totals()
    var today = Totals()
    var month = PricedAmount()
    var pulse = Pulse()
    var minute = HUDMinute()
    var latest: Latest?
    var models: [String: Int] = [:]

    mutating func add(_ event: UsageEvent, cost: LedgerCharge, saved: Double, age: TimeInterval,
                      dayStart: Date, monthStart: Date) {
        guard age >= 0 else { return }
        if latest == nil && event.kind == .request {
            latest = Latest(date: event.date, model: event.model, tokens: event.total)
        }
        if event.date >= monthStart { month.add(cost) }
        if event.date >= dayStart {
            today.add(event, cost: cost, saved: saved)
            models[event.model, default: 0] += event.total
        }
        if age < 60 { minute.include(event) }
        if age <= 3600 {
            pulse.perMinute[59 - min(59, Int(age / 60))] += event.total
            if event.kind == .request { pulse.requestsLastHour += 1 }
            if age <= 900 { pulse.tokensLast15 += event.total }
        }
        if age < 900 { recent.add(event, cost: cost, saved: saved) }
        else if age < 1800 { prior.add(event, cost: cost, saved: saved) }
        for span in HUDSpan.allCases where age < span.duration {
            periods[span]?.add(event, cost: cost, saved: saved, age: age, span: span)
        }
    }
}

struct HUDRecentSession: Identifiable, Sendable {
    let destination: ConsentSession
    let project: String
    let date: Date
    var tokens: Int
    var id: ConsentSession { destination }

    struct Summary: Sendable {
        var asOf: Date = .distantPast
        var today: [HomeProvider: Int] { stats.mapValues { $0.today.total } }
        var stats: [HomeProvider: HUDProviderStats] = [:]
        var recent: [HomeProvider: [HUDRecentSession]] = [:]
    }

    /// The ledger is chronological. One backward pass aggregates only the
    /// newest threads, plus today's per-client usage independent of the filter.
    static func build(_ events: [UsageEvent], costs: [LedgerCharge] = [], savings: [Double] = [], limit: Int = 6, now: Date = .now) -> Summary {
        guard limit > 0 else { return Summary() }
        var summary = Summary(asOf: now)
        let today = Calendar.current.startOfDay(for: now)
        let monthStart = Calendar.current.dateInterval(of: .month, for: now)?.start ?? today
        var rows: [ConsentSession: Self] = [:]
        var counts: [HomeProvider: Int] = [:]
        for i in events.indices.reversed() {
            if i.isMultiple(of: 512), Task.isCancelled { return Summary() }
            let client = events[i].client, sid = events[i].sessionId
            let provider = HomeProvider.hudProvider(client)
            let age = now.timeIntervalSince(events[i].date)
            guard age >= 0 else { continue }
            if age < HUDSpan.month.duration || events[i].date >= monthStart || summary.stats[provider]?.latest == nil {
                summary.stats[provider, default: HUDProviderStats()].add(events[i],
                    cost: costs.indices.contains(i) ? costs[i] : .unknown,
                    saved: savings.indices.contains(i) ? savings[i] : 0, age: age, dayStart: today, monthStart: monthStart)
            }
            guard events[i].kind == .request, !sid.isEmpty else { continue }
            let session = client == .antigravity && sid.hasPrefix("antigravity:")
                ? String(sid.dropFirst("antigravity:".count)) : sid
            let destination = ConsentSession(client: client, session: session)
            if rows[destination] != nil {
                rows[destination]?.tokens += events[i].total
            } else if counts[provider, default: 0] < limit {
                counts[provider, default: 0] += 1
                rows[destination] = Self(destination: destination, project: events[i].project, date: events[i].date,
                                         tokens: events[i].total)
            }
        }
        let sorted = rows.values.sorted { ($0.date, $0.destination.session) > ($1.date, $1.destination.session) }
        summary.recent = Dictionary(grouping: sorted) { HomeProvider.hudProvider($0.destination.client) }
        return summary
    }
}

struct HUDNotice: Identifiable, Equatable {
    enum Kind { case waiting, completion, issue, lowQuota }
    let id: String
    let kind: Kind
    let destination: ConsentSession?
    let project: String
    let label: String
    let date: Date
    let provider: HomeProvider

    init(_ pending: AgentSignal) {
        id = "wait|" + pending.id + "|" + String(pending.since.timeIntervalSince1970)
        kind = .waiting
        destination = pending.destination
        provider = .hudProvider(pending.client)
        project = pending.displayName
        label = pending.phase.label
        date = pending.since
    }
    init(_ response: WorkReply) {
        id = "reply|" + response.id
        kind = response.outcome == .completed ? .completion : .issue
        destination = response.destination
        provider = .hudProvider(response.client)
        project = response.project.isEmpty ? response.client.short : response.project
        label = response.label
        date = response.date
    }
    init?(provider: HomeProvider, reading: PetStats.Allowance, threshold: Int, now: Date) {
        guard threshold > 0, !reading.stale, !reading.estimated, (reading.reset ?? .distantFuture) > now,
              let percent = reading.remaining, percent >= 0, percent < Double(threshold) else { return nil }
        id = "quota|" + provider.rawValue + "|" + reading.id
        kind = .lowQuota
        self.provider = provider
        destination = nil
        project = HUDItem.title(reading) + " · " + tr("剩余") + " " + HUDItem.number(reading)
        label = tr("额度偏低")
        date = reading.observed ?? now
    }
}

/// A close button dismisses the visual cue only. The underlying permission
/// request belongs to the original client and can never be approved here.
struct HUDNoticeQueue {
    private var seen: Set<String> = []
    private(set) var queued: [HUDNotice] = []
    var current: HUDNotice? { queued.first }

    mutating func reconcile(_ notices: [HUDNotice], preserving receipt: HUDNotice? = nil) {
        var live = Dictionary(notices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Never recreate a dismissed item or hold on to a resolved question.
        // Preserve at most the receipt already on screen, not the backlog.
        if let receipt, receipt.kind == .completion || receipt.kind == .issue,
           queued.contains(where: { $0.id == receipt.id }), live[receipt.id] == nil {
            live[receipt.id] = receipt
        }
        seen.formIntersection(live.keys)
        queued = queued.compactMap { live[$0.id] }
        for notice in notices where seen.insert(notice.id).inserted {
            if notice.kind == .waiting, let i = queued.firstIndex(where: { $0.kind != .waiting }) {
                queued.insert(notice, at: i)
            } else { queued.append(notice) }
        }
        // A burst should not obscure the desktop for minutes. Everything
        // remains available in its provider's session list.
        // The burst limit applies only to receipts. An unresolved question
        // must still be reachable after earlier questions have been answered.
        if queued.count > 6 {
            let waits = queued.prefix(while: { $0.kind == .waiting }).count
            queued = Array(queued.prefix(max(waits, 6)))
        }
    }

    mutating func dismiss(_ id: String) {
        if current?.id == id { queued.removeFirst() }
    }
}
