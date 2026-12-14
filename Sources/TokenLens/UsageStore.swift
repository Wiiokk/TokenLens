import SwiftUI

/// A one-shot deadline, never a periodic poll. Leave room for the UI on an
/// unusually expensive ledger by spacing scans by twice their last runtime.
struct LedgerReloadPlan {
    private var lastStart: ContinuousClock.Instant?
    private(set) var deadline: ContinuousClock.Instant?

    mutating func started(at now: ContinuousClock.Instant = .now) {
        lastStart = now
        deadline = nil
    }

    mutating func request(boostWrite: Bool, active: Bool, scanMillis: Int,
                          now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant? {
        let gap: Duration = boostWrite ? .milliseconds(2 * min(2_500, max(500, scanMillis))) : .seconds(active ? 5 : 30)
        let target = max(now, lastStart.map { $0.advanced(by: gap) } ?? now)
        if let deadline, deadline <= target { return nil }
        deadline = target
        return target
    }
}

struct Bucket: Identifiable, Sendable {
    let date: Date
    var totals = Totals()
    var costByVendor: [Vendor: PricedAmount] = [:]
    var tokensByVendor: [Vendor: Int] = [:]
    var costByModel: [String: Double] = [:]
    var tokensByModel: [String: Int] = [:]
    var id: Date { date }
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
    var output: Int { totals.output }

    mutating func add(_ event: UsageEvent, cost: Double?, saved: Double, light: Bool) {
        totals.add(event, cost: cost, saved: saved)
        costByVendor[event.vendor, default: PricedAmount()].add(cost)
        tokensByVendor[event.vendor, default: 0] += event.total
        if !light {
            costByModel[event.model, default: 0] += cost ?? 0
            tokensByModel[event.model, default: 0] += event.total
        }
    }
}

/// One half-hour of the week.
struct HeatCell: Identifiable, Sendable {
    let weekday: Int // 0 = Monday
    let slot: Int // 0...47, half hours
    var tokens = 0
    var requests = 0
    var cost = 0.0
    var hour: Int { slot / 2 }
    var id: Int { weekday * 48 + slot }
}

/// One calendar day, for the daily heatmap.
struct DayCell: Identifiable, Sendable {
    let date: Date
    var tokens = 0
    var requests = 0
    var cost = 0.0
    var id: Date { date }
}

struct ModelRow: Identifiable, Sendable {
    let model: String
    let name: String
    let vendor: Vendor
    let colorIndex: Int
    let totals: Totals
    let priceNote: String?
    var id: String { model }
    var color: Color { Palette.series(colorIndex) }
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
    var output: Int { totals.output }
    var hitRate: Double { totals.hitRate }
    var avgPrompt: Int { totals.avgPrompt }
    var vendorName: String { vendor.label }
    var perRequest: Double { requests > 0 ? cost / Double(requests) : 0 }
    var blended: Double { totals.blendedRate }
    var thinking: Int { totals.thinking }
    var thinkingShare: Double { totals.thinkingShare }
    var latency: Double { totals.avgLatency }
    var speed: Double { totals.outputSpeed }
    var hidden: Int { totals.hiddenTokens }
}

struct VendorRow: Identifiable, Sendable {
    let vendor: Vendor
    let totals: Totals
    var id: Vendor { vendor }
}

struct ProjectRow: Identifiable, Sendable {
    let name: String
    let totals: Totals
    let sessions: Int
    let lastActive: Date
    let vendors: [Vendor]
    let branches: [String]
    var id: String { name }
    var tokens: Int { totals.total }
    var cost: Double { totals.cost }
    var requests: Int { totals.requests }
    var branchesText: String { branches.joined(separator: ", ") }
}

struct SessionRow: Identifiable, Sendable {
    let id: String
    let title: String
    let project: String
    let branch: String?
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
    /// Time actually worked: gaps over 30 minutes between responses don't count.
    var active: Double = 0
    var duration: Double { active }
    /// First to last response, including days the session sat idle.
    var span: Double { end.timeIntervalSince(start) }
    var clientName: String { client.rawValue }
    var avgPrompt: Int { totals.avgPrompt }
}

/// One API response, as shown in the request log.
struct FeedItem: Identifiable, Sendable {
    let id: String
    let date: Date
    let client: Client
    let vendor: Vendor
    let model: String
    let project: String
    let branch: String?
    let sessionId: String
    let prompt: Int
    let input: Int
    let cacheRead: Int
    let cacheWrite: Int
    let output: Int
    let cost: Double?
    let saved: Double
    var kind: EventKind = .request
    var thinking = 0
    var webCalls = 0
    var latencyMs: Int?
    /// The parsed record, for the detail panel's log and cost breakdown.
    var event: UsageEvent? = nil
    var total: Int { input + cacheRead + cacheWrite + output }
    var costValue: Double { cost ?? 0 }
    var clientName: String { client.rawValue }
    var kindName: String { kind.label }
    var hitRate: Double { prompt > 0 ? Double(cacheRead) / Double(prompt) : 0 }
    var latency: Double { Double(latencyMs ?? 0) / 1000 }
    /// Output tokens per second; 0 when the request time is unknown.
    var speed: Double { (latencyMs ?? 0) > 0 ? Double(output) / latency : 0 }
}

/// A compaction as shown in the UI: metadata joined with its (exact or estimated) usage.
struct CompactionRow: Identifiable, Sendable {
    let id: String
    let date: Date
    let sessionId: String
    let title: String
    let project: String
    let trigger: String
    let preTokens: Int
    let postTokens: Int
    let durationMs: Int
    let tokens: Int
    let cost: Double
    let estimated: Bool
}

struct ContextBin: Identifiable, Sendable {
    let label: String
    let upper: Int
    var count = 0
    var id: String { label }
}

struct BudgetPoint: Identifiable, Sendable {
    let date: Date
    let amount: PricedAmount
    var spent: Double { amount.value }
    var id: Date { date }
}

struct Snapshot: Sendable {
    var boostBasis: [String: BoostBasis] = [:]
    var client: Client?
    var vendor: Vendor?
    var range: TimeRange = .month
    var rangeTitle = TimeRange.month.longLabel
    var interval = DateInterval()
    var unit: Calendar.Component = .day
    var totals = Totals()
    var previous: Totals?
    var buckets: [Bucket] = []
    var heat: [HeatCell] = []
    /// The last 52 weeks by day (independent of the selected range), Monday-aligned.
    var calendar: [DayCell] = []
    var models: [ModelRow] = []
    var vendors: [VendorRow] = []
    var projects: [ProjectRow] = []
    var sessions: [SessionRow] = []
    var feed: [FeedItem] = []
    var contextBins: [ContextBin] = []
    var p50Prompt = 0
    var p95Prompt = 0
    var activeDays = 0
    var compactions: [CompactionRow] = []
    var errorCount = 0
    var errorKinds: [(String, Int)] = []

    var sessionCount: Int { sessions.count }
    var peakBucket: Bucket? { buckets.max { $0.tokens < $1.tokens } }
}

struct MonthBudget: Sendable {
    var amount = PricedAmount()
    var spent: Double { amount.value }
    var forecast: Double?
    var daysElapsed = 1
    var daysInMonth = 30
    var points: [BudgetPoint] = []
    var monthKey = ""
    func remaining(budget: Double) -> Double? {
        guard budget > 0, amount.unpriced == 0 else { return nil }
        return max(0, budget - spent)
    }
}

/// Rolling last hour, for the live strip.
struct Pulse: Sendable {
    var perMinute: [Int] = Array(repeating: 0, count: 60)
    var tokensLast15 = 0
    var requestsLastHour = 0
    var last: FeedItem?

    var ratePerMinute: Int { tokensLast15 / 15 }
}

private struct BuildOutput: Sendable {
    var execution: ExecutionSnapshot
    var exploration: ExplorationSnapshot
    var snapshot: Snapshot
    var week: [Bucket]
    var today: Totals
    var month: MonthBudget
    var pulse: Pulse
    var scopedToday: Totals
    var scopedMonth: Totals
    var plan: PlanStatus
    var untracked: [UntrackedQuota]
}

/// One plan-limit window: what Claude Code used in it, at API list prices.
struct PlanWindow: Sendable {
    var start: Date
    var end: Date?
    var cost = 0.0
    var tokens = 0
    var requests = 0
    /// Share of the limit; nil until a limit hit or a manual calibration gives the limit's size.
    var share: Double?
    var source: CapSource = .none
}

/// Where a window's limit size comes from.
enum CapSource: Sendable {
    case none, hit, manual, official
    var label: String {
        switch self {
        case .none: "未校准"
        case .hit: "按上次触顶估算"
        case .manual: "按手动校准估算"
        case .official: "官方"
        }
    }
}

/// Manual calibration: API-equivalent USD the user's plan allows per window.
struct PlanCaps: Sendable {
    var sessionUSD = 0.0
    var weekUSD = 0.0
    var at: Date?
}

/// Where the Claude subscription stands. Anthropic does not publish token caps, so shares are estimates
/// calibrated on the last time a limit was actually hit.
struct PlanStatus: Sendable {
    var plan: ClaudePlan = .api
    var detected = false
    var monthlyPrice = 0.0
    var session: PlanWindow?
    var week: PlanWindow?
    var weekResetKnown = false
    var officialAt: Date?
    var officialFromDesktop = false
    var opusWeek: Double?
    var sonnetWeek: Double?
    /// API-equivalent value of the usage in the current billing period.
    var periodValue = 0.0
    var period = DateInterval()
    var lastHit: LimitHit?
    var hits = 0
    var active: Bool { plan != .api && plan != .auto }
    /// How many months of subscription the API-equivalent usage this month is worth.
    var multiple: Double { monthlyPrice > 0 ? periodValue / monthlyPrice : 0 }
}

@MainActor
@Observable
final class UsageStore {
    let settings: AppSettings
    let boost = BoostMonitor()
    let consent = ConsentMonitor()
    var isDemo: Bool { demo }

    private(set) var customPeriod = CustomPeriod.load(from: AppPreferences.defaults)
    private(set) var range: TimeRange = .month
    private(set) var scope: UsageScope
    var vendorFilter: Vendor? { scope.vendor }

    private typealias LedgerSlice = (events: [UsageEvent], costs: [Double?], savings: [Double])
    @ObservationIgnored private var antigravityLedger: LedgerSlice = ([], [], [])
    private var scopedLedger: LedgerSlice {
        scope == .antigravity ? antigravityLedger : (events, costs, savings)
    }
    private(set) var execution = ExecutionSnapshot()
    @ObservationIgnored private var executionLedger = ExecutionLedger()
    private(set) var exploration = ExplorationSnapshot()
    private(set) var analysisGeneration = 0
    var flowSelection: FlowFilter?
    private(set) var snapshot = Snapshot()
    private(set) var today = Totals()
    private(set) var scopedToday = Totals()
    private(set) var scopedMonth = Totals()
    private(set) var isCheckingCachedLedger = false
    @ObservationIgnored private var forceIndexRebuild = false
    @ObservationIgnored private var codexQuotaHistory: [QuotaReading] = []
    private(set) var antigravityQuota: AntigravityQuota?
    private(set) var codexQuota: CodexQuota?
    private(set) var chatGPTQuota: CodexQuota?
    private(set) var accountLimits: CodexAccountLimits?
    private(set) var readingAccountLimits = false
    private var accountLimitFailure: (root: String, message: String)?

    private var quotaRoot: String {
        URL(fileURLWithPath: (settings.codexPath as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    var accountLimitError: String? {
        guard settings.codexEnabled, accountLimitFailure?.root == quotaRoot else { return nil }
        return accountLimitFailure?.message
    }

    var currentAccountLimits: CodexAccountLimits? {
        guard settings.codexEnabled, let reading = accountLimits, reading.root == quotaRoot else { return nil }
        // A new local report may come from a different login. Never blend pools across readings.
        if let log = [codexQuota, chatGPTQuota].compactMap({ $0 }).max(by: { $0.observedAt < $1.observedAt }),
           log.observedAt > reading.observedAt,
           (log.accountKey != reading.accountKey || log.observedAt.timeIntervalSince(reading.observedAt) > 900) { return nil }
        return reading
    }

    func refreshAccountLimits() async {
        guard settings.codexEnabled, !readingAccountLimits else { return }
        if demo { return }
        let root = quotaRoot
        readingAccountLimits = true
        accountLimitFailure = nil
        defer { readingAccountLimits = false }
        do {
            let result = try await Task.detached(priority: .userInitiated) { try CodexAccountLimits.read(root: root) }.value
            if settings.codexEnabled && root == quotaRoot { accountLimits = result }
        } catch {
            if settings.codexEnabled && root == quotaRoot {
                accountLimitFailure = (root, (error as? LimitReadError)?.errorDescription ?? "无法启动 Codex 或读取响应")
            }
        }
    }
    @ObservationIgnored private var selectedHomeProvider: HomeProvider
    private(set) var month = MonthBudget()
    private(set) var pulse = Pulse()
    private(set) var lastWeek: [Bucket] = []
    private(set) var sources: [SourceStatus] = []
    private(set) var scanMillis = 0
    private(set) var isRescanning = false
    private(set) var watchedPaths: [String] = []
    private(set) var untracked: [UntrackedQuota] = []
    @ObservationIgnored private var planSamples: [PlanSample] = []
    private(set) var presentVendors: [Vendor] = []
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var lastUpdated: Date?
    private(set) var eventCount = 0
    private(set) var reconciliation = Reconciliation()
    private(set) var plan = PlanStatus()
    private(set) var projectCatalog = ProjectCatalog()
    private(set) var projectJournal: ProjectJournal
    let account = ClaudeAccount()
    /// `revision` once the snapshot it asked for is on screen; charts replay their entrance on this.
    private(set) var appliedRevision = 0
    /// Claude Code's reported tokens priced with our price table, in the display currency.
    private(set) var repricedCost = 0.0
    /// Bumps when the visible data set changes shape (range or filter switch, first load) to replay chart growth.
    private(set) var revision = 0

    @ObservationIgnored private var events: [UsageEvent] = []
    @ObservationIgnored private var costs: [Double?] = []
    @ObservationIgnored private var savings: [Double] = []
    @ObservationIgnored private var costedPricingRevision: Int?
    @ObservationIgnored private var metas: [String: SessionMeta] = [:]
    @ObservationIgnored private var compactions: [Compaction] = []
    @ObservationIgnored private var errors: [ApiError] = []
    @ObservationIgnored private var limitHits: [LimitHit] = []
    @ObservationIgnored private var detectedPlan: ClaudePlan = .api
    @ObservationIgnored private var subscriptionStart: Date?
    /// The billing day in use: the setting, else the subscription start's day, else the 1st.
    var billingDay: Int {
        settings.planBillingDay > 0 ? settings.planBillingDay
            : subscriptionStart.map { Calendar.current.component(.day, from: $0) } ?? 1
    }
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var clockAt = Date.distantPast
    @ObservationIgnored private(set) var cache: [String: FileParse] = [:]
    @ObservationIgnored private var modelOrder: [String: Int] = [:]
    @ObservationIgnored private var modelRank: [String: Int] = [:]
    @ObservationIgnored private var signature = ""
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timerInterval = -1
    @ObservationIgnored private var lastConfig: LoadConfig?
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var reloadPending = false
    @ObservationIgnored private var boostPending = false
    @ObservationIgnored private var scheduledReload: Task<Void, Never>?
    @ObservationIgnored private var reloadPlan = LedgerReloadPlan()
    @ObservationIgnored private var buildGeneration = 0

    @ObservationIgnored private let demo: Bool

    init(settings: AppSettings, demo: Bool = false) {
        self.demo = demo
        self.settings = settings
        projectJournal = ProjectJournal(defaults: settings.defaults)
        selectedHomeProvider = settings.homeProvider
        scope = settings.homeProvider.scope
        settings.onChange = { [weak self] in self?.settingsChanged() }
        startTicker()
        if demo {
            if CommandLine.arguments.contains("--demo-consent") { consent.apply(ConsentLedger.demo()) }
            let fixture = ExplorationDiagnostics.fixture(now: .now, allProviders: true)
            events = CommandLine.arguments.contains("--demo-empty") ? [] : fixture.events
            sources = Client.allCases.map { client in
                let rows = events.filter { $0.client == client }
                var source = SourceStatus(client: client, root: "/demo/" + client.rawValue, enabled: true)
                source.exists = true
                source.events = rows.count
                source.files = Set(rows.map(\.sessionId)).count
                source.today = rows.filter { Calendar.current.isDateInToday($0.date) }.count
                source.latest = rows.last?.date
                return source
            }
            antigravityQuota = AntigravityQuota(observed: .now, buckets: [
                .init(id: "gemini-weekly", fraction: 0.64, amount: nil, reset: Date.now.addingTimeInterval(172_800), disabled: false)
            ])
            metas = fixture.metas
            executionLedger = ExecutionDiagnostics.fixture(events: &events)
            projectCatalog = ProjectCatalog.identify(&events)
            projectCatalog.apply(projectJournal, to: &events)
            compactions = fixture.compactions
            detectedPlan = .pro
            codexQuota = CodexQuota(observedAt: .now, planType: "pro", windows: [
                .init(id: "primary", usedPercent: 36, minutes: 300, resetsAt: .now.addingTimeInterval(7200)),
                .init(id: "secondary", usedPercent: 58, minutes: 10080, resetsAt: .now.addingTimeInterval(260000))])
            eventCount = events.count
            updateModelOrder()
            hasLoaded = true
            codexQuotaHistory = QuotaReading.example(now: .now)
            lastUpdated = .now
            recost()
            Task { await rebuildNow() }
            return
        }
        Task {
            await reload()
            await settings.refreshOnlinePricesIfStale()
            await settings.refreshRateIfStale()
            // The DeepSeek balance is fetched only when its card is shown: reading the key from the Keychain
            // can raise a password prompt (once per build) and must not block launch.
        }
        consent.start()
        scheduleTimer()
        startWatching()
        account.onChange = { [weak self] in self?.rebuild() }
        account.onChatsUpdated = { [weak self] in self?.requestReload() }
        Task { await account.refresh() }
        // Background reloads are throttled; catch up the moment the window comes forward.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.requestReload()
                await self?.settings.refreshOnlinePricesIfStale()
                await self?.account.refresh()
            }
        }
    }

    /// The existing minute clock is independent of the user's optional file-scan interval.
    private func startTicker() {
        ticker = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in
                guard self.hasLoaded else { return }
                await self.advanceClock(to: .now)
                guard !self.demo, !self.isLoading else { return }
                await self.settings.refreshOnlinePricesIfStale()
                await self.account.refresh()
            }
        }
        ticker?.tolerance = 10
    }

    func advanceClock(to now: Date) async {
        let previous = clockAt
        let cal = Calendar.current
        guard hasLoaded, previous != .distantPast, appliedRevision == revision,
              !cal.isDate(previous, equalTo: now, toGranularity: .minute) else { return }
        guard cal.isDate(previous, inSameDayAs: now), now > previous else {
            await rebuildNow(at: now)
            return
        }

        let generation = buildGeneration
        let last = pulse.last, vendor = vendorFilter
        let input = scopedLedger
        let next = await Task.detached(priority: .utility) {
            Self.pulse(events: input.0, costs: input.1, savings: input.2, vendor: vendor,
                       now: now, since: previous, lastKnown: last)
        }.value
        guard generation == buildGeneration, clockAt == previous else { return }
        clockAt = now
        // The popover also uses this update to age the latest request's relative timestamp.
        pulse = next

        // Keep an hourly chart current, including an app that slept through several empty hours.
        if snapshot.unit == .hour, now >= snapshot.interval.start, now < snapshot.interval.end {
            var cursor = snapshot.buckets.last.map { cal.date(byAdding: .hour, value: 1, to: $0.date)! } ?? snapshot.interval.start
            while cursor < now {
                var bucket = Bucket(date: cursor)
                let end = cal.date(byAdding: .hour, value: 1, to: cursor)!
                let (events, costs, savings) = input
                let lower = events.partitioningIndex { $0.date >= cursor }
                let upper = events.partitioningIndex { $0.date >= end }
                for i in lower..<upper where vendor == nil || events[i].vendor == vendor {
                    bucket.add(events[i], cost: costs[i], saved: savings[i], light: false)
                }
                snapshot.buckets.append(bucket)
                cursor = end
            }
        }
        // A connected or estimated subscription can expire between records. Only recalculate its own figures.
        let deadlines = [plan.session?.end, plan.week?.end, plan.officialAt?.addingTimeInterval(3600)]
        let crossedDeadline = deadlines.compactMap { $0 }.contains { $0 > previous && $0 <= now }
        let rollingWeek = plan.active && plan.week?.end == nil && !cal.isDate(previous, equalTo: now, toGranularity: .hour)
        if crossedDeadline || rollingWeek {
            let calculate = planCalculation(at: now)
            let update = await Task.detached(priority: .utility, operation: calculate).value
            guard generation == buildGeneration, clockAt == now else { return }
            plan = update.0
            untracked = update.1
        }
    }

    var menuBarTitle: String {
        guard hasLoaded else { return "—" }
        switch settings.menuBarMode {
        case .tokens: return Fmt.tokens(today.total)
        case .cost: return Fmt.coveredMoney(today, digits: today.cost >= 100 ? 0 : 2)
        case .both: return Fmt.tokens(today.total) + " · " + Fmt.coveredMoney(today, digits: 0)
        case .icon: return ""
        }
    }

    func select(_ range: TimeRange) {
        guard range != self.range else { return }
        self.range = range
        revision += 1
        rebuild()
    }

    func setCustomPeriod(_ period: CustomPeriod) {
        customPeriod = period
        period.save(to: AppPreferences.defaults)
        range = .custom
        revision += 1
        rebuild()
    }

    func comparePeriods(_ first: DateInterval, _ second: DateInterval) async -> PeriodComparison {
        let input = (scopedLedger.events, vendorFilter, settings.priceBook, metas)
        return await Task.detached(priority: .userInitiated) {
            PeriodComparison.build(events: input.0, vendor: input.1, first: first, second: second,
                                   book: input.2, metas: input.3)
        }.value
    }

    func officialImpact(from old: OfficialSchedule, to new: OfficialSchedule, now: Date) async -> OfficialImpact {
        let input = (events, settings.priceBook)
        return await Task.detached(priority: .userInitiated) {
            OfficialImpact.build(events: input.0, old: old, new: new, local: input.1, now: now)
        }.value
    }

    func filter(_ vendor: Vendor?) {
        selectScope(vendor.map(UsageScope.vendor) ?? .all)
    }

    func selectScope(_ next: UsageScope) {
        guard next != scope else { return }
        scope = next
        if boost.enabled { boost.reset(scope: scope) }
        revision += 1
        rebuild()
    }

    private var loadConfig: LoadConfig { settings.loadConfig }

    /// Reads every source again from scratch and asks claude.ai for changed conversations.
    func rescan() async {
        if demo { await rebuildNow(); return }
        guard !isRescanning else { return }
        isRescanning = true
        defer { isRescanning = false }
        forceIndexRebuild = true
        cache = [:]
        signature = ""
        await reload()
        await account.refresh(manual: true)
        await account.syncChats(manual: true)
        await reload()
    }

    private func settingsChanged() {
        if selectedHomeProvider != settings.homeProvider {
            selectedHomeProvider = settings.homeProvider
            scope = selectedHomeProvider.scope
            if boost.enabled { boost.reset(scope: scope) }
            revision += 1
        }
        if demo {
            if costedPricingRevision != settings.pricingRevision { recost() }
            rebuild()
            return
        }
        scheduleTimer()
        if loadConfig != lastConfig && hasLoaded {
            if boost.enabled { boost.reset(scope: nil) }
            startWatching()
            requestReload()
        } else {
            if costedPricingRevision != settings.pricingRevision { recost() }
            rebuild()
        }
    }

    private func startWatching() {
        watchedPaths = loadConfig.watchedPaths
        watcher = DirectoryWatcher(paths: watchedPaths) { [weak self] _ in
            Task { @MainActor in self?.requestReload() }
        }
    }

    /// Fallback polling for folders FSEvents can't see, such as network volumes.
    private func scheduleTimer() {
        let interval = settings.refreshSeconds
        guard interval != timerInterval else { return }
        timerInterval = interval
        timer?.invalidate()
        timer = nil
        guard interval > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.requestReload() }
        }
        timer?.tolerance = Double(interval) * 0.2
    }

    /// A real usage write can advance an already scheduled background scan. Bursts
    /// never postpone an earlier deadline or leave another task waiting behind it.
    func requestReload(boostWrite: Bool = false) {
        if isLoading {
            reloadPending = true
            boostPending = boostPending || boostWrite
            return
        }
        guard let deadline = reloadPlan.request(boostWrite: boostWrite && boost.acceptsRapidUpdates,
                                                active: NSApp?.isActive == true, scanMillis: scanMillis) else { return }
        scheduledReload?.cancel()
        scheduledReload = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled, let self, self.reloadPlan.deadline == deadline else { return }
            self.scheduledReload = nil
            await self.reload()
        }
    }

    func reload() async {
        if demo { await rebuildNow(); return }
        guard !isLoading else { reloadPending = true; return }
        scheduledReload?.cancel()
        scheduledReload = nil
        reloadPlan.started()
        isLoading = true
        defer {
            isLoading = false
            if reloadPending {
                let rapid = boostPending
                reloadPending = false
                boostPending = false
                requestReload(boostWrite: rapid)
            }
        }
        let config = loadConfig
        let configChanged = config != lastConfig
        lastConfig = config
        let started = Date()
        let index = LedgerIndex.standard
        let force = forceIndexRebuild
        forceIndexRebuild = false
        if !hasLoaded, !force, let previousDate = index.previousScan(config: config) {
            let old = await Task.detached(priority: .userInitiated) {
                UsageLoader.load(config: config, cache: [:], index: index, mode: .previous)
            }.value
            if !old.cache.isEmpty, config == loadConfig {
                isCheckingCachedLedger = true
                await applyLoad(old, at: previousDate, configChanged: configChanged)
                StartupTrace.mark("cached")
            }
        }
        let previousCache = cache
        let result = await Task.detached(priority: .utility) {
            UsageLoader.load(config: config, cache: previousCache, index: index, mode: force ? .rebuild : .refresh)
        }.value
        guard config == loadConfig else { reloadPending = true; isCheckingCachedLedger = false; return }
        await applyLoad(result, at: .now, configChanged: configChanged && !isCheckingCachedLedger)
        if config == loadConfig { boost.reconcile(events, scannedFrom: started) }
        isCheckingCachedLedger = false
        scanMillis = Int(Date().timeIntervalSince(started) * 1000)
        StartupTrace.mark("ready")
        if !demo { settings.notifyBudgetIfNeeded(spent: month.spent, monthKey: month.monthKey) }
    }

    func quotaHistory(for provider: HomeProvider, interval: DateInterval) async -> QuotaHistoryData {
        guard let vendor = provider.vendor, provider == .claude || provider == .chatgpt else { return QuotaHistoryData() }
        let history = provider == .chatgpt ? codexQuotaHistory : QuotaReading.claude(planSamples)
        let records = events, loadWeb = !demo && provider == .claude
        return await Task.detached(priority: .userInitiated) {
            let readings = loadWeb ? history + WebQuotaHistory.observations(in: interval) : history
            return QuotaHistoryData.build(readings: readings, events: records, interval: interval, vendor: vendor)
        }.value
    }

    private func applyLoad(_ result: LoadResult, at date: Date, configChanged: Bool) async {
        cache = result.cache
        sources = result.sources
        antigravityQuota = settings.antigravityEnabled ? AntigravityQuota.load(root: settings.antigravityPath) : nil
        lastUpdated = date
        codexQuotaHistory = result.quotaHistory
        planSamples = result.planSamples
        codexQuota = result.codexQuota
        chatGPTQuota = result.chatGPTQuota
        // A folder that didn't exist may have appeared: watch it directly from now on.
        if loadConfig.watchedPaths != watchedPaths { startWatching() }
        // A scan can also be the first clock update after waking the Mac.
        let fingerprint = result.signature + "|\(result.planSamples.last?.date.timeIntervalSince1970 ?? 0)"
            + "|codex:\(result.codexQuota?.fingerprint ?? "")|chatgpt:\(result.chatGPTQuota?.fingerprint ?? "")"
        guard fingerprint != signature || configChanged || !hasLoaded else {
            await advanceClock(to: .now)
            return
        }
        signature = fingerprint

        await installProjectEvents(result.events)
        executionLedger = result.execution
        metas = result.metas
        eventCount = result.events.count
        compactions = result.compactions
        errors = result.errors
        limitHits = result.limitHits
        detectedPlan = result.plan
        subscriptionStart = result.subscriptionStart
        reconciliation = result.reconciliation

        updateModelOrder()

        recost()
        let first = !hasLoaded
        if first { revision += 1 }
        await rebuildNow()
        hasLoaded = true
    }

    private func installProjectEvents(_ raw: [UsageEvent]) async {
        let (identified, catalog) = await Task.detached(priority: .utility) {
            var identified = raw
            let catalog = ProjectCatalog.identify(&identified)
            return (identified, catalog)
        }.value
        events = identified
        projectCatalog = catalog
        projectCatalog.apply(projectJournal, to: &events)
    }

    func mergeProject(_ source: LocalProject, into target: LocalProject) {
        projectJournal.merge(source, into: target)
        applyProjectJournal()
    }

    func undoProjectMerge(_ sourceID: String) {
        projectJournal.merges.removeAll { $0.source.id == sourceID }
        applyProjectJournal()
    }

    private func applyProjectJournal() {
        projectJournal.save(to: settings.defaults)
        projectCatalog.apply(projectJournal, to: &events)
        boost.reconcile(events, scannedFrom: .distantPast)
        flowSelection = nil
        revision += 1
        rebuild()
    }

    func addMilestone(projectID: String, date: Date, title: String) {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        projectJournal.milestones.append(ProjectMilestone(id: UUID().uuidString, projectID: projectID,
                                        date: date, title: String(text.prefix(160)), origin: .manual))
        projectJournal.save(to: settings.defaults)
    }

    func deleteMilestone(_ id: String) {
        projectJournal.milestones.removeAll { $0.id == id && $0.origin == .manual }
        projectJournal.save(to: settings.defaults)
    }

    func projectDays(_ interval: DateInterval, projectID: String? = nil) async -> ProjectDays {
        let input = (scopedLedger.events, projectCatalog, vendorFilter)
        let worker = Task.detached(priority: .userInitiated) {
            ProjectDays.build(sortedEvents: input.0, catalog: input.1, interval: interval, vendor: input.2, projectID: projectID)
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    private func updateModelOrder() {
        var allTime: [String: Int] = [:]
        var vendorHints: [String: Vendor] = [:]
        var vendors = Set<Vendor>()
        for event in events {
            allTime[event.model, default: 0] += event.total
            if vendorHints[event.model] == nil { vendorHints[event.model] = event.vendor }
            vendors.insert(event.vendor)
        }
        let ranked = allTime.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.map(\.key)
        // Each vendor's top model wears the vendor colour; other models take the slots vendors don't use.
        let vendorSlot: [Vendor: Int] = [.deepseek: 0, .anthropic: 1, .openai: 2, .google: 3, .other: 6]
        var freeSlots = [4, 5, 7]
        var taken = Set<Vendor>()
        var order: [String: Int] = [:]
        for model in ranked {
            let v = Vendor.detect(model: model, hint: vendorHints[model])
            if taken.insert(v).inserted {
                order[model] = vendorSlot[v]
            } else {
                order[model] = freeSlots.isEmpty ? 99 : freeSlots.removeFirst()
            }
        }
        modelOrder = order
        modelRank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1, $0) })
        presentVendors = Vendor.allCases.filter(vendors.contains)
    }

    /// Turns percentages read off Claude's usage page into limit sizes, from the current windows' usage.
    func calibrate(sessionPercent: Double?, weekPercent: Double?) {
        let book = settings.priceBook
        func usd(_ display: Double) -> Double { book.display == .usd ? display : display / max(book.usdToCny, 0.0001) }
        if let p = sessionPercent, p > 0, let w = plan.session { settings.planCapSessionUSD = usd(w.cost) / (p / 100) }
        if let p = weekPercent, p > 0, let w = plan.week { settings.planCapWeekUSD = usd(w.cost) / (p / 100) }
        settings.planCalibratedAt = .now
    }

    func clearCalibration() {
        settings.planCapSessionUSD = 0
        settings.planCapWeekUSD = 0
        settings.planCalibratedAt = nil
    }

    private func recost() {
        let book = settings.priceBook
        costedPricingRevision = settings.pricingRevision
        costs = events.map { book.cost($0) }
        savings = events.map { book.savings($0) }
        var slice: LedgerSlice = ([], [], [])
        for i in events.indices where events[i].client == .antigravity {
            slice.events.append(events[i])
            slice.costs.append(costs[i])
            slice.savings.append(savings[i])
        }
        antigravityLedger = slice
        // Price Claude Code's own token totals with our table; cache writes split by TTL as logged for that model.
        var oneHourShare: [String: Double] = [:]
        var writes: [String: (all: Int, hour: Int)] = [:]
        for e in events where e.client == .claudeCode && e.cacheWrite > 0 {
            writes[e.model, default: (0, 0)].all += e.cacheWrite
            writes[e.model, default: (0, 0)].hour += e.write1h
        }
        for (m, w) in writes { oneHourShare[m] = Double(w.hour) / Double(max(1, w.all)) }
        repricedCost = reconciliation.models.reduce(0) { sum, item in
            let (model, t) = item
            let hour = Int(Double(t.tokens[3]) * (oneHourShare[model] ?? 1))
            var e = UsageEvent(date: .now, sessionId: "", project: "", model: model, vendor: .anthropic, client: .claudeCode,
                               input: t.tokens[0], output: t.tokens[1], write5m: t.tokens[3] - hour, write1h: hour,
                               cacheRead: t.tokens[2], fast: false)
            e.searches = t.searches
            return sum + (book.cost(e) ?? book.convert(t.reportedUSD, from: .usd))
        }
    }

    private func planCalculation(at now: Date) -> @Sendable () -> (PlanStatus, [UntrackedQuota]) {
        let events = events, costs = costs, book = settings.priceBook
        let detected = settings.planOverride == .auto
        let selected = detected ? detectedPlan : settings.planOverride
        let caps = PlanCaps(sessionUSD: settings.planCapSessionUSD, weekUSD: settings.planCapWeekUSD,
                            at: settings.planCalibratedAt)
        let hits = limitHits, samples = planSamples, day = billingDay, price = settings.planPriceUSD
        let official = Self.officialUsage(account.usage, samples: samples, now: now)
        return {
            let plan = Self.planStatus(events: events, costs: costs, hits: hits, plan: selected, detected: detected,
                                       priceUSD: price, caps: caps, billingDay: day, official: official, book: book, now: now)
            let perPoint: Double? = plan.week.flatMap { w in
                guard w.source == .official, let share = w.share, share > 0 else { return nil }
                return w.cost / (share * 100)
            }
            let untracked = UsageStore.untrackedQuota(samples: samples, events: events, costs: costs,
                                                      costPerPoint: perPoint, now: now)
            return (plan, untracked)
        }
    }

    private func rebuild() {
        Task { await rebuildNow() }
    }

    /// Aggregates off the main thread; only the newest build is applied.
    private func rebuildNow(at now: Date = .now) async {
        buildGeneration += 1
        let generation = buildGeneration
        let wanted = revision
        let boostStart = boost.started
        let global = (events, costs, savings)
        let scoped = scopedLedger, client = scope.client
        let input = (scoped.events, scoped.costs, scoped.savings, metas, range, vendorFilter, modelOrder, modelRank, settings.priceBook)
        let period = customPeriod
        let extras = client == nil ? (compactions, errors) : ([], [])
        let calculatePlan = planCalculation(at: now)
        let ledger = client == nil ? executionLedger : ExecutionLedger()
        let output = await Task.detached(priority: .userInitiated) { () -> BuildOutput in
            let (events, costs, savings, metas, range, vendor, order, rank, book) = input
            var snap = UsageStore.build(events: events, costs: costs, savings: savings, metas: metas, range: range,
                                        vendor: vendor, now: now, modelOrder: order, modelRank: rank, book: book, custom: period, boostStart: boostStart)
            snap.client = client
            UsageStore.annotate(&snap, events: events, costs: costs, compactions: extras.0, errors: extras.1,
                                metas: metas, vendor: vendor)
            snap.calendar = UsageStore.calendar(events: events, costs: costs, vendor: vendor, now: now)
            let week = UsageStore.build(events: global.0, costs: global.1, savings: global.2, metas: [:], range: .week,
                                        vendor: nil, now: now, modelOrder: order, modelRank: rank, book: book,
                                        light: true)
            let (plan, untracked) = calculatePlan()
            let scopedToday = range == .today ? snap.totals : UsageStore.build(events: events, costs: costs, savings: savings, metas: [:],
                                               range: .today, vendor: vendor, now: now, modelOrder: order, book: book, light: true).totals
            let scopedMonth = range == .month ? snap.totals : UsageStore.build(events: events, costs: costs, savings: savings,
                                               metas: [:], range: .month, vendor: vendor, now: now, modelOrder: order, book: book, light: true).totals
            return BuildOutput(execution: ExecutionSnapshot.build(ledger: ledger, events: events, costs: costs, interval: snap.interval, vendor: vendor), exploration: ExplorationSnapshot.build(events: events, costs: costs, metas: metas,
                                interval: snap.interval, vendor: vendor, book: book, now: now, client: client), snapshot: snap, week: week.buckets, today: week.buckets.last?.totals ?? Totals(),
                               month: UsageStore.budget(events: global.0, costs: global.1, now: now),
                               pulse: UsageStore.pulse(events: events, costs: costs, savings: savings,
                                                       vendor: vendor, now: now),
                               scopedToday: scopedToday, scopedMonth: scopedMonth,
                               plan: plan, untracked: untracked)
        }.value
        guard generation == buildGeneration else { return }
        // Each view animates its changed readout. Tables receive a single data update.
        self.execution = output.execution
        self.exploration = output.exploration
        if self.demo { self.exploration.weekly.scope += " · 合成演示" }
        self.analysisGeneration += 1
        self.snapshot = output.snapshot
        if !boost.outstanding.isEmpty { boost.updateProjection(over: output.snapshot) }
        self.lastWeek = output.week
        self.today = output.today
        self.scopedToday = output.scopedToday
        self.scopedMonth = output.scopedMonth
        self.month = output.month
        self.pulse = output.pulse
        self.plan = output.plan
        self.untracked = output.untracked
        self.clockAt = now
        self.appliedRevision = wanted
    }

    /// Scope an immutable snapshot off the UI thread; callers discard cancelled results.
    func executionSnapshot(for sessionID: String, fullSession: Bool = false) async -> ExecutionSnapshot {
        if fullSession {
            let input = (scope.client == nil ? executionLedger : ExecutionLedger(), scopedLedger.events, scopedLedger.costs, vendorFilter)
            return await Task.detached(priority: .userInitiated) {
                ExecutionSnapshot.build(ledger: input.0, events: input.1, costs: input.2,
                    interval: DateInterval(start: .distantPast, end: .distantFuture), vendor: input.3).scoped(to: sessionID)
            }.value
        }
        let snapshot = execution
        return await Task.detached(priority: .userInitiated) { snapshot.scoped(to: sessionID) }.value
    }

    func timeline(for sessionID: String, fullSession: Bool) async -> SessionTimeline {
        let input = (scopedLedger.events, scopedLedger.costs, metas, scope.client == nil ? compactions : [], fullSession ? nil : snapshot.interval, vendorFilter, settings.priceBook)
        return await Task.detached(priority: .userInitiated) {
            SessionTimeline.build(events: input.0, costs: input.1, metas: input.2, compactions: input.3,
                                  sessionID: sessionID, interval: input.4, vendor: input.5, book: input.6)
        }.value
    }

    func replay(on day: Date) async -> DayReplay {
        let input = (scopedLedger.events, scope.client == nil ? executionLedger : ExecutionLedger(), scope.client == nil ? compactions : [], vendorFilter)
        return await Task.detached(priority: .userInitiated) {
            DayReplay.build(day: day, events: input.0, ledger: input.1, compactions: input.2, vendor: input.3)
        }.value
    }

    func filePath(for sessionId: String) -> String? { metas[sessionId]?.file }

    func sessionTitle(_ id: String) -> String {
        let meta = metas[id]
        return meta?.title ?? meta?.firstPrompt ?? "未命名会话"
    }

    // MARK: Export

    nonisolated static func csvSessions(_ rows: [SessionRow], currency: Currency) -> String {
        var lines = ["会话,项目,分支,工具,厂商,模型,开始,结束,请求,新输入,缓存写入,缓存读取,输出,总 Token,平均上下文,已计费用(\(currency.rawValue)),已计价记录数,缺价记录数"]
        let df = ISO8601DateFormatter()
        for s in rows {
            let t = s.totals
            let cells: [String] = [s.title, s.project, s.branch ?? "", s.client.rawValue, s.vendor.label,
                                   s.models.joined(separator: " / "), df.string(from: s.start), df.string(from: s.end),
                                   "\(t.requests)", "\(t.input)", "\(t.cacheWrite)", "\(t.cacheRead)", "\(t.output)",
                                   "\(t.total)", "\(t.avgPrompt)", t.amount.entirelyUnpriced ? "" : String(format: "%.4f", t.cost),
                                   String(t.pricedRecords), String(t.unpriced)]
            lines.append(cells.map(Self.csvCell).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    nonisolated static func csvDaily(_ buckets: [Bucket], unit: Calendar.Component, currency: Currency) -> String {
        var lines = ["日期,请求,新输入,缓存写入,缓存读取,输出,总 Token,已计费用(\(currency.rawValue)),已计价记录数,缺价记录数"]
        let df = DateFormatter()
        df.dateFormat = unit == .hour ? "yyyy-MM-dd HH:00" : "yyyy-MM-dd"
        for b in buckets {
            let t = b.totals
            lines.append([df.string(from: b.date), "\(t.requests)", "\(t.input)", "\(t.cacheWrite)", "\(t.cacheRead)",
                          "\(t.output)", "\(t.total)", t.amount.entirelyUnpriced ? "" : String(format: "%.4f", t.cost),
                          String(t.pricedRecords), String(t.unpriced)].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    func csvRequests() -> String {
        Self.requestCSV(events: scopedLedger.events, costs: scopedLedger.costs, interval: snapshot.interval,
                        vendor: vendorFilter, currency: settings.currency)
    }

    /// Export the complete global range without materializing a second array of feed rows.
    nonisolated static func requestCSV(events: [UsageEvent], costs: [Double?], interval: DateInterval,
                                       vendor: Vendor?, currency: Currency) -> String {
        let rows = events.indices.reversed().lazy.compactMap { i -> FeedItem? in
            let e = events[i]
            guard e.date >= interval.start, e.date < interval.end, vendor == nil || e.vendor == vendor else { return nil }
            return feedItem(e, index: i, cost: costs[i], saved: 0)
        }
        return requestCSV(rows: rows, currency: currency)
    }

    nonisolated static func requestCSV<Rows: Sequence>(rows: Rows, currency: Currency) -> String where Rows.Element == FeedItem {
        var lines = ["时间,类型,工具,厂商,模型,会话,项目,分支,上下文,新输入,缓存读取,缓存写入,输出,思考,联网,耗时(ms),费用(\(currency.rawValue))"]
        let df = ISO8601DateFormatter()
        for r in rows {
            let cells: [String] = [df.string(from: r.date), r.kind.rawValue, r.client.rawValue, r.vendor.label, r.model,
                                   r.sessionId, r.project, r.branch ?? "", "\(r.prompt)", "\(r.input)", "\(r.cacheRead)",
                                   "\(r.cacheWrite)", "\(r.output)", "\(r.thinking)", "\(r.webCalls)",
                                   r.latencyMs.map(String.init) ?? "", r.cost.map { String(format: "%.5f", $0) } ?? ""]
            lines.append(cells.map(Self.csvCell).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    nonisolated private static func csvCell(_ s: String) -> String {
        s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    // MARK: Aggregation

    nonisolated static func pulse(events: [UsageEvent], costs: [Double?], savings: [Double], vendor: Vendor?,
                                  now: Date, since previous: Date = .distantPast, lastKnown: FeedItem? = nil) -> Pulse {
        var p = Pulse()
        let hourAgo = now.addingTimeInterval(-3600), quarterAgo = now.addingTimeInterval(-900)
        let start = events.partitioningIndex { $0.date >= hourAgo }
        let end = events.partitioningIndex { $0.date > now }
        for i in (start..<end).reversed() {
            let e = events[i]
            guard vendor == nil || e.vendor == vendor else { continue }
            if e.kind == .request {
                p.requestsLastHour += 1
                if p.last == nil { p.last = feedItem(e, index: i, cost: costs[i], saved: savings[i]) }
            }
            let minute = min(59, Int(now.timeIntervalSince(e.date) / 60))
            p.perMinute[59 - minute] += e.total
            if e.date >= quarterAgo { p.tokensLast15 += e.total }
        }
        if p.last == nil {
            p.last = lastKnown
            // Only the initial build, or new timestamps crossed during a long sleep, can need older rows.
            if previous < hourAgo {
                let lower = events.partitioningIndex { $0.date > previous }
                if let i = (lower..<start).last(where: { i in
                    events[i].kind == .request && (vendor == nil || events[i].vendor == vendor)
                }) {
                    p.last = feedItem(events[i], index: i, cost: costs[i], saved: savings[i])
                }
            }
        }
        return p
    }

    nonisolated static func feedItem(_ e: UsageEvent, index: Int, cost: Double?, saved: Double) -> FeedItem {
        feedItem(e, id: e.ledgerID(at: index), cost: cost, saved: saved)
    }

    nonisolated static func feedItem(_ e: UsageEvent, id: String, cost: Double?, saved: Double) -> FeedItem {
        return FeedItem(id: id, date: e.date, client: e.client, vendor: e.vendor, model: Pricing.displayName(e.model),
                 project: e.project, branch: e.branch, sessionId: e.sessionId, prompt: e.promptSize,
                 input: e.input, cacheRead: e.cacheRead, cacheWrite: e.cacheWrite, output: e.output,
                 cost: cost, saved: saved, kind: e.kind, thinking: e.thinking, webCalls: e.webCalls,
                 latencyMs: e.latencyMs, event: e)
    }

    /// Five-hour session and weekly windows for Claude Code traffic on the subscription.
    nonisolated static func planStatus(events: [UsageEvent], costs: [Double?], hits: [LimitHit], plan: ClaudePlan,
                                       detected: Bool, priceUSD: Double, caps: PlanCaps = PlanCaps(),
                                       billingDay: Int = 1, official: OfficialUsage? = nil,
                                       book: PriceBook, now: Date) -> PlanStatus {
        var status = PlanStatus(plan: plan, detected: detected)
        guard plan != .api, plan != .auto else { return status }
        status.monthlyPrice = book.convert(priceUSD > 0 ? priceUSD : plan.monthlyUSD, from: .usd)
        status.lastHit = hits.last
        status.hits = hits.count
        // DeepSeek routed through Claude Code (CC Switch) is not on the plan.
        let onPlan = events.indices.filter { events[$0].client == .claudeCode && events[$0].vendor == .anthropic }
        func usage(from: Date, to: Date) -> (Double, Int, Int) {
            var cost = 0.0, tokens = 0, requests = 0
            for i in onPlan where events[i].date >= from && events[i].date <= to {
                cost += costs[i] ?? 0
                tokens += events[i].total
                if !events[i].kind.isHidden { requests += 1 }
            }
            return (cost, tokens, requests)
        }
        status.period = ClaudePlan.billingPeriod(day: billingDay, now: now)
        status.periodValue = usage(from: status.period.start, to: now).0

        // 5-hour window: opens with the first message after the previous one closed, aligned to the hour.
        let hour: TimeInterval = 3600
        var start: Date?
        for i in onPlan where !events[i].kind.isHidden {
            if let s = start, events[i].date < s.addingTimeInterval(5 * hour) { continue }
            // A window opened by a message at 10:32 reset at 15:30, so it starts at the half hour below the message.
            start = Date(timeIntervalSince1970: (events[i].date.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
        }
        if let hit = hits.last(where: { $0.type == "five_hour" }), hit.resetsAt > now {
            start = hit.resetsAt.addingTimeInterval(-5 * hour)
        }
        if let s = start, now < s.addingTimeInterval(5 * hour) {
            let u = usage(from: s, to: now)
            var w = PlanWindow(start: s, end: s.addingTimeInterval(5 * hour), cost: u.0, tokens: u.1, requests: u.2)
            let hit = hits.last(where: { $0.type == "five_hour" })
            if let hit, hit.resetsAt > now {
                w.share = 1
                w.source = .hit
            } else if caps.sessionUSD > 0, hit == nil || (caps.at ?? .distantPast) > hit!.date {
                w.share = u.0 / book.convert(caps.sessionUSD, from: .usd)
                w.source = .manual
            } else if let hit {
                let cap = usage(from: hit.resetsAt.addingTimeInterval(-5 * hour), to: hit.date).0
                if cap > 0 { w.share = u.0 / cap; w.source = .hit }
            }
            status.session = w
        }

        // Weekly window: a hit tells us when the week resets; it repeats every 7 days from there.
        let week: TimeInterval = 7 * 24 * hour
        if let hit = hits.last(where: { $0.isWeekly }) {
            var reset = hit.resetsAt
            while reset <= now { reset = reset.addingTimeInterval(week) }
            let s = reset.addingTimeInterval(-week)
            let u = usage(from: s, to: now)
            var w = PlanWindow(start: s, end: reset, cost: u.0, tokens: u.1, requests: u.2)
            if hit.resetsAt > now {
                w.share = 1
                w.source = .hit
            } else if caps.weekUSD > 0, (caps.at ?? .distantPast) > hit.date {
                w.share = u.0 / book.convert(caps.weekUSD, from: .usd)
                w.source = .manual
            } else {
                let cap = usage(from: hit.resetsAt.addingTimeInterval(-week), to: hit.date).0
                if cap > 0 { w.share = u.0 / cap; w.source = .hit }
            }
            status.week = w
            status.weekResetKnown = true
        } else {
            let s = now.addingTimeInterval(-week)
            let u = usage(from: s, to: now)
            var w = PlanWindow(start: s, end: nil, cost: u.0, tokens: u.1, requests: u.2)
            if caps.weekUSD > 0 {
                w.share = u.0 / book.convert(caps.weekUSD, from: .usd)
                w.source = .manual
            }
            status.week = w
        }

        // Official numbers, when connected, replace the estimates: they also cover claude.ai chat and the apps.
        if let o = official, now.timeIntervalSince(o.fetchedAt) < 3600 {
            func apply(_ window: OfficialUsage.Window, length: TimeInterval, estimate: PlanWindow?) -> PlanWindow? {
                guard let end = window.resetsAt ?? (o.fromDesktop ? estimate?.end : nil), end > now else { return nil }
                let s = end.addingTimeInterval(-length)
                let u = usage(from: s, to: now)
                var w = PlanWindow(start: s, end: end, cost: u.0, tokens: u.1, requests: u.2)
                w.share = window.percent / 100
                w.source = .official
                return w
            }
            status.officialAt = o.fetchedAt
            status.officialFromDesktop = o.fromDesktop
            if let f = o.fiveHour {
                status.session = apply(f, length: 5 * hour, estimate: status.session) ?? (o.fromDesktop ? status.session : nil)
            }
            if let d = o.sevenDay {
                if let w = apply(d, length: week, estimate: status.week) {
                    status.week = w
                    status.weekResetKnown = true
                } else if !o.fromDesktop {
                    status.week = nil
                    status.weekResetKnown = false
                }
            }
            status.opusWeek = o.sevenDayOpus.map { $0.percent / 100 }
            status.sonnetWeek = o.sevenDaySonnet.map { $0.percent / 100 }
        }
        return status
    }

    /// claude.ai's numbers when connected and fresh; otherwise the latest reading the desktop app saved.
    static func officialUsage(_ web: OfficialUsage?, samples: [PlanSample], now: Date = .now) -> OfficialUsage? {
        if let web, now.timeIntervalSince(web.fetchedAt) < 3600 { return web }
        guard let last = samples.last, now.timeIntervalSince(last.date) < 2 * 3600 else { return web }
        func window(_ percent: Double?) -> OfficialUsage.Window? { percent.map { .init(percent: $0, resetsAt: nil) } }
        return OfficialUsage(fiveHour: window(last.fiveHour), sevenDay: window(last.sevenDay), sevenDayOpus: nil,
                             sevenDaySonnet: nil, fetchedAt: last.date, fromDesktop: true)
    }

    /// Rises in the official weekly meter over the last two weeks that the records here can't explain.
    nonisolated static func untrackedQuota(samples: [PlanSample], events: [UsageEvent], costs: [Double?],
                                           costPerPoint: Double?, now: Date) -> [UntrackedQuota] {
        guard samples.count >= 2 else { return [] }
        let cutoff = now.addingTimeInterval(-14 * 86400)
        var out: [UntrackedQuota] = []
        for index in samples.indices.dropFirst().reversed() {
            let a = samples[index - 1], b = samples[index]
            guard b.date >= cutoff, a.accountKey == b.accountKey,
                  let x = a.sevenDay, let y = b.sevenDay, y - x >= 1 else { continue }
            // UsageLoader orders events by date. The meter trails requests, so count (a − 10 min, b].
            let from = a.date.addingTimeInterval(-600)
            let lower = events.partitioningIndex { $0.date > from }
            let upper = events.partitioningIndex { $0.date > b.date }
            var requests = 0, cost = 0.0
            for i in min(lower, upper)..<upper {
                let e = events[i]
                guard e.vendor == .anthropic, e.client == .claudeCode || e.client == .chat else { continue }
                cost += costs[i] ?? 0
                if !e.kind.isHidden { requests += 1 }
            }
            let rise = y - x
            let explained: Double
            if let costPerPoint, costPerPoint > 0 {
                explained = min(rise, cost / costPerPoint)
            } else {
                explained = requests > 0 ? rise : 0
            }
            if rise - explained >= 1.5, requests == 0 || explained < rise * 0.5 {
                out.append(UntrackedQuota(from: a.date, to: b.date, rise: rise, explained: explained))
                if out.count == 6 { break }
            }
        }
        return out
    }

    /// Daily totals for the last 52 weeks, starting on a Monday so the grid columns are whole weeks.
    nonisolated static func calendar(events: [UsageEvent], costs: [Double?], vendor: Vendor?, now: Date) -> [DayCell] {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        let today = cal.startOfDay(for: now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)!.start
        let start = cal.date(byAdding: .weekOfYear, value: -51, to: weekStart)!
        let count = cal.dateComponents([.day], from: start, to: today).day! + 1
        var days = (0..<count).map { DayCell(date: cal.date(byAdding: .day, value: $0, to: start)!) }
        let lo = events.partitioningIndex { $0.date >= start }
        for i in lo..<events.count {
            let e = events[i]
            guard vendor == nil || e.vendor == vendor,
                  let d = cal.dateComponents([.day], from: start, to: e.date).day, d >= 0, d < count else { continue }
            days[d].tokens += e.total
            if !e.kind.isHidden { days[d].requests += 1 }
            days[d].cost += costs[i] ?? 0
        }
        return days
    }

    /// Compaction rows and API errors for the snapshot's range.
    nonisolated static func annotate(_ s: inout Snapshot, events: [UsageEvent], costs: [Double?],
                                     compactions: [Compaction], errors: [ApiError],
                                     metas: [String: SessionMeta], vendor: Vendor?) {
        let interval = s.interval
        let meta = Dictionary(compactions.map { (CompactionKey(session: $0.sessionId, date: $0.date), $0) }, uniquingKeysWith: { a, _ in a })
        var rows: [CompactionKey: CompactionRow] = [:]
        for (i, e) in events.enumerated() where (e.kind == .compaction || e.kind == .compactionEstimate)
            && e.date >= interval.start && e.date < interval.end && (vendor == nil || e.vendor == vendor) {
            let key = CompactionKey(session: e.sessionId, date: e.date)
            let c = meta[key]
            let prev = rows[key]
            let title = metas[e.sessionId]?.title ?? metas[e.sessionId]?.firstPrompt ?? "未命名会话"
            rows[key] = CompactionRow(id: "\(e.sessionId)|\(e.date.timeIntervalSince1970)", date: e.date, sessionId: e.sessionId,
                                         title: title, project: e.project, trigger: c?.trigger ?? "auto",
                                         preTokens: c?.preTokens ?? 0, postTokens: c?.postTokens ?? 0,
                                         durationMs: c?.durationMs ?? 0, tokens: (prev?.tokens ?? 0) + e.total,
                                         cost: (prev?.cost ?? 0) + (costs[i] ?? 0),
                                         estimated: (prev?.estimated ?? false) || e.kind == .compactionEstimate)
        }
        s.compactions = rows.values.sorted { $0.date > $1.date }

        guard vendor == nil || vendor == .anthropic else { return }
        let inRange = errors.filter { $0.date >= interval.start && $0.date < interval.end }
        s.errorCount = inRange.count
        s.errorKinds = Dictionary(grouping: inRange, by: \.category).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
    }

    nonisolated static func budget(events: [UsageEvent], costs: [Double?], now: Date) -> MonthBudget {
        let cal = Calendar.current
        let monthInterval = cal.dateInterval(of: .month, for: now)!
        var b = MonthBudget()
        b.daysInMonth = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        b.daysElapsed = cal.component(.day, from: now)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        b.monthKey = f.string(from: now)

        var perDay = [PricedAmount](repeating: PricedAmount(), count: b.daysInMonth)
        for (i, e) in events.enumerated() where e.date >= monthInterval.start && e.date <= now {
            perDay[cal.component(.day, from: e.date) - 1].add(costs.indices.contains(i) ? costs[i] : nil)
        }
        for day in 0..<b.daysElapsed {
            b.amount.merge(perDay[day])
            b.points.append(BudgetPoint(date: cal.date(byAdding: .day, value: day, to: monthInterval.start)!, amount: b.amount))
        }
        // Pace on the elapsed fraction of the month, including today's partial day.
        let elapsed = max(now.timeIntervalSince(monthInterval.start), 3600) / monthInterval.duration
        b.forecast = b.amount.unpriced == 0 ? b.spent / elapsed : nil
        return b
    }

    /// `light` skips the per-row tables (used for the menu-bar week).
    nonisolated static func build(events: [UsageEvent], costs: [Double?], savings: [Double],
                                  metas: [String: SessionMeta], range: TimeRange, vendor: Vendor?, now: Date,
                                  modelOrder: [String: Int], modelRank: [String: Int] = [:], book: PriceBook,
                                  light: Bool = false, custom: CustomPeriod = .recent(14), boostStart: Date? = nil) -> Snapshot {
        let cal = Calendar.current
        var s = Snapshot()
        s.vendor = vendor
        s.range = range
        s.interval = range.interval(now: now, earliest: events.first?.date, calendar: cal, custom: custom)
        s.rangeTitle = range == .custom ? custom.label : range.longLabel
        let singleCustomDay = range == .custom && cal.isDate(s.interval.start, inSameDayAs: s.interval.end.addingTimeInterval(-1))
        s.unit = range == .today || singleCustomDay ? .hour : .day

        // Events are sorted, so a range is a contiguous slice.
        let lo = events.partitioningIndex { $0.date >= s.interval.start }
        let hi = events.partitioningIndex { $0.date >= s.interval.end }

        if range != .all && !light {
            let elapsed = max(0, min(s.interval.end, now).timeIntervalSince(s.interval.start))
            let prevStart = s.interval.start.addingTimeInterval(-elapsed)
            let plo = events.partitioningIndex { $0.date >= prevStart }
            var p = Totals()
            for i in plo..<lo where vendor == nil || events[i].vendor == vendor {
                p.add(events[i], cost: costs[i], saved: savings[i])
            }
            s.previous = p
        }

        var bucketIndex: [Date: Int] = [:]
        var cursor = s.interval.start
        let lastBucket = s.unit == .hour ? min(s.interval.end, now) : s.interval.end
        while cursor < lastBucket {
            bucketIndex[cursor] = s.buckets.count
            s.buckets.append(Bucket(date: cursor))
            cursor = cal.date(byAdding: s.unit, value: 1, to: cursor)!
        }

        if !light { s.heat = (0..<7).flatMap { d in (0..<48).map { HeatCell(weekday: d, slot: $0) } } }
        var bins = light ? [] : [ContextBin(label: "<32K", upper: 32_000), ContextBin(label: "32–64K", upper: 64_000),
                    ContextBin(label: "64–128K", upper: 128_000), ContextBin(label: "128–256K", upper: 256_000),
                    ContextBin(label: "256–512K", upper: 512_000), ContextBin(label: "≥512K", upper: .max)]
        var prompts: [Int] = []

        var byModel: [String: Totals] = [:]
        var byVendor: [Vendor: Totals] = [:]
        var byProject: [String: (Totals, Set<String>, Date, Set<Vendor>, Set<String>)] = [:]
        var bySession: [String: (Totals, Date, Date, String, Set<String>, Client, Vendor, String?)] = [:]
        var days = Set<Date>()
        var activeTime: [String: Double] = [:]
        var lastSeen: [String: Date] = [:]

        for i in lo..<hi {
            let e = events[i]
            guard vendor == nil || e.vendor == vendor else { continue }
            let c = costs[i], sv = savings[i]
            s.totals.add(e, cost: c, saved: sv)
            if let boostStart, e.date >= boostStart, e.kind == .request, !e.recordID.isEmpty {
                s.boostBasis[e.recordID] = BoostBasis(tokens: e.total, cost: c)
            }

            let key = cal.dateInterval(of: s.unit, for: e.date)!.start
            if let b = bucketIndex[key] { s.buckets[b].add(e, cost: c, saved: sv, light: light) }
            if light { continue }

            days.insert(s.unit == .day ? key : cal.startOfDay(for: e.date))
            let parts = cal.dateComponents([.weekday, .hour, .minute], from: e.date)
            let weekday = ((parts.weekday ?? 1) + 5) % 7
            let cell = weekday * 48 + (parts.hour ?? 0) * 2 + ((parts.minute ?? 0) >= 30 ? 1 : 0)
            s.heat[cell].tokens += e.total
            s.heat[cell].requests += 1
            s.heat[cell].cost += c ?? 0

            if !e.kind.isHidden {
                prompts.append(e.promptSize)
                if let bin = bins.firstIndex(where: { e.promptSize < $0.upper }) { bins[bin].count += 1 }
            }

            byModel[e.model, default: Totals()].add(e, cost: c, saved: sv)
            byVendor[e.vendor, default: Totals()].add(e, cost: c, saved: sv)

            var p = byProject[e.project] ?? (Totals(), [], e.date, [], [])
            p.0.add(e, cost: c, saved: sv); p.1.insert(e.sessionId); p.2 = max(p.2, e.date); p.3.insert(e.vendor)
            if let br = e.branch { p.4.insert(br) }
            byProject[e.project] = p

            var ss = bySession[e.sessionId] ?? (Totals(), e.date, e.date, e.project, [], e.client, e.vendor, e.branch)
            ss.0.add(e, cost: c, saved: sv); ss.1 = min(ss.1, e.date); ss.2 = max(ss.2, e.date); ss.4.insert(e.model)
            if let br = e.branch { ss.7 = br }
            // Sessions move between folders; show where the latest work happened.
            if e.kind == .request { ss.3 = e.project }
            bySession[e.sessionId] = ss
            let burst = Double(e.latencyMs ?? 0) / 1000
            if let previous = lastSeen[e.sessionId], e.date.timeIntervalSince(previous) < 1800 {
                activeTime[e.sessionId, default: 0] += e.date.timeIntervalSince(previous)
            } else {
                activeTime[e.sessionId, default: 0] += burst
            }
            lastSeen[e.sessionId] = e.date

        }
        if light { return s }

        s.activeDays = days.count
        s.contextBins = bins
        if !prompts.isEmpty {
            prompts.sort()
            s.p50Prompt = prompts[prompts.count / 2]
            s.p95Prompt = prompts[min(prompts.count - 1, Int(Double(prompts.count) * 0.95))]
        }
        // Only the dashboard preview needs eager rows. Search, exports and charts use the full ledger.
        for i in (lo..<hi).reversed() where vendor == nil || events[i].vendor == vendor {
            s.feed.append(feedItem(events[i], index: i, cost: costs[i], saved: savings[i]))
            if s.feed.count == 9 { break }
        }

        s.models = byModel.map { model, totals in
            let rule = book.rule(for: model)
            return ModelRow(model: model, name: Pricing.displayName(model),
                            vendor: Vendor.detect(model: model, hint: rule?.vendor),
                            colorIndex: modelOrder[model] ?? 99, totals: totals,
                            priceNote: rule.flatMap { $0.note.isEmpty ? nil : $0.note })
        }
        .sorted { $0.totals.total > $1.totals.total }

        s.vendors = Vendor.allCases.compactMap { v in byVendor[v].map { VendorRow(vendor: v, totals: $0) } }

        s.projects = byProject.map {
            ProjectRow(name: $0.key, totals: $0.value.0, sessions: $0.value.1.count, lastActive: $0.value.2,
                       vendors: Vendor.allCases.filter($0.value.3.contains), branches: $0.value.4.sorted())
        }
        .sorted { $0.totals.total > $1.totals.total }

        s.sessions = bySession.map { sid, v in
            let meta = metas[sid]
            let named = meta?.title.flatMap { $0 == "New session" ? nil : $0 }
            let title = named ?? meta?.firstPrompt ?? (v.5 == .claudeCode ? "未命名会话" : v.5.rawValue + " 会话")
            let models = v.4.sorted { (modelRank[$0] ?? 99) < (modelRank[$1] ?? 99) }.map(Pricing.displayName)
            return SessionRow(id: sid, title: title, project: v.3, branch: v.7, client: v.5, vendor: v.6,
                              start: v.1, end: v.2, totals: v.0, models: models, file: meta?.file,
                              active: activeTime[sid] ?? 0)
        }
        .sorted { $0.end > $1.end }

        return s
    }
}

extension Array {
    /// First index whose element satisfies `predicate`, for a predicate that is false then true along the array.
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if predicate(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}
