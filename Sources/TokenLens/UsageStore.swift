import SwiftUI

/// A one-shot deadline, never a periodic poll. Leave room for the UI on an
/// unusually expensive ledger by spacing scans by twice their last runtime.
struct LedgerReloadPlan {
    private var lastStart: ContinuousClock.Instant?
    private(set) var deadline: ContinuousClock.Instant?
    // A brief spike decays after subsequent faster scans. Startup and forced
    // rebuilds don't represent the steady cost of tracking a growing ledger.
    private var recentCost = 0
    mutating func completedIncremental(elapsedMillis: Int) {
        recentCost = max(min(10_000, max(0, elapsedMillis)), recentCost * 2 / 3)
    }

    mutating func started(at now: ContinuousClock.Instant = .now) {
        lastStart = now
        deadline = nil
    }

    mutating func request(boostWrite: Bool, active: Bool, scanMillis: Int,
                          ambient: Bool = false, projectedBoost: Bool = false, now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant? {
        // A large or busy ledger can take longer than its normal refresh
        // interval. Reserve idle time after that scan instead of immediately
        // starting the next full pass. Live tail writes and manual refreshes
        // remain independent of this scheduler.
        // For routine hidden-window events, aim for at most one part work
        // in twelve, capped at two minutes. User actions, quota recovery and
        // Boost can always pull a pending deadline forward.
        let background = ambient ? max(30_000, recentCost * 12) : 30_000
        // The live counter and quota readers have their own cursors. Reconcile
        // successful appends in batches. Only gaps need the urgent deadline.
        let reconciliation = min(12_000, max(5_000, recentCost * 6))
        let minimum = boostWrite ? 1_000 : (projectedBoost ? reconciliation : (active ? 5_000 : background))
        let elapsed = min(3_600_000, max(0, scanMillis))
        let rest = min(elapsed, boostWrite ? 3_000 : (active ? 8_000 : 15_000))
        let gap = Duration.milliseconds(max(minimum, elapsed + rest))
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

    mutating func add(_ event: UsageEvent, cost: LedgerCharge, saved: Double, light: Bool) {
        totals.add(event, cost: cost, saved: saved)
        costByVendor[event.vendor, default: PricedAmount()].add(cost)
        tokensByVendor[event.vendor, default: 0] += event.total
        if !light {
            costByModel[event.model, default: 0] += cost.known ?? 0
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
    var amount = PricedAmount()
    var cost: Double { amount.value }
    var hour: Int { slot / 2 }
    var id: Int { weekday * 48 + slot }
}

/// One calendar day, for the daily heatmap.
struct DayCell: Identifiable, Sendable {
    let date: Date
    var tokens = 0
    var requests = 0
    var amount = PricedAmount()
    var cost: Double { amount.value }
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
    var clientName: String { localizedLabel(client.rawValue) }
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
    let charge: LedgerCharge
    var cost: Double? { charge.known }
    let saved: Double
    var kind: EventKind = .request
    var thinking = 0
    var webCalls = 0
    var latencyMs: Int?
    /// The parsed record, for the detail panel's log and cost breakdown.
    var event: UsageEvent? = nil
    var total: Int { input + cacheRead + cacheWrite + output }
    var costValue: Double { cost ?? 0 }
    var clientName: String { localizedLabel(client.rawValue) }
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
    let amount: PricedAmount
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
    var availableClients = Set<Client>()
    var pricingRevision = 0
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
    var byClient: [Client: PricedAmount] = [:]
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

    enum RateDirection { case rising, steady, falling }

    /// Compare the same 15-minute average at three points, three minutes apart.
    /// One burst changes only one comparison. Both changes must clear the noise band.
    var rateDirection: RateDirection {
        let bins = perMinute.suffix(21)
        guard bins.count == 21 else { return .steady }
        func total(endingMinutesAgo lag: Int) -> Double {
            bins.dropLast(lag).suffix(15).reduce(0) { $0 + Double($1) }
        }
        func direction(from earlier: Double, to later: Double) -> RateDirection {
            let threshold = max(earlier, later) * 0.05
            if later - earlier > threshold { return .rising }
            if earlier - later > threshold { return .falling }
            return .steady
        }
        let middle = total(endingMinutesAgo: 3)
        let recent = direction(from: middle, to: total(endingMinutesAgo: 0))
        return recent == direction(from: total(endingMinutesAgo: 6), to: middle) ? recent : .steady
    }
}

private struct BuildOutput: Sendable {
    var insight: ChangeInsight?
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
        case .none: tr("未校准")
        case .hit: tr("按上次触顶估算")
        case .manual: tr("按手动校准估算")
        case .official: tr("官方")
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
    var officialFromCLI = false
    var opusWeek: Double?
    var sonnetWeek: Double?
    /// API-equivalent value of the usage in the current billing period.
    var periodValue = 0.0
    var period = DateInterval()
    var lastHit: LimitHit?
    var hits = 0
    var active: Bool { (plan != .api && plan != .auto) || officialAt != nil }
    var label: String { officialAt != nil && (plan == .api || plan == .auto) ? tr("订阅额度") : plan.label }
    /// How many months of subscription the API-equivalent usage this month is worth.
    var multiple: Double { monthlyPrice > 0 ? periodValue / monthlyPrice : 0 }
}

@MainActor
@Observable
final class UsageStore {
    let settings: AppSettings
    let diagnostics: AppDiagnostics?
    let boost = BoostMonitor()
    let consent = ConsentMonitor()
    let archive = ChatArchive()
    let replies = ReplyCenter()
    let readMonitor = HUDReadMonitor()

    func hudUsageInput() -> (events: [UsageEvent], costs: [LedgerCharge], savings: [Double]) {
        (events, costs, savings)
    }

    func liveTaskInput() -> (ledger: ExecutionLedger, events: [UsageEvent], costs: [LedgerCharge]) {
        (executionLedger, events, costs)
    }

    func codexPacingReadings(since: Date) async -> [QuotaReading] {
        guard !demo, settings.codexEnabled else { return [] }
        let root = quotaRoot
        let base = activeQuotaLog, updates = quotaSubscriptionRoot == root ? liveQuota : []
        let direct = currentAccountLimits == nil ? [] : directQuotaSamples
        let rows = await Task.detached(priority: .utility) {
            base.history(direct: direct, since: since, extra: updates.flatMap(\.samples))
        }.value
        return settings.codexEnabled && quotaRoot == root ? rows : []
    }
    // Values are the newest local prompt time the user has explicitly acknowledged.
    var handledCodexWaits: [String: Double]
    var isDemo: Bool { demo }

    private(set) var customPeriod = CustomPeriod.load(from: AppPreferences.defaults)
    private(set) var range: TimeRange = .month
    private(set) var scope: UsageScope
    var vendorFilter: Vendor? { scope.vendor }

    private typealias LedgerSlice = (events: [UsageEvent], costs: [LedgerCharge], savings: [Double])
    @ObservationIgnored private var antigravityLedger: LedgerSlice = ([], [], [])
    private var scopedLedger: LedgerSlice {
        scope == .antigravity ? antigravityLedger : (events, costs, savings)
    }
    private(set) var execution = ExecutionSnapshot()
    @ObservationIgnored private var executionLedger = ExecutionLedger()
    private(set) var exploration = ExplorationSnapshot()
    private(set) var analysisGeneration = 0
    private(set) var projectInsight: ChangeInsight?
    private(set) var recordsGeneration = -1
    private(set) var flowsGeneration = -1
    private(set) var executionGeneration = -1
    private struct AnalysisInput {
        let slice: LedgerSlice
        let metas: [String: SessionMeta]
        let ledger: ExecutionLedger
        let scope: UsageScope
        let book: PriceBook
        let pricingRevision: Int
        let interval: DateInterval
        let now: Date
    }
    @ObservationIgnored private var analysisInput: AnalysisInput?
    @ObservationIgnored private var coreWorker: Task<BuildOutput?, Never>?
    @ObservationIgnored private var pricingWorker: Task<LedgerPricing, Never>?
    var flowSelection: FlowFilter?
    private(set) var snapshot = Snapshot()
    private(set) var today = Totals()
    private(set) var scopedToday = Totals()
    private(set) var scopedMonth = Totals()
    private(set) var isCheckingCachedLedger = false
    @ObservationIgnored private var forceIndexRebuild = false
    private(set) var antigravityQuota: AntigravityQuota?
    let antigravityPace = AntigravityPaceStore()
    private(set) var readingAntigravityQuota = false
    private(set) var antigravityQuotaError: String?
    @ObservationIgnored private var googleQuotaRoot: String?
    @ObservationIgnored private var googleQuotaPolicy = AntigravityQuotaRefreshPolicy()
    @ObservationIgnored private var googleQuotaWorker: Task<AntigravityQuota, Error>?
    @ObservationIgnored private var googleQuotaRequest = UUID()
    @ObservationIgnored private var googleQuotaInvalidBefore = Date.distantPast
    let weeklyOutlooks = [
        "codex.primary": CodexOutlookSlot(), "codex.secondary": CodexOutlookSlot(),
        "shared.primary": CodexOutlookSlot(), "shared.secondary": CodexOutlookSlot()
    ]
    private var codexAccounts: CodexAccountCatalog
    private(set) var verifyingCodexAccount = false
    private(set) var codexSwitchUnconfirmed = false
    private var quotaLog = CodexQuotaLog(root: "")
    private(set) var codexQuotaRevision = 0
    @ObservationIgnored private var liveQuota: [CodexQuotaTail.Update] = []
    private var liveQuotaIndex = CodexQuotaLog(root: "")
    @ObservationIgnored private var quotaSubscriptionRoot: String?
    @ObservationIgnored private var quotaPhysicalRoot: BoostTail.Root?
    @ObservationIgnored private var quotaTail = CodexQuotaTail()
    @ObservationIgnored private var quotaFileWatch: BoostFileWatch?
    @ObservationIgnored private var quotaPending: [String] = []
    @ObservationIgnored private var missingQuotaWork: [String: CodexQuotaTail.MissingWork] = [:]
    @ObservationIgnored private var quotaWorker: Task<Void, Never>?
    @ObservationIgnored private var quotaReadingsTask: (root: String, task: Task<[QuotaReading], Never>)?
    @ObservationIgnored private var quotaWorkTask: (root: String, account: String, task: Task<[CodexQuotaWork]?, Never>)?
    @ObservationIgnored private var quotaPolicy = CodexQuotaRefreshPolicy()
    @ObservationIgnored private var quotaWarm = false
    @ObservationIgnored private var quotaJournalReady = false
    private var directQuotaSamples: [CodexAccountLimits] = []
    @ObservationIgnored private var restoredQuotaRoot: String?
    @ObservationIgnored private var quotaPathCache: (setting: String, root: String)?
    private(set) var readingAccountLimits = false
    private var accountLimitFailure: (root: String, message: String)?

    var quotaRoot: String {
        let path = settings.codexPath
        if let cached = quotaPathCache, cached.setting == path { return cached.root }
        let root = SourceLocator.resolved(path)
        quotaPathCache = (path, root)
        return root
    }

    var accountLimitError: String? {
        guard settings.codexEnabled, accountLimitFailure?.root == quotaRoot else { return nil }
        return accountLimitFailure?.message
    }

    var currentAccountLimits: CodexAccountLimits? {
        guard settings.codexEnabled, let direct = directQuotaSamples.last, direct.root == quotaRoot else { return nil }
        return direct
    }

    private var activeQuotaLog: CodexQuotaLog {
        quotaLog.root == quotaRoot ? quotaLog : CodexQuotaLog(root: quotaRoot)
    }

    private var mergedQuotaLog: CodexQuotaLog {
        var log = activeQuotaLog
        if liveQuotaIndex.root == quotaRoot {
            for sample in liveQuotaIndex.latestSamples { log.add(sample, history: false) }
        }
        return log
    }

    var currentCodexCard: CodexAccountCard? {
        guard settings.codexEnabled, !verifyingCodexAccount, !codexSwitchUnconfirmed else { return nil }
        let direct = currentAccountLimits
        return codexAccounts.card(root: quotaRoot, direct: direct, reports: mergedQuotaLog.reports(direct: direct), current: true)
    }

    var codexAccountCards: [CodexAccountCard] {
        guard settings.codexEnabled else { return [] }
        return codexAccounts.cards(log: mergedQuotaLog, samples: directQuotaSamples,
                                   verified: !verifyingCodexAccount && !codexSwitchUnconfirmed)
    }

    func saveCodexProfile(_ profile: CodexAccountProfile, for card: CodexAccountCard) {
        guard !demo, settings.codexEnabled, card.root == quotaRoot,
              let fresh = codexAccountCards.first(where: { $0.id == card.id }) else { return }
        codexAccounts.save(profile, for: fresh, defaults: settings.defaults)
        if fresh.isCurrent && fresh.profile.shared != profile.shared { quotaChanged() }
    }

    var reportedQuotas: [ReportedQuota] {
        guard settings.codexEnabled else { return [] }
        let direct = currentAccountLimits
        let reports = mergedQuotaLog.reports(direct: direct)
        return codexAccounts.card(root: quotaRoot, direct: direct, reports: reports, current: true)?.reports ?? reports
    }

    private var singleCodexPool: Bool {
        let reports = reportedQuotas
        return reports.filter(\.supportsCodexWork).count == 1 &&
            reports.allSatisfy { $0.supportsCodexWork || $0.id == "chatgpt" }
    }

    func codexLocalUsageAt(for report: ReportedQuota) -> Date? {
        guard settings.codexEnabled, report.supportsCodexWork, let account = report.snapshot.accountKey,
              singleCodexPool else { return nil }
        return [activeQuotaLog.lastUsage[account], liveQuotaIndex.root == quotaRoot ? liveQuotaIndex.lastUsage[account] : nil]
            .compactMap { $0 }.max()
    }

    func codexQuotaWork(for report: ReportedQuota) async -> [CodexQuotaWork] {
        await codexQuotaWorkEvidence(for: report) ?? []
    }

    func codexQuotaWorkEvidence(for report: ReportedQuota) async -> [CodexQuotaWork]? {
        guard settings.codexEnabled, report.supportsCodexWork, let account = report.snapshot.accountKey,
              reportedQuotas.contains(where: { $0.id == report.id && $0.snapshot.accountKey == account }) else { return [] }
        // Receipts identify the account but cannot apportion two Codex-capable pools.
        guard reportedQuotas.filter(\.supportsCodexWork).count == 1 else { return nil }
        let revision = codexQuotaRevision, root = quotaRoot
        guard quotaLog.root == root,
              !missingQuotaWork.values.contains(where: { $0.account == nil || $0.account == account }) else { return nil }
        if let cached = quotaWorkTask, cached.account == account, cached.root == root {
            let result = await cached.task.value
            return revision == codexQuotaRevision && root == quotaRoot ? result : nil
        }
        let base = quotaLog.work, updates = quotaSubscriptionRoot == root ? liveQuota : []
        let reader = quotaTail, physical = quotaPhysicalRoot, files = cache
        let single = singleCodexPool
        let task = Task.detached(priority: .utility) { () -> [CodexQuotaWork]? in
            let receipts: [CodexWorkReceipt]
            if let physical, !updates.isEmpty {
                guard let reconciled = await reader.work(updates: updates, root: physical, cache: files, account: account) else { return nil }
                receipts = reconciled
            } else { receipts = [] }
            guard !Task.isCancelled else { return nil }
            return base.evidence(account: account, adding: receipts, allowProvisional: single, now: .now)
        }
        quotaWorkTask = (root, account, task)
        let result = await task.value
        guard revision == codexQuotaRevision, root == quotaRoot else { return nil }
        return result
    }

    /// Forecast views share one background read per revision; the full historical chart has its own date range.
    func codexQuotaReadings() async -> [QuotaReading] {
        guard settings.codexEnabled else { return [] }
        let revision = codexQuotaRevision, root = quotaRoot
        let cached = quotaReadingsTask.flatMap { $0.root == root ? $0.task : nil }
        let task = cached ?? quotaHistoryTask(since: Date.now.addingTimeInterval(-48 * 3600))
        quotaReadingsTask = (root, task)
        let rows = await task.value
        return revision == codexQuotaRevision && root == quotaRoot ? rows : []
    }

    private func quotaHistoryTask(since: Date) -> Task<[QuotaReading], Never> {
        let base = activeQuotaLog, updates = quotaSubscriptionRoot == quotaRoot ? liveQuota : []
        let direct = currentAccountLimits == nil ? [] : directQuotaSamples
        // The restored account journal can arrive before the first ledger scan.
        // Wait for that scan so a partial history cannot mask the first sighting.
        let diagnostics = quotaLog.root == quotaRoot ? self.diagnostics : nil
        return Task.detached(priority: .utility) {
            let rows = base.history(direct: direct, since: since, extra: updates.flatMap(\.samples))
            if !Task.isCancelled, let account = direct.last {
                diagnostics?.confirmedWeeklyReset(in: rows, account: account)
            }
            return rows
        }
    }

    private func quotaChanged() {
        quotaReadingsTask?.task.cancel()
        quotaReadingsTask = nil
        quotaWorkTask?.task.cancel()
        quotaWorkTask = nil
        codexQuotaRevision &+= 1
    }

    private func restoreQuotaJournal() {
        guard settings.codexEnabled, !demo else { return }
        let root = quotaRoot, reader = quotaTail
        guard restoredQuotaRoot != root else { return }
        restoredQuotaRoot = root
        Task {
            let samples = await Task.detached(priority: .utility) { try? CodexQuotaJournal.standard.read(root) }.value
            guard settings.codexEnabled, quotaRoot == root, quotaTail === reader else { return }
            quotaJournalReady = true
            defer { requestAutomaticQuota() }
            guard let samples else { return }
            if let current = currentAccountLimits, (samples.last?.observedAt ?? .distantPast) < current.observedAt { return }
            directQuotaSamples = samples
            quotaChanged()
        }
    }

    private var sessionAddress: (root: String, id: String, email: String)?
    var hudEmail: String? {
        guard let value = sessionAddress, value.root == quotaRoot, value.id == currentCodexCard?.id,
              !verifyingCodexAccount, !codexSwitchUnconfirmed else { return nil }
        return value.email
    }

    func refreshAccountLimits(automatic: Bool = false) async {
        guard settings.codexEnabled, !readingAccountLimits, !demo else { return }
        let root = quotaRoot, reader = quotaTail
        quotaPolicy.observeAuth(root: root, current: currentAccountLimits, at: .now, force: true)
        let revision = quotaPolicy.authRevision
        verifyingCodexAccount = quotaPolicy.hasPendingSwitch || codexSwitchUnconfirmed
        readingAccountLimits = true
        accountLimitFailure = nil
        diagnostics?.accountRead(automatic: automatic)
        quotaPolicy.started(at: .now)
        defer {
            readingAccountLimits = false
            if reader !== quotaTail || quotaPolicy.hasPendingSwitch { requestAutomaticQuota() }
        }
        do {
            let withEmail = settings.hudEnabled && settings.defaults.bool(forKey: "hud.displayEmail")
            let (result, address) = try await Task.detached(priority: .userInitiated) {
                try CodexAccountLimits.readSession(root: root, withEmail: withEmail)
            }.value
            guard settings.codexEnabled, root == quotaRoot, reader === quotaTail else { return }
            // Do not publish an in-flight reply for a previous login. One immediate
            // retry also accommodates clients that rotate their own credentials.
            func superseded() -> Bool {
                quotaPolicy.observeAuth(root: root, current: currentAccountLimits, at: .now, force: true)
                guard revision != quotaPolicy.authRevision, quotaPolicy.canRetryAuthImmediately else { return false }
                quotaPolicy.finished(success: true, at: .now)
                codexSwitchUnconfirmed = true
                verifyingCodexAccount = settings.autoRefreshCodexQuota && quotaWarm && quotaJournalReady
                return true
            }
            guard !superseded() else { return }
            let saved = await Task.detached(priority: .utility) { try? CodexQuotaJournal.standard.append(result) }.value
            guard settings.codexEnabled, root == quotaRoot, reader === quotaTail, !superseded() else { return }
            verifyingCodexAccount = false
            codexSwitchUnconfirmed = false
            sessionAddress = nil
            if let id = result.accountKey, let address, settings.defaults.bool(forKey: "hud.displayEmail") {
                sessionAddress = (root, id, address)
            }
            diagnostics?.accountRead(automatic: automatic, buckets: result.buckets.count, journalSaved: saved != nil)
            for bucket in result.buckets { diagnostics?.sample(bucket.snapshot, direct: true) }
            quotaPolicy.finished(success: true, at: .now)
            if let saved { directQuotaSamples = saved }
            else {
                directQuotaSamples = directQuotaSamples.filter { $0.root == root } + [result]
                accountLimitFailure = (root, tr("已读取当前额度，本机历史保存失败"))
            }
            quotaChanged()
        } catch {
            if settings.codexEnabled && root == quotaRoot && reader === quotaTail {
                quotaPolicy.observeAuth(root: root, current: currentAccountLimits, at: .now, force: true)
                diagnostics?.accountRead(automatic: automatic, error: error)
                quotaPolicy.finished(success: false, at: .now)
                codexSwitchUnconfirmed = verifyingCodexAccount || quotaPolicy.hasPendingSwitch
                verifyingCodexAccount = false
                accountLimitFailure = (root, (error as? LimitReadError)?.errorDescription ?? tr("无法启动 Codex 或读取响应"))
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
    let account: ClaudeAccount
    /// `revision` once the snapshot it asked for is on screen; charts replay their entrance on this.
    private(set) var appliedRevision = 0
    private var appliedPricingRevision: Int?
    var pricingIsCurrent: Bool { appliedPricingRevision == settings.pricingRevision }
    /// Claude Code's reported tokens priced with our price table, in the display currency.
    private(set) var repricedCost = 0.0
    /// Bumps when the visible data set changes shape (range or filter switch, first load) to replay chart growth.
    private(set) var revision = 0

    @ObservationIgnored private var events: [UsageEvent] = []
    @ObservationIgnored private var costs: [LedgerCharge] = []
    @ObservationIgnored private var savings: [Double] = []
    @ObservationIgnored private var costedPricingRevision: Int?
    @ObservationIgnored private var metas: [String: SessionMeta] = [:]
    @ObservationIgnored private var compactions: [Compaction] = []
    @ObservationIgnored private var errors: [ApiError] = []
    @ObservationIgnored private var limitHits: [LimitHit] = []
    @ObservationIgnored private var detectedPlan: ClaudePlan = .api
    @ObservationIgnored private var claudeProfile: ClaudePlan.Profile?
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
    @ObservationIgnored var codexWaitRoot: String?
    @ObservationIgnored var codexWaitFeed: CodexWaitFeed?
    var readingCodexSessions = false
    @ObservationIgnored var codexWaitVersion = 0
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var reloadPending = false
    @ObservationIgnored private var boostPending = false
    @ObservationIgnored private var priorityPending = false
    @ObservationIgnored private var scheduledReload: Task<Void, Never>?
    @ObservationIgnored private var reloadPlan = LedgerReloadPlan()
    @ObservationIgnored private(set) var buildGeneration = 0
    @ObservationIgnored private var scheduledBuild: Task<Void, Never>?
    @ObservationIgnored private var lastFilterChange: ContinuousClock.Instant?
    @ObservationIgnored private var analysisDemand: [Page: (generation: Int, at: ContinuousClock.Instant)] = [:]

    @ObservationIgnored private let demo: Bool

    init(settings: AppSettings, demo: Bool = false, diagnostics: AppDiagnostics? = nil) {
        self.codexAccounts = CodexAccountCatalog(defaults: settings.defaults)
        self.account = ClaudeAccount(defaults: settings.defaults)
        self.diagnostics = diagnostics
        self.demo = demo
        self.settings = settings
        handledCodexWaits = (settings.defaults.dictionary(forKey: "handledCodexWaits") as? [String: Double] ?? [:])
            .filter { $0.value > Date.now.timeIntervalSince1970 - CodexWaitState.unansweredLifetime }
        projectJournal = ProjectJournal(defaults: settings.defaults)
        selectedHomeProvider = settings.homeProvider
        scope = settings.homeProvider.scope
        settings.onChange = { [weak self] in self?.settingsChanged() }
        account.transcriptArchive = archive
        settings.onArchiveChange = { [weak self] in
            guard let self else { return }
            self.archive.refresh(self.cache, enabled: self.settings.archiveEnabled, tools: self.settings.archiveTools, demo: self.demo)
        }
        if settings.archiveEnabled { settings.onArchiveChange?() }
        startTicker()
        if demo {
            if CommandLine.arguments.contains("--demo-consent") {
                consent.apply(ConsentLedger.demo())
                replies.ingest([WorkReply(client: .harness, session: "demo-harness", turn: "demo",
                                          project: "Studio", date: .now, outcome: .completed)],
                               sources: ReplySources(paths: [.harness: "/demo"]))
            }
            if CommandLine.arguments.contains("--demo-hud") { settings.hudEnabled = true }
            let large = CommandLine.arguments.contains("--demo-large")
            let weeklyOnly = CommandLine.arguments.contains("--demo-weekly")
            let fixture = ExplorationDiagnostics.fixture(now: .now, count: large ? 100_000 : 960, allProviders: true)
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
            quotaLog = CodexQuotaLog(root: quotaRoot)
            let end = Date.now.addingTimeInterval(large ? -10 : -90)
            // Earlier cycles give the history chart honest gaps and resets; the last readings are shared with the dashboard.
            for hours in stride(from: 72, through: 4, by: -1) {
                let observed = end.addingTimeInterval(Double(-hours * 3600))
                let shortEnd = observed.addingTimeInterval(Double((hours + 1) % 5 + 1) * 3600)
                quotaLog.add(CodexQuota(observedAt: observed, planType: "pro", windows: [
                    .init(id: "primary", usedPercent: Double(6 + 14 * (4 - (hours + 1) % 5)), minutes: 300, resetsAt: shortEnd),
                    .init(id: "secondary", usedPercent: Double(7 + (72 - hours) * 2 / 3), minutes: 10080, resetsAt: end.addingTimeInterval(260000))
                ].filter { !weeklyOnly || $0.minutes == 10080 }, accountKey: "demo"))
            }
            for i in 0...8 {
                let observed = end.addingTimeInterval(Double(i - 8) * 600)
                quotaLog.add(CodexQuota(observedAt: observed, planType: "pro", windows: [
                    .init(id: "primary", usedPercent: Double(12 + i * 3), minutes: 300, resetsAt: end.addingTimeInterval(7200)),
                    .init(id: "secondary", usedPercent: Double(54 + i / 2), minutes: 10080, resetsAt: end.addingTimeInterval(260000))
                ].filter { !weeklyOnly || $0.minutes == 10080 }, accountKey: "demo"))
            }
            for i in 1...24 {
                let date = end.addingTimeInterval(Double(i - 24) * 200)
                let work = CodexQuotaWork(id: "demo-q-\(i)", date: date, tokens: 100_000, model: "gpt-demo")
                quotaLog.work.add(CodexWorkReceipt(account: "demo", work: work, status: .confirmed, observed: date))
            }
            // The large synthetic dashboard has a recent plateau after a ramp.
            // This also lets QA observe both phases without touching a live account.
            if large {
                for i in 0...100 {
                    let date = end.addingTimeInterval(Double(i - 100) * 10)
                    let tokens = (i < 56 ? 40_000 : 120_000) + i % 5 * 10_000
                    let work = CodexQuotaWork(id: "demo-pace-\(i)", date: date, tokens: tokens, model: "gpt-demo")
                    quotaLog.work.add(CodexWorkReceipt(account: "demo", work: work, status: .confirmed, observed: date))
                }
            }
            let last = end.addingTimeInterval(large ? 5 : 45)
            quotaLog.work.add(CodexWorkReceipt(account: "demo",
                work: .init(id: "demo-q-latest", date: last, tokens: 120_000, model: "gpt-demo"),
                status: .confirmed, observed: last))
            eventCount = events.count
            (modelOrder, modelRank, presentVendors) = Self.modelOrder(for: events)
            hasLoaded = true
            lastUpdated = .now
            Task { await rebuildNow() }
            return
        }
        configureQuotaSubscription()
        restoreQuotaJournal()
        Task {
            await reload()
            await settings.refreshOnlinePricesIfStale()
            await settings.refreshRateIfStale()
            // The wallet authorizes its first balance read only via an explicit refresh.
        }
        consent.start()
        scheduleTimer()
        startWatching()
        account.onChange = { [weak self] in self?.rebuild() }
        account.observeLocalQuota(settings.claudeEnabled)
        account.onChatsUpdated = { [weak self] in
            guard let self else { return }
            if self.lastConfig?.chatScope != self.loadConfig.chatScope {
                Task { await self.reload() }
            } else { self.requestReload() }
        }
        Task { await account.refresh() }
        // Visibility can change without reactivating the app, for instance
        // when restoring the minimized dashboard from an active settings window.
        WindowKeeper.shared.onDashboardVisible = { [weak self] in self?.catchUpDashboard() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.catchUpDashboard()
                self?.account.refreshLocalQuota()
                self?.requestAutomaticQuota(force: true)
                await self?.settings.refreshOnlinePricesIfStale()
                await self?.account.refresh()
            }
        }
    }

    func promoteHUDRefresh() {
        // Promote an already pending write. Never scan simply because of hover.
        guard hasLoaded, !demo, !isLoading, scheduledReload != nil, boost.hudVisible else { return }
        requestReload()
    }

    private func catchUpDashboard() {
        guard hasLoaded, !isLoading, NSApp?.isActive == true, WindowKeeper.shared.isDashboardVisible else { return }
        // A queued write may promote its deadline. Activation alone does not
        // require a second full scan immediately after a successful refresh.
        if scheduledReload != nil || Date.now.timeIntervalSince(lastUpdated ?? .distantPast) >= 5 {
            requestReload()
        }
    }

    /// The existing minute clock is independent of the user's optional file-scan interval.
    private func startTicker() {
        ticker = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in
                guard self.hasLoaded else { return }
                if !self.demo, self.settings.codexEnabled, self.settings.autoRefreshCodexQuota {
                    self.quotaPolicy.observeAuth(root: self.quotaRoot, current: self.currentAccountLimits, at: .now)
                    if self.quotaPolicy.hasPendingSwitch { self.requestAutomaticQuota() }
                }
                await self.advanceClock(to: .now)
                guard !self.demo, !self.isLoading else { return }
                if self.settings.claudeEnabled {
                    let profile = await Task.detached(priority: .utility) { ClaudePlan.profile() }.value
                    if profile != self.claudeProfile { self.requestReload() }
                }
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
        if !demo, NSApp?.isActive == true,
           reportedQuotas.contains(where: { $0.snapshot.windows.contains { $0.resetsAt.map { $0 > previous && $0 <= now } ?? false } }) {
            requestAutomaticQuota()
        }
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
        guard generation == buildGeneration, appliedRevision == revision, clockAt == previous else { return }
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
            guard generation == buildGeneration, appliedRevision == revision, clockAt == now else { return }
            plan = update.0
            untracked = update.1
        }
    }

    var menuBarTitle: String {
        guard hasLoaded else { return "—" }
        switch settings.menuBarMode {
        case .quota: return HUDItem(settings.homeProvider, store: self, signals: [], now: .now).compactValue(used: false)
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
        rebuild(filterChanged: true)
    }

    func setCustomPeriod(_ period: CustomPeriod) {
        guard range != .custom || customPeriod != period else { return }
        customPeriod = period
        period.save(to: AppPreferences.defaults)
        range = .custom
        revision += 1
        rebuild(filterChanged: true)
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
        rebuild(filterChanged: true)
    }

    private var loadConfig: LoadConfig {
        var config = settings.loadConfig
        if config.chatEnabled { config.chatScope = account.chatScope }
        return config
    }

    /// Reads every source again from scratch and asks claude.ai for changed conversations.
    func rescan() async {
        if demo { await rebuildNow(); return }
        guard !isRescanning else { return }
        isRescanning = true
        defer { isRescanning = false }
        forceIndexRebuild = true
        // The rebuild ignores prior parses except when a source is unavailable.
        signature = ""
        await reload()
        if account.isConnected {
            await account.refresh(manual: true)
            await account.syncChats(manual: true)
        }
        await reload()
    }

    struct AntigravityRefreshInput: Equatable {
        let root: String?
        let activity: Date?
        let observation: Date?
        let inFlight: Bool
    }

    var antigravityRefreshInput: AntigravityRefreshInput {
        let root = settings.antigravityEnabled ? settings.antigravityPath : nil
        let source = sources.first { $0.client == .antigravity && $0.enabled && $0.root == root }
        return .init(root: root, activity: source?.latest, observation: antigravityQuota?.observed, inFlight: readingAntigravityQuota)
    }

    private func restoreAntigravityQuotaCache(root: String) {
        switch AntigravityQuota.cached(root: root) {
        case .observation(let disk) where disk.observed <= .now && disk.observed > max(antigravityQuota?.observed ?? .distantPast, googleQuotaInvalidBefore):
            antigravityQuota = disk
            if disk.source == .usageCommand || googleQuotaInvalidBefore == .distantPast {
                googleQuotaPolicy.manualRetryOnly = false
                antigravityQuotaError = nil
            }
        case .invalid(let marker) where marker.date >= (antigravityQuota?.observed ?? .distantPast) && marker.date >= googleQuotaInvalidBefore:
            googleQuotaInvalidBefore = marker.date
            antigravityPace.clear()
            antigravityQuota = nil
            googleQuotaPolicy.manualRetryOnly = true
            antigravityQuotaError = marker.reason.localizedDescription
        default: break
        }
    }

    private func syncAntigravityQuotaScope() {
        guard !demo else { return }
        let root = settings.antigravityEnabled ? SourceLocator.resolved(settings.antigravityPath) : nil
        guard googleQuotaRoot != root else { return }
        googleQuotaWorker?.cancel()
        googleQuotaWorker = nil
        googleQuotaRoot = root
        antigravityPace.clear()
        googleQuotaRequest = UUID()
        googleQuotaPolicy = AntigravityQuotaRefreshPolicy()
        googleQuotaInvalidBefore = .distantPast
        readingAntigravityQuota = false
        antigravityQuotaError = nil
        antigravityQuota = nil
        if let root { restoreAntigravityQuotaCache(root: root) }
    }

    func observeAntigravityQuota() async {
        syncAntigravityQuotaScope()
        if !demo, let root = googleQuotaRoot, let current = antigravityQuota {
            await antigravityPace.update(current, root: root)
        }
        while !demo && !Task.isCancelled && googleQuotaRoot != nil && !readingAntigravityQuota {
            let now = Date.now
            guard let due = googleQuotaPolicy.next(snapshot: antigravityQuota, activity: antigravityRefreshInput.activity, now: now) else { return }
            if due > now {
                do { try await Task.sleep(for: .seconds(due.timeIntervalSince(now))) } catch { return }
            } else { await refreshAntigravityQuota(manual: false) }
        }
    }

    func refreshAntigravityQuota(manual: Bool = true) async {
        syncAntigravityQuotaScope()
        guard !demo, let root = googleQuotaRoot, !readingAntigravityQuota else { return }
        let started = Date.now
        if !manual {
            guard let due = googleQuotaPolicy.next(snapshot: antigravityQuota, activity: antigravityRefreshInput.activity, now: started), due <= started else { return }
        }
        let request = UUID()
        googleQuotaRequest = request
        googleQuotaPolicy.attemptedAt = started
        readingAntigravityQuota = true
        defer {
            if googleQuotaRequest == request {
                readingAntigravityQuota = false
                googleQuotaWorker = nil
            }
        }
        do {
            let worker = Task.detached(priority: .utility) { try AntigravityQuota.read(root: root) }
            googleQuotaWorker = worker
            let snapshot = try await worker.value
            guard googleQuotaRequest == request else { return }
            try await Task.detached(priority: .utility) {
                try AntigravityQuota.save(snapshot, root: root, requestedAt: started)
            }.value
            guard googleQuotaRequest == request else { return }
            // Publish the synchronized winner only. A concurrent account switch may have
            // superseded this response while the CLI was running.
            restoreAntigravityQuotaCache(root: root)
        } catch {
            guard googleQuotaRequest == request else { return }
            if let issue = error as? AntigravityQuotaError {
                googleQuotaPolicy.manualRetryOnly = issue.requiresManualRetry
                if issue == .authentication || issue == .apiKey {
                    let date = Date.now
                    googleQuotaInvalidBefore = date
                    antigravityPace.clear()
                    antigravityQuota = nil
                    antigravityQuotaError = issue.localizedDescription
                    await Task.detached(priority: .utility) { try? AntigravityQuota.invalidate(issue, root: root, at: date) }.value
                    return
                }
            }
            antigravityQuotaError = error.localizedDescription
        }
    }

    private func settingsChanged() {
        if !demo { replies.configure(ReplySources(settings)) }
        if !demo { account.observeLocalQuota(settings.claudeEnabled) }
        syncAntigravityQuotaScope()
        if selectedHomeProvider != settings.homeProvider {
            selectedHomeProvider = settings.homeProvider
            selectScope(selectedHomeProvider.scope)
            if selectedHomeProvider == .chatgpt { requestAutomaticQuota() }
            return
        }
        configureQuotaSubscription()
        restoreQuotaJournal()
        requestAutomaticQuota()
        if demo {
            rebuild()
            return
        }
        scheduleTimer()
        if loadConfig != lastConfig && hasLoaded {
            if boost.enabled { boost.reset(scope: nil) }
            startWatching()
            requestReload()
        } else {
            rebuild()
        }
    }

    private func requestAutomaticQuota(force: Bool = false) {
        guard !demo, settings.codexEnabled else { return }
        quotaPolicy.observeAuth(root: quotaRoot, current: currentAccountLimits, at: .now, force: force)
        if quotaPolicy.hasPendingSwitch {
            // Never flash an error between scheduling a verification and starting it.
            codexSwitchUnconfirmed = true
            verifyingCodexAccount = readingAccountLimits || (settings.autoRefreshCodexQuota &&
                quotaPolicy.shouldRead(reports: [], at: .now))
        }
        guard settings.autoRefreshCodexQuota, quotaWarm, quotaJournalReady, !readingAccountLimits else { return }
        let reports = reportedQuotas
        let recheckAccount = CodexQuotaRefreshPolicy.needsAccountEvidence(currentAccountLimits, reports: reports, at: .now)
        guard quotaPolicy.shouldRead(reports: reports, at: .now, recheckAccount: recheckAccount) else { return }
        let root = quotaRoot
        Task { [weak self] in
            guard let self, settings.autoRefreshCodexQuota, root == quotaRoot,
                  quotaPolicy.shouldRead(reports: reportedQuotas, at: .now, recheckAccount: recheckAccount) else { return }
            await refreshAccountLimits(automatic: true)
        }
    }

    private func configureQuotaSubscription() {
        guard !demo else { return }
        let root = settings.codexEnabled ? quotaRoot : nil
        guard root != quotaSubscriptionRoot else { return }
        quotaWorker?.cancel()
        quotaWorker = nil
        quotaPending.removeAll()
        missingQuotaWork.removeAll()
        liveQuota.removeAll()
        liveQuotaIndex = CodexQuotaLog(root: root ?? "")
        quotaFileWatch = nil
        quotaTail = CodexQuotaTail()
        quotaSubscriptionRoot = root
        quotaPhysicalRoot = root.map { BoostTail.Root(path: $0, client: .codex) }
        restoredQuotaRoot = nil
        directQuotaSamples.removeAll()
        verifyingCodexAccount = false
        codexSwitchUnconfirmed = false
        accountLimitFailure = nil
        quotaWarm = false
        quotaJournalReady = false
        quotaPolicy = CodexQuotaRefreshPolicy()
        quotaChanged()
        guard let root else { return }
        let reader = quotaTail
        quotaFileWatch = BoostFileWatch { [weak self] paths in
            Task { @MainActor in
                guard let self, self.quotaTail === reader else { return }
                self.updateCodexWaitFiles(paths)
                self.receiveQuotaWrites(paths)
            }
        }
        Task { [weak self] in
            let paths = await reader.recentPaths(root: root)
            guard let self, quotaTail === reader else { return }
            quotaFileWatch?.track(paths)
            let updates = await reader.read(paths, root: root)
            guard quotaTail === reader else { return }
            quotaWarm = true
            applyLiveQuota(updates)
            requestAutomaticQuota()
        }
    }

    private func receiveQuotaWrites(_ paths: [String]) {
        guard let root = quotaSubscriptionRoot, let source = quotaPhysicalRoot else { return }
        let files = paths.compactMap { CodexQuotaTail.physical($0, under: source) }
        guard !files.isEmpty else { return }
        var pendingPaths = Set(quotaPending)
        for path in files where pendingPaths.insert(path).inserted { quotaPending.append(path) }
        // Queue names only; dropping the oldest would invalidate an entire account
        // when an archive import creates a burst of unrelated file notifications.
        if quotaPending.count > 64 { requestReload() }
        guard quotaWorker == nil else { return }
        let reader = quotaTail
        quotaWorker = Task { [weak self] in
            guard let self else { return }
            while !quotaPending.isEmpty && !Task.isCancelled {
                let batch = Array(quotaPending.prefix(8))
                quotaPending.removeFirst(batch.count)
                let updates = await reader.read(batch, root: root)
                guard quotaTail === reader, !Task.isCancelled else { return }
                applyLiveQuota(updates)
            }
            if quotaTail === reader { quotaWorker = nil }
        }
    }

    private func applyLiveQuota(_ updates: [CodexQuotaTail.Update]) {
        var changed = false, activity = false
        for update in updates {
            if let diagnostics {
                diagnostics.replaysIgnored(update.replayedSamples)
                for sample in update.samples { diagnostics.sample(sample, direct: false) }
            }
            if update.restarted {
                liveQuota.removeAll { $0.path == update.path }
                changed = true
            }
            if update.recentActivity {
                activity = true
                quotaPolicy.noteActivity(update, current: currentAccountLimits, at: .now)
            }
            guard !update.samples.isEmpty || !update.work.isEmpty || update.usage != nil || update.requiredPrefix > 0 else { continue }
            if let previous = liveQuota.last(where: { $0.path == update.path }), previous.usage == update.usage && update.samples.isEmpty && update.work.isEmpty && update.requiredPrefix == 0 { continue }
            liveQuota.append(update)
            if liveQuota.count > 192 {
                let evicted = liveQuota.removeFirst()
                if !evicted.covered(by: quotaPhysicalRoot?.cachedFile(evicted.path, in: cache), through: evicted.offset),
                   let missing = CodexQuotaTail.MissingWork(evicted, at: .now) {
                    missingQuotaWork[missing.path] = missing
                    requestReload()
                }
            }
            changed = true
        }
        if changed { updateLiveQuotaIndex(); quotaChanged() }
        if updates.contains(where: { $0.requiredPrefix > 0 && !$0.covered(by: quotaPhysicalRoot?.cachedFile($0.path, in: cache), through: $0.requiredPrefix) }) {
            requestReload()
        }
        if activity { requestAutomaticQuota() }
    }

    private func updateLiveQuotaIndex() {
        var index = CodexQuotaLog(root: quotaSubscriptionRoot ?? "")
        for update in liveQuota {
            index.recordUsage(account: update.account, at: update.usage)
            for sample in update.samples { index.add(sample, history: false) }
        }
        liveQuotaIndex = index
    }

    private func startWatching() {
        configureQuotaSubscription()
        startCodexWaitMonitoring()
        let plan = loadConfig.watchPlan
        watchedPaths = plan.paths
        watcher = DirectoryWatcher(paths: watchedPaths, latency: 0.35, fileEvents: true, plan: plan) { [weak self] paths in
            Task { @MainActor in
                guard let self else { return }
                if let root = self.quotaPhysicalRoot {
                    self.quotaFileWatch?.track(paths.compactMap { CodexQuotaTail.physical($0, under: root) })
                }
                self.receiveQuotaWrites(paths)
                self.updateCodexWaitFiles(paths)
                self.requestReload(ambient: true)
            }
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
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in
                // Polls carry no write evidence. An ongoing or queued scan
                // already covers this tick. Real write callbacks bypass this guard.
                guard !self.isLoading, self.scheduledReload == nil else { return }
                self.requestReload(ambient: true)
            }
        }
        timer?.tolerance = Double(interval) * 0.2
    }

    /// A real usage write can advance an already scheduled background scan. Bursts
    /// never postpone an earlier deadline or leave another task waiting behind it.
    func requestReload(boostWrite: Bool = false, ambient: Bool = false) {
        if isLoading {
            reloadPending = true
            boostPending = boostPending || boostWrite
            priorityPending = priorityPending || !ambient
            return
        }
        // The expanded HUD is a live dashboard even when another app has focus.
        // A folded indicator, pet or settings window alone keeps background cadence.
        let foreground = boost.hudVisible || (NSApp?.isActive == true && WindowKeeper.shared.isDashboardVisible)
        guard let deadline = reloadPlan.request(boostWrite: boostWrite && boost.acceptsRapidUpdates,
                                                active: foreground, scanMillis: scanMillis,
                                                ambient: ambient, projectedBoost: ambient && boost.acceptsRapidUpdates) else { return }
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
        guard !isLoading else { reloadPending = true; priorityPending = true; return }
        scheduledReload?.cancel()
        scheduledReload = nil
        reloadPlan.started()
        isLoading = true
        defer {
            isLoading = false
            if reloadPending {
                let rapid = boostPending, ambient = !priorityPending
                priorityPending = false
                reloadPending = false
                boostPending = false
                requestReload(boostWrite: rapid, ambient: ambient)
            }
        }
        let config = loadConfig
        let configChanged = config != lastConfig
        lastConfig = config
        let started = Date()
        let force = forceIndexRebuild
        let incremental = hasLoaded && !force && !configChanged
        let progress = HUDReadProgress(incremental: incremental)
        readMonitor.ledger = progress
        defer { readMonitor.ledger = nil }
        let index = LedgerIndex.standard
        forceIndexRebuild = false
        if !hasLoaded, !force, let previousDate = index.previousScan(config: config) {
            let old = await Task.detached(priority: .userInitiated) {
                UsageLoader.load(config: config, cache: [:], index: index, mode: .previous, progress: progress)
            }.value
            if !old.cache.isEmpty, config == loadConfig {
                isCheckingCachedLedger = true
                progress.applying()
                await applyLoad(old, at: previousDate, config: config, configChanged: configChanged)
                StartupTrace.mark("cached")
            }
        }
        let previousCache = cache
        let result = await Task.detached(priority: .utility) {
            UsageLoader.load(config: config, cache: previousCache, index: index, mode: force ? .rebuild : .refresh, progress: progress)
        }.value
        guard config == loadConfig else { reloadPending = true; priorityPending = true; isCheckingCachedLedger = false; return }
        progress.applying()
        await applyLoad(result, at: .now, config: config, configChanged: configChanged && !isCheckingCachedLedger, scanStarted: started)
        if config == loadConfig { boost.reconcile(events, scannedFrom: started) }
        isCheckingCachedLedger = false
        scanMillis = progress.elapsedMilliseconds
        if incremental { reloadPlan.completedIncremental(elapsedMillis: scanMillis) }
        diagnostics?.scan(files: result.sources.reduce(0) { $0 + $1.files }, records: result.events.count,
                          failures: result.sources.reduce(0) { $0 + $1.failed }, elapsedMS: scanMillis)
        StartupTrace.mark("ready")
    }

    func quotaHistory(for provider: HomeProvider, interval: DateInterval, hourly: Bool = false) async -> QuotaHistoryData {
        guard provider != .deepseek else { return QuotaHistoryData() }
        let google = provider == .antigravity
        let vendor = provider.vendor ?? .google
        let codex = provider == .chatgpt && settings.codexEnabled
        let account = codex ? currentAccountLimits : nil
        let cardSnapshots = account == nil ? [] : directQuotaSamples
        let longestWindow = codex ? reportedQuotas.flatMap { $0.snapshot.windows.compactMap(\.minutes) }.max() : nil
        let lookback = Double(max(10_080, longestWindow ?? 0)) * 60
        let chatReadings = codex ? quotaHistoryTask(since: interval.start.addingTimeInterval(-lookback)) : nil
        let history = provider == .claude ? QuotaReading.claude(planSamples) : []
        let webScope = provider == .claude ? self.account.chatScope : nil
        let googleRoot = google && settings.antigravityEnabled ? settings.antigravityPath : nil
        let googleSnapshot = googleRoot == nil ? nil : antigravityQuota
        let claudeEnabled = provider == .claude && settings.claudeEnabled
        let records = events, demo = self.demo
        let worker = Task.detached(priority: .userInitiated) {
            var readings: [QuotaReading] = [], counts: [QuotaCountReading] = []
            if provider == .chatgpt {
                readings = await chatReadings?.value ?? []
            } else if google, let googleRoot {
                let file = AntigravityQuota.file(root: googleRoot)
                var snapshots = demo ? [] : CLIQuotaJournal.read(AntigravityQuota.self, beside: file, in: interval)
                if let current = googleSnapshot { snapshots.append(current) }
                var percentSet: Set<QuotaReading> = [], countSet: Set<QuotaCountReading> = []
                for snapshot in snapshots where snapshot.observed >= interval.start && snapshot.observed < interval.end {
                    let points = snapshot.historyReadings()
                    percentSet.formUnion(points.percentages)
                    countSet.formUnion(points.counts)
                }
                readings = Array(percentSet)
                counts = countSet.sorted { $0.date == $1.date ? $0.window < $1.window : $0.date > $1.date }
            } else if provider == .claude {
                readings = history
                if !demo, let webScope {
                    readings += WebQuotaHistory.observations(in: interval, account: webScope)
                }
                if claudeEnabled && !demo {
                    let profile = ClaudeCodeQuota.profile, file = ClaudeCodeQuota.file(for: profile)
                    let key = ClaudeCodeQuota.accountKey(for: profile)
                    readings += ClaudeCodeQuota.history(beside: file, account: key, in: interval)
                }
            }
            guard !Task.isCancelled else { return QuotaHistoryData() }
            let first = records.partitioningIndex { $0.date >= interval.start }
            let end = records.partitioningIndex { $0.date >= interval.end }
            var data = QuotaHistoryData.build(readings: readings, events: records[first..<end],
                                              interval: interval, vendor: vendor, hourly: hourly, client: google ? .antigravity : nil)
            data.counts = counts
            if let account, let key = account.accountKey {
                let history = CodexResetCardHistory(snapshots: cardSnapshots, root: account.root, account: key, interval: interval)
                if history.hasEvidence { data.resetCards = (account.root + "|" + key, history) }
            }
            return data
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: {
            chatReadings?.cancel()
            worker.cancel()
        }
    }

    private func applyLoad(_ result: LoadResult, at date: Date, config: LoadConfig, configChanged: Bool, scanStarted: Date? = nil) async {
        // Coverage can advance across non-usage bytes without changing a single
        // quota receipt or removing a tail update. A waiting view must still retry.
        let coverageChanged = liveQuota.contains { update in
            guard update.requiredPrefix > 0, let root = quotaPhysicalRoot else { return false }
            let old = root.cachedFile(update.path, in: cache)
            let next = root.cachedFile(update.path, in: result.cache)
            return old?.offset != next?.offset || old?.indexIdentity != next?.indexIdentity
                || old?.quotaPrefixIdentity != next?.quotaPrefixIdentity || old?.appendWitness != next?.appendWitness
        }
        cache = result.cache
        if settings.archiveEnabled && !demo { settings.onArchiveChange?() }
        if !demo { replies.ingest(result.recentWork, sources: ReplySources(settings)) }
        restoreCodexWaitFiles()
        consent.replaceHarness(files: result.cache, at: .now)
        sources = result.sources
        syncAntigravityQuotaScope()
        if let root = googleQuotaRoot { restoreAntigravityQuotaCache(root: root) }
        lastUpdated = date
        let previous = quotaLog
        let pendingCount = liveQuota.count
        liveQuota.removeAll { update in
            update.covered(by: quotaPhysicalRoot?.cachedFile(update.path, in: result.cache), through: update.offset)
        }
        let priorGaps = missingQuotaWork.count
        missingQuotaWork = missingQuotaWork.filter { entry in
            !entry.value.resolved(by: quotaPhysicalRoot?.cachedFile(entry.key, in: result.cache), scanStarted: scanStarted)
        }
        let workRecovered = missingQuotaWork.count != priorGaps
        if pendingCount != liveQuota.count { updateLiveQuotaIndex() }
        quotaLog = result.quotaLog
        if quotaSubscriptionRoot == quotaLog.root, let physical = quotaPhysicalRoot {
            let paths = quotaLog.recentFiles.compactMap { CodexQuotaTail.physical($0.path, under: physical) }
            quotaFileWatch?.track(paths)
        }
        if workRecovered || coverageChanged || previous.root != quotaLog.root || previous.historyDigest != quotaLog.historyDigest
            || previous.lastUsage != quotaLog.lastUsage || previous.work.digest != quotaLog.work.digest || pendingCount != liveQuota.count
            || previous.reports(direct: currentAccountLimits) != quotaLog.reports(direct: currentAccountLimits) { quotaChanged() }
        planSamples = result.planSamples
        // A folder that didn't exist may have appeared: watch it directly from now on.
        if loadConfig.watchedPaths != watchedPaths { startWatching() }
        // A scan can also be the first clock update after waking the Mac.
        if claudeProfile != result.claudeProfile {
            claudeProfile = result.claudeProfile
            account.refreshLocalQuota()
        }
        let fingerprint = result.signature + "|\(result.planSamples.last?.date.timeIntervalSince1970 ?? 0)"
        guard fingerprint != signature || configChanged || !hasLoaded else {
            await advanceClock(to: .now)
            return
        }
        guard await installProjectEvents(result.events, reconciliation: result.reconciliation, config: config) else {
            reloadPending = true
            priorityPending = true
            return
        }
        signature = fingerprint
        executionLedger = result.execution
        metas = result.metas
        eventCount = result.events.count
        compactions = result.compactions
        errors = result.errors
        limitHits = result.limitHits
        detectedPlan = result.plan
        subscriptionStart = result.subscriptionStart
        reconciliation = result.reconciliation

        let first = !hasLoaded
        if first { revision += 1 }
        await rebuildNow()
        hasLoaded = true
    }

    /// Publish records and their price vectors together. A filter change during a
    /// slow refresh can safely continue reading the previous aligned ledger.
    private func installProjectEvents(_ raw: [UsageEvent], reconciliation: Reconciliation, config: LoadConfig) async -> Bool {
        while true {
            let revision = settings.pricingRevision, book = settings.priceBook, journal = projectJournal
            let previous: LedgerSlice? = costedPricingRevision == revision ? (events, costs, savings) : nil
            let output = await Task.detached(priority: .utility) {
                var identified = raw
                var catalog = ProjectCatalog.identify(&identified)
                catalog.apply(journal, to: &identified)
                return (identified, catalog, Self.modelOrder(for: identified),
                        LedgerPricing.build(events: identified, book: book, reconciliation: reconciliation, previous: previous))
            }.value
            guard config == loadConfig else { return false }
            guard revision == settings.pricingRevision, journal.merges == projectJournal.merges else { continue }
            events = output.0
            projectCatalog = output.1
            (modelOrder, modelRank, presentVendors) = output.2
            applyPricing(output.3, revision: revision)
            return true
        }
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
        antigravityLedger.events = events.filter { $0.client == .antigravity }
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

    nonisolated private static func modelOrder(for events: [UsageEvent]) -> ([String: Int], [String: Int], [Vendor]) {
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
        return (order, Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1, $0) }), Vendor.allCases.filter(vendors.contains))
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

    private func applyPricing(_ result: LedgerPricing, revision: Int) {
        costs = result.costs
        savings = result.savings
        antigravityLedger = result.antigravity
        repricedCost = result.repricedClaude
        costedPricingRevision = revision
        if !demo { settings.observeMissingPrices(result.missingOpenAI) }
    }

    private func planCalculation(at now: Date) -> @Sendable () -> (PlanStatus, [UntrackedQuota]) {
        let events = events, costs = costs, book = settings.priceBook
        let detected = settings.planOverride == .auto
        let selected = detected ? detectedPlan : settings.planOverride
        let caps = PlanCaps(sessionUSD: settings.planCapSessionUSD, weekUSD: settings.planCapWeekUSD,
                            at: settings.planCalibratedAt)
        let hits = limitHits, samples = planSamples, day = billingDay, price = settings.planPriceUSD
        let cli = settings.claudeEnabled ? account.cliQuota?.official(at: now) : nil
        let official = Self.officialUsage(account.usage, samples: samples, now: now, cli: cli)
        return {
            let plan = Self.planStatus(events: events, costs: costs, hits: hits, plan: selected, detected: detected,
                                       priceUSD: price, caps: caps, billingDay: day, official: official, book: book, now: now)
            let perPoint: Double? = plan.week.flatMap { w in
                guard !plan.officialFromCLI, w.source == .official, let share = w.share, share > 0 else { return nil }
                return w.cost / (share * 100)
            }
            let untracked = UsageStore.untrackedQuota(samples: samples, events: events, costs: costs,
                                                      costPerPoint: perPoint, now: now)
            return (plan, untracked)
        }
    }

    /// Leave one frame of slack after the observed input cadence. If the last result
    /// is already on screen, starting immediately is cheaper than holding a trailing timer.
    nonisolated static func switchDelay(interval: Duration?, unfinished: Bool) -> Duration? {
        let limit = Duration.milliseconds(120)
        guard unfinished, let interval, interval >= .zero, interval < limit else { return nil }
        return min(limit, max(.milliseconds(32), interval + .milliseconds(16)))
    }

    private func rebuild(filterChanged: Bool = false) {
        let now = ContinuousClock.now
        let unfinished = scheduledBuild != nil || coreWorker != nil || pricingWorker != nil
        let interval = filterChanged ? lastFilterChange?.duration(to: now) : nil
        let delay = Self.switchDelay(interval: interval, unfinished: unfinished)
        scheduledBuild?.cancel()
        if filterChanged {
            lastFilterChange = now
            coreWorker?.cancel()
        }
        // A single selection starts on the next main-actor turn. Only a burst waits
        // for its trailing selection, while the binding already reflects every click.
        scheduledBuild = Task { [weak self] in
            if let delay { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            scheduledBuild = nil
            await rebuildNow()
        }
    }

    /// Aggregates off the main thread; only the newest build is applied.
    private func rebuildNow(at now: Date = .now) async {
        scheduledBuild?.cancel()
        scheduledBuild = nil
        buildGeneration += 1
        let generation = buildGeneration
        coreWorker?.cancel()
        pricingWorker?.cancel()
        let wanted = revision
        if costedPricingRevision != settings.pricingRevision {
            let priceRevision = settings.pricingRevision, input = (events, settings.priceBook, reconciliation)
            let worker = Task.detached(priority: .userInitiated) {
                LedgerPricing.build(events: input.0, book: input.1, reconciliation: input.2)
            }
            pricingWorker = worker
            let priced = await worker.value
            guard generation == buildGeneration, priceRevision == settings.pricingRevision else { return }
            applyPricing(priced, revision: priceRevision)
            pricingWorker = nil
        }
        let boostStart = boost.started
        let global = (events, costs, savings)
        let scoped = scopedLedger, client = scope.client
        let input = (scoped.events, scoped.costs, scoped.savings, metas, range, vendorFilter, modelOrder, modelRank, settings.priceBook)
        let period = customPeriod
        let extras = client == nil ? (compactions, errors) : ([], [])
        let calculatePlan = planCalculation(at: now)
        let ledger = executionLedger
        let worker = Task.detached(priority: .userInitiated) { () -> BuildOutput? in
            let (events, costs, savings, metas, range, vendor, order, rank, book) = input
            guard !Task.isCancelled else { return nil }
            var snap = UsageStore.build(events: events, costs: costs, savings: savings, metas: metas, range: range,
                                        vendor: vendor, now: now, modelOrder: order, modelRank: rank, book: book, custom: period, boostStart: boostStart)
            guard !Task.isCancelled else { return nil }
            snap.client = client
            UsageStore.annotate(&snap, events: events, costs: costs, compactions: extras.0, errors: extras.1,
                                metas: metas, vendor: vendor)
            snap.calendar = UsageStore.calendar(events: events, costs: costs, vendor: vendor, now: now)
            let week = range == .week ? snap : UsageStore.build(events: events, costs: costs, savings: savings,
                                      metas: [:], range: .week, vendor: vendor, now: now, modelOrder: order, book: book, light: true)
            guard !Task.isCancelled else { return nil }
            let (plan, untracked) = calculatePlan()
            let scopedToday = week.buckets.last?.totals ?? Totals()
            // The system status item and monthly comparison keep their all-source scope.
            let allToday = client == nil && vendor == nil ? scopedToday : UsageStore.build(events: global.0,
                              costs: global.1, savings: global.2, metas: [:], range: .today, vendor: nil, now: now,
                              modelOrder: order, book: book, light: true).totals
            let scopedMonth = range == .month ? snap.totals : UsageStore.build(events: events, costs: costs, savings: savings,
                                               metas: [:], range: .month, vendor: vendor, now: now, modelOrder: order, book: book, light: true).totals
            guard !Task.isCancelled else { return nil }
            let insight = range == .all ? nil : ExplorationSnapshot.changeInsight(events: events, interval: snap.interval, vendor: vendor, now: now)
            guard !Task.isCancelled else { return nil }
            return BuildOutput(insight: insight, snapshot: snap, week: week.buckets, today: allToday,
                               month: UsageStore.budget(events: global.0, costs: global.1, now: now),
                               pulse: UsageStore.pulse(events: events, costs: costs, savings: savings,
                                                       vendor: vendor, now: now),
                               scopedToday: scopedToday, scopedMonth: scopedMonth,
                               plan: plan, untracked: untracked)
        }
        coreWorker = worker
        guard let output = await worker.value, generation == buildGeneration, wanted == revision,
              costedPricingRevision == settings.pricingRevision else { return }
        coreWorker = nil
        if analysisInput?.scope != scope || analysisInput?.interval != output.snapshot.interval
            || analysisInput?.pricingRevision != settings.pricingRevision || self.appliedRevision != wanted {
            recordsGeneration = -1
            flowsGeneration = -1
            executionGeneration = -1
            exploration = ExplorationSnapshot()
            execution = ExecutionSnapshot()
        }
        analysisInput = AnalysisInput(slice: scoped, metas: metas, ledger: ledger, scope: scope, book: input.8,
                                      pricingRevision: settings.pricingRevision, interval: output.snapshot.interval, now: now)
        projectInsight = output.insight
        self.analysisGeneration += 1
        var snapshot = output.snapshot
        snapshot.pricingRevision = settings.pricingRevision
        self.snapshot = snapshot
        if !boost.outstanding.isEmpty { boost.updateProjection(over: snapshot) }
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
        if appliedPricingRevision != settings.pricingRevision {
            settings.publishDisplayBook(input.8)
            appliedPricingRevision = settings.pricingRevision
        }
    }

    /// Only mounted consumers request these products. On rapid navigation SwiftUI
    /// cancels the view task; a detached worker observes the same cancellation.
    func prepareAnalysis(for page: Page) async {
        guard let input = analysisInput, appliedRevision == revision, !Task.isCancelled else { return }
        let generation = analysisGeneration
        if page == .execution || page == .sources {
            guard executionGeneration != generation, await shouldPrepare(.execution, generation: generation) else { return }
            guard executionGeneration != generation else { return }
            let result = await Self.background {
                ExecutionSnapshot.build(ledger: input.ledger, events: input.slice.events, costs: input.slice.costs,
                                        interval: input.interval, vendor: input.scope.vendor, client: input.scope.client)
            }
            guard generation == analysisGeneration, appliedRevision == revision, !Task.isCancelled else { return }
            execution = result
            executionGeneration = generation
            return
        }
        guard page == .requests || page == .flow else { return }
        var prepared = exploration
        if recordsGeneration != generation {
            guard await shouldPrepare(.requests, generation: generation) else { return }
            if recordsGeneration == generation {
                prepared = exploration
            } else {
                prepared = await Self.background {
                    ExplorationSnapshot.recordIndex(events: input.slice.events, costs: input.slice.costs, metas: input.metas,
                        interval: input.interval, vendor: input.scope.vendor, book: input.book, now: input.now, client: input.scope.client)
                }
                guard generation == analysisGeneration, appliedRevision == revision, !Task.isCancelled else { return }
            }
        }
        if page == .flow, flowsGeneration != generation {
            guard await shouldPrepare(.flow, generation: generation), flowsGeneration != generation else { return }
            let records = prepared.records
            let graphs = await Self.background {
                (FlowGraph.build(records: records, metric: .tokens), FlowGraph.build(records: records, metric: .cost))
            }
            guard generation == analysisGeneration, appliedRevision == revision, !Task.isCancelled else { return }
            prepared.tokenFlow = graphs.0
            prepared.costFlow = graphs.1
            flowsGeneration = generation
        } else if recordsGeneration == generation {
            return
        } else {
            flowsGeneration = -1
        }
        exploration = prepared
        recordsGeneration = generation
    }

    /// A rapid return to an unfinished page gives the next navigation a chance to cancel
    /// its abandoned index. The first request for each product and generation starts immediately.
    private func shouldPrepare(_ product: Page, generation: Int) async -> Bool {
        let now = ContinuousClock.now
        let previous = analysisDemand.updateValue((generation, now), forKey: product)
        if let previous, previous.generation == generation,
           let delay = Self.switchDelay(interval: previous.at.duration(to: now), unfinished: true) {
            try? await Task.sleep(for: delay)
        }
        return !Task.isCancelled && generation == analysisGeneration && appliedRevision == revision
    }

    private nonisolated static func background<T: Sendable>(_ operation: @escaping @Sendable () -> T) async -> T {
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    func reviewUsage() async -> UsageInsights? {
        guard let input = analysisInput, appliedRevision == revision else { return nil }
        let catalog = projectCatalog
        let history = settings.observedPrices
        let milestones = projectJournal.milestones
        return await Self.background {
            var result = UsageInsights.build(events: input.slice.events, charges: input.slice.costs,
                ledger: input.ledger, scope: input.scope, book: input.book, period: input.interval,
                now: input.now, catalog: catalog, history: history, milestones: milestones)
            guard !Task.isCancelled else { return nil }
            let tags = Self.projectTags(catalog: catalog, projects: result.year.projects)
            result.year.milestones += tags.filter {
                Calendar.current.isDate($0.date, equalTo: input.now, toGranularity: .year) && $0.date <= input.now
            }
            result.year.milestones.sort { $0.date > $1.date }
            return result
        }
    }

    nonisolated private static func projectTags(catalog: ProjectCatalog, projects: Set<String>) -> [ProjectMilestone] {
        var visited = Set<String>()
        var result: [ProjectMilestone] = []
        for project in catalog.projects.values.sorted(by: { $0.id < $1.id }) {
            if Task.isCancelled { break }
            guard projects.contains(catalog.rootID(project.id)), let git = project.gitDirectory,
                  visited.insert(git).inserted else { continue }
            result += ProjectTags.load(for: project)
        }
        return result
    }

    func weeklyReport() async -> WeeklyReport? {
        guard let input = analysisInput else { return nil }
        let catalog = projectCatalog
        let milestones = projectJournal.milestones
        var result = await Self.background {
            var report = WeeklyReport.build(events: input.slice.events, costs: input.slice.costs, metas: input.metas,
                               vendor: input.scope.vendor, book: input.book, now: input.now)
            let active = Set(report.projectIDs.map(catalog.rootID))
            let marks = milestones + Self.projectTags(catalog: catalog, projects: active)
            report.milestoneCount = marks.filter {
                active.contains(catalog.rootID($0.projectID)) && $0.date >= report.interval.start && $0.date < report.interval.end
            }.count
            return report
        }
        if let client = input.scope.client { result.scope = localizedLabel(client.rawValue) }
        if demo { result.scope += tr(" · 合成演示") }
        return Task.isCancelled ? nil : result
    }

    func analysisRecord(id: String) async -> AnalysisRecord? {
        guard let input = analysisInput else { return nil }
        return await Self.background {
            for (i, event) in input.slice.events.enumerated() {
                if i.isMultiple(of: 512), Task.isCancelled { return nil }
                if event.ledgerID(at: i) == id {
                    return ExplorationSnapshot.record(event, index: i, cost: input.slice.costs[i], metas: input.metas, book: input.book)
                }
            }
            return nil
        }
    }

    func executionSnapshot(for sessionID: String, fullSession: Bool = false, alertClient: Client? = nil) async -> ExecutionSnapshot {
        if let alertClient {
            let ledger = executionLedger
            // The alert timeline only draws compaction marks. It can belong to a different dashboard scope.
            return await Self.background {
                var snapshot = ExecutionSnapshot()
                snapshot.compactions = ledger.compactions.values.filter { $0.threadID == sessionID && (ledger.threads[$0.threadID]?.client ?? .codex) == alertClient }.sorted { $0.date < $1.date }
                return snapshot
            }
        }
        guard let input = analysisInput else { return ExecutionSnapshot() }
        if !fullSession, executionGeneration == analysisGeneration {
            let cached = execution
            return await Self.background { cached.scoped(to: sessionID) }
        }
        return await Self.background {
            let interval = fullSession ? DateInterval(start: .distantPast, end: .distantFuture) : input.interval
            return ExecutionSnapshot.build(ledger: input.ledger, events: input.slice.events, costs: input.slice.costs,
                                           interval: interval, vendor: input.scope.vendor, client: input.scope.client).scoped(to: sessionID)
        }
    }

    func consentHistory(_ query: ConsentHistoryQuery) async -> [ConsentSpan] {
        let ledger = events
        let worker = Task.detached(priority: .utility) { query.resolve(events: ledger) }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    func timeline(for sessionID: String, fullSession: Bool, client: Client? = nil) async -> SessionTimeline {
        // Live alerts have global scope. Their destination always uses the complete client/session pair.
        if let client {
            let input = (events, costs, metas, client == .claudeCode ? compactions : [], settings.priceBook)
            return await Self.background {
                SessionTimeline.build(events: input.0, costs: input.1, metas: input.2, compactions: input.3,
                                      sessionID: sessionID, interval: nil, vendor: nil, book: input.4, client: client)
            }
        }
        let input = (scopedLedger.events, scopedLedger.costs, metas, scope.client == nil ? compactions : [], fullSession ? nil : snapshot.interval, vendorFilter, settings.priceBook)
        return await Self.background {
            SessionTimeline.build(events: input.0, costs: input.1, metas: input.2, compactions: input.3,
                                  sessionID: sessionID, interval: input.4, vendor: input.5, book: input.6)
        }
    }

    func replay(on day: Date, projectID: String? = nil) async -> DayReplay {
        let catalog = projectCatalog
        let input = (scopedLedger.events, executionLedger, scope.client == nil ? compactions : [], vendorFilter, scope.client)
        return await Task.detached(priority: .userInitiated) {
            DayReplay.build(day: day, events: input.0, ledger: input.4.map { input.1.scoped(to: $0) } ?? input.1, compactions: input.2, vendor: input.3, projectID: projectID, catalog: catalog)
        }.value
    }

    /// Share the immutable value snapshot so the HUD can join titles off the main actor.
    func hudSessionMetadata() -> [String: SessionMeta] { metas }

    func filePath(for sessionId: String) -> String? { metas[sessionId]?.file }

    func sessionTitle(_ id: String) -> String {
        let meta = metas[id]
        return meta?.title ?? meta?.firstPrompt ?? tr("未命名会话")
    }

    // MARK: Export

    nonisolated static func csvSessions(_ rows: [SessionRow], currency: Currency) -> String {
        CSVWriter.text { try writeSessions(rows, currency: currency, to: $0) }
    }

    nonisolated static func writeSessions(_ rows: [SessionRow], currency: Currency, to sink: CSVWriter) throws {
        try sink.line(tr("会话,项目,分支,工具,厂商,模型,开始,结束,请求,新输入,缓存写入,缓存读取,输出,总 Token,平均上下文,已计费用(\(currency.rawValue)),完整计价记录数,待核或缺价记录数"))
        let df = ISO8601DateFormatter()
        for s in rows {
            let t = s.totals
            let cells: [String] = [sink.alias(s.id, tr("会话"), original: s.title), sink.alias(s.project, tr("项目")), sink.alias(s.branch ?? "", tr("分支")), s.client.rawValue, s.vendor.label,
                                   s.models.joined(separator: " / "), df.string(from: s.start), df.string(from: s.end),
                                   "\(t.requests)", "\(t.input)", "\(t.cacheWrite)", "\(t.cacheRead)", "\(t.output)",
                                   "\(t.total)", "\(t.avgPrompt)", t.amount.entirelyUnpriced ? "" : String(format: "%.4f", t.cost),
                                   String(t.pricedRecords - t.amount.partialRecords), String(t.unpriced)]
            try sink.line(cells.map(CSVWriter.cell).joined(separator: ","))
        }
    }

    nonisolated static func csvDaily(_ buckets: [Bucket], unit: Calendar.Component, currency: Currency) -> String {
        var lines = [tr("日期,请求,新输入,缓存写入,缓存读取,输出,总 Token,已计费用(\(currency.rawValue)),完整计价记录数,待核或缺价记录数")]
        let df = DateFormatter()
        df.dateFormat = unit == .hour ? "yyyy-MM-dd HH:00" : "yyyy-MM-dd"
        for b in buckets {
            let t = b.totals
            lines.append([df.string(from: b.date), "\(t.requests)", "\(t.input)", "\(t.cacheWrite)", "\(t.cacheRead)",
                          "\(t.output)", "\(t.total)", t.amount.entirelyUnpriced ? "" : String(format: "%.4f", t.cost),
                          String(t.pricedRecords - t.amount.partialRecords), String(t.unpriced)].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    func rangeExport() -> LedgerExport {
        .range(scopedLedger.events, scopedLedger.costs, snapshot.interval, vendorFilter)
    }

    func csvRequests() -> String {
        let export = rangeExport()
        return CSVWriter.text { try export.write(currency: settings.currency, to: $0) }
    }

    nonisolated static func requestCSV(events: [UsageEvent], costs: [LedgerCharge], interval: DateInterval,
                                      vendor: Vendor?, currency: Currency) -> String {
        CSVWriter.text { try LedgerExport.range(events, costs, interval, vendor).write(currency: currency, to: $0) }
    }

    nonisolated static func requestCSV<Rows: Sequence>(rows: Rows, currency: Currency) -> String where Rows.Element == FeedItem {
        CSVWriter.text { try writeRequests(rows, currency: currency, to: $0) }
    }

    nonisolated static func writeRequests<Rows: Sequence>(_ rows: Rows, currency: Currency, to sink: CSVWriter) throws where Rows.Element == FeedItem {
        try sink.line(tr("时间,类型,工具,厂商,模型,会话,项目,分支,上下文,新输入,缓存读取,缓存写入,输出,思考,联网,耗时(ms),推理强度,实际速度,请求速度,费用状态,已计费用(\(currency.rawValue))"))
        let df = ISO8601DateFormatter()
        for r in rows {
            let cells: [String] = [df.string(from: r.date), r.kind.rawValue, r.client.rawValue, r.vendor.label, r.model,
                                   sink.alias(r.sessionId, tr("会话")), sink.alias(r.project, tr("项目")), sink.alias(r.branch ?? "", tr("分支")), "\(r.prompt)", "\(r.input)", "\(r.cacheRead)",
                                   "\(r.cacheWrite)", "\(r.output)", "\(r.thinking)", "\(r.webCalls)",
                                   r.latencyMs.map(String.init) ?? "", r.event?.mode.effort ?? "", r.event?.mode.speed ?? "", r.event?.mode.requestedSpeed ?? "",
                                   r.charge.coverageLabel, r.cost.map { String(format: "%.5f", $0) } ?? ""]
            try sink.line(cells.map(CSVWriter.cell).joined(separator: ","))
        }
    }

    // MARK: Aggregation

    nonisolated static func pulse(events: [UsageEvent], costs: [LedgerCharge], savings: [Double], vendor: Vendor?,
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

    nonisolated static func feedItem(_ e: UsageEvent, index: Int, cost: LedgerCharge, saved: Double) -> FeedItem {
        feedItem(e, id: e.ledgerID(at: index), cost: cost, saved: saved)
    }

    nonisolated static func feedItem(_ e: UsageEvent, id: String, cost: LedgerCharge, saved: Double) -> FeedItem {
        return FeedItem(id: id, date: e.date, client: e.client, vendor: e.vendor, model: Pricing.displayName(e.model),
                 project: e.project, branch: e.branch, sessionId: e.sessionId, prompt: e.promptSize,
                 input: e.input, cacheRead: e.cacheRead, cacheWrite: e.cacheWrite, output: e.output,
                 charge: cost, saved: saved, kind: e.kind, thinking: e.thinking, webCalls: e.webCalls,
                 latencyMs: e.latencyMs, event: e)
    }

    /// Five-hour session and weekly windows for Claude Code traffic on the subscription.
    nonisolated static func planStatus(events: [UsageEvent], costs: [LedgerCharge], hits: [LimitHit], plan: ClaudePlan,
                                       detected: Bool, priceUSD: Double, caps: PlanCaps = PlanCaps(),
                                       billingDay: Int = 1, official: OfficialUsage? = nil,
                                       book: PriceBook, now: Date) -> PlanStatus {
        var status = PlanStatus(plan: plan, detected: detected)
        let fresh = official.flatMap { (0..<3600).contains(now.timeIntervalSince($0.fetchedAt)) ? $0 : nil }
        guard (plan != .api && plan != .auto) || (detected && fresh != nil) else { return status }
        status.monthlyPrice = book.convert(priceUSD > 0 ? priceUSD : plan.monthlyUSD, from: .usd)
        status.lastHit = hits.last
        status.hits = hits.count
        // Fast mode is paid from usage credits. Keep it in the API ledger, outside subscription windows.
        let onPlan = events.indices.filter {
            let event = events[$0]
            return event.client == .claudeCode && event.vendor == .anthropic && !event.usesClaudeFast
        }
        func usage(from: Date, to: Date) -> (Double, Int, Int) {
            var cost = 0.0, tokens = 0, requests = 0
            for i in onPlan where events[i].date >= from && events[i].date <= to {
                cost += costs[i].known ?? 0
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
        if let hit = hits.last(where: { $0.type == "seven_day" }) {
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
        if let o = fresh {
            func apply(_ window: OfficialUsage.Window, length: TimeInterval, estimate: PlanWindow?) -> PlanWindow? {
                if window.resetsAt == nil && (!o.fromDesktop || estimate?.end == nil) {
                    return PlanWindow(start: now, share: window.percent / 100, source: .official)
                }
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
            status.officialFromCLI = o.fromCLI
            if let f = o.fiveHour {
                status.session = apply(f, length: 5 * hour, estimate: status.session) ?? (o.fromDesktop ? status.session : nil)
            }
            if let d = o.sevenDay {
                if let w = apply(d, length: week, estimate: status.week) {
                    status.week = w
                    status.weekResetKnown = w.end != nil
                } else if !o.fromDesktop {
                    status.week = nil
                    status.weekResetKnown = false
                }
            }
            func currentShare(_ window: OfficialUsage.Window?) -> Double? {
                guard let window, window.resetsAt.map({ $0 > now }) ?? true else { return nil }
                return window.percent / 100
            }
            status.opusWeek = currentShare(o.sevenDayOpus)
            status.sonnetWeek = currentShare(o.sevenDaySonnet)
        }
        return status
    }

    /// A connected web account has priority. Choose one local snapshot as a unit, since
    /// the CLI and Desktop may use different accounts even when both run on this Mac.
    static func officialUsage(_ web: OfficialUsage?, samples: [PlanSample], now: Date = .now, cli: OfficialUsage? = nil) -> OfficialUsage? {
        if let web, now.timeIntervalSince(web.fetchedAt) < 3600 { return web }
        if let cli, cli.fetchedAt >= (samples.last?.date ?? .distantPast) { return cli }
        guard let last = samples.last, now.timeIntervalSince(last.date) < 2 * 3600 else { return web }
        func window(_ percent: Double?) -> OfficialUsage.Window? { percent.map { .init(percent: $0, resetsAt: nil) } }
        return OfficialUsage(fiveHour: window(last.fiveHour), sevenDay: window(last.sevenDay), sevenDayOpus: nil,
                             sevenDaySonnet: nil, fetchedAt: last.date, fromDesktop: true)
    }

    /// Rises in the official weekly meter over the last two weeks that the records here can't explain.
    nonisolated static func untrackedQuota(samples: [PlanSample], events: [UsageEvent], costs: [LedgerCharge],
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
                guard e.vendor == .anthropic, !e.usesClaudeFast, e.client == .claudeCode || e.client == .chat else { continue }
                cost += costs[i].known ?? 0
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
    nonisolated static func calendar(events: [UsageEvent], costs: [LedgerCharge], vendor: Vendor?, now: Date) -> [DayCell] {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        let today = cal.startOfDay(for: now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)!.start
        let start = cal.date(byAdding: .weekOfYear, value: -51, to: weekStart)!
        let count = cal.dateComponents([.day], from: start, to: today).day! + 1
        var days = (0..<count).map { DayCell(date: cal.date(byAdding: .day, value: $0, to: start)!) }
        let lo = events.partitioningIndex { $0.date >= start }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        var day = 0
        for i in lo..<events.count {
            if i.isMultiple(of: 512), Task.isCancelled { return [] }
            let e = events[i]
            guard e.date < tomorrow else { break }
            guard vendor == nil || e.vendor == vendor else { continue }
            while day + 1 < count, e.date >= days[day + 1].date { day += 1 }
            days[day].tokens += e.total
            if !e.kind.isHidden { days[day].requests += 1 }
            days[day].amount.add(costs[i])
        }
        return days
    }

    /// Compaction rows and API errors for the snapshot's range.
    nonisolated static func annotate(_ s: inout Snapshot, events: [UsageEvent], costs: [LedgerCharge],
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
            var amount = prev?.amount ?? PricedAmount()
            amount.add(costs[i])
            let title = metas[e.sessionId]?.title ?? metas[e.sessionId]?.firstPrompt ?? tr("未命名会话")
            rows[key] = CompactionRow(id: "\(e.sessionId)|\(e.date.timeIntervalSince1970)", date: e.date, sessionId: e.sessionId,
                                         title: title, project: e.project, trigger: c?.trigger ?? "auto",
                                         preTokens: c?.preTokens ?? 0, postTokens: c?.postTokens ?? 0,
                                         durationMs: c?.durationMs ?? 0, tokens: (prev?.tokens ?? 0) + e.total,
                                         amount: amount,
                                         estimated: (prev?.estimated ?? false) || e.kind == .compactionEstimate)
        }
        s.compactions = rows.values.sorted { $0.date > $1.date }

        guard vendor == nil || vendor == .anthropic else { return }
        let inRange = errors.filter { $0.date >= interval.start && $0.date < interval.end }
        s.errorCount = inRange.count
        s.errorKinds = Dictionary(grouping: inRange, by: \.category).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
    }

    nonisolated static func budget(events: [UsageEvent], costs: [LedgerCharge], now: Date) -> MonthBudget {
        let cal = Calendar.current
        let monthInterval = cal.dateInterval(of: .month, for: now)!
        var b = MonthBudget()
        b.daysInMonth = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        b.daysElapsed = cal.component(.day, from: now)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        b.monthKey = f.string(from: now)

        var perDay = [PricedAmount](repeating: PricedAmount(), count: b.daysInMonth)
        // Resolve calendar boundaries once per contiguous day instead of
        // converting the timestamp of every request during a live refresh.
        var day: DateInterval?
        var slot = 0
        for (i, e) in events.enumerated() where e.date >= monthInterval.start && e.date <= now {
            if day == nil || e.date < day!.start || e.date >= day!.end {
                day = cal.dateInterval(of: .day, for: e.date)
                slot = cal.component(.day, from: e.date) - 1
            }
            let charge = costs.indices.contains(i) ? costs[i] : .unknown
            perDay[slot].add(charge)
            if SubscriptionValue.includes(e) { b.byClient[e.client, default: PricedAmount()].add(charge) }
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
    nonisolated static func build(events: [UsageEvent], costs: [LedgerCharge], savings: [Double],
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
            for i in plo..<lo {
                if i.isMultiple(of: 512), Task.isCancelled { return s }
                guard vendor == nil || events[i].vendor == vendor else { continue }
                p.add(events[i], cost: costs[i], saved: savings[i])
            }
            s.previous = p
        }

        var bucketIndex = 0
        var cursor = s.interval.start
        let lastBucket = s.unit == .hour ? min(s.interval.end, now) : s.interval.end
        while cursor < lastBucket {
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
            if i.isMultiple(of: 256), Task.isCancelled { return s }
            let e = events[i]
            guard vendor == nil || e.vendor == vendor else { continue }
            let c = costs[i], sv = savings[i]
            if !light { s.availableClients.insert(e.client) }
            s.totals.add(e, cost: c, saved: sv)
            if let boostStart, e.date >= boostStart, e.kind == .request, !e.recordID.isEmpty {
                s.boostBasis[e.recordID] = BoostBasis(tokens: e.total, cost: c)
            }

            // Both inputs are chronological. The actual calendar boundaries above
            // preserve DST changes and avoid a calendar lookup for every receipt.
            while bucketIndex + 1 < s.buckets.count, e.date >= s.buckets[bucketIndex + 1].date { bucketIndex += 1 }
            if e.date < cursor {
                s.buckets[bucketIndex].add(e, cost: c, saved: sv, light: light)
            }
            if light { continue }

            days.insert(s.unit == .day ? s.buckets[bucketIndex].date : cal.startOfDay(for: e.date))
            let parts = cal.dateComponents([.weekday, .hour, .minute], from: e.date)
            let weekday = ((parts.weekday ?? 1) + 5) % 7
            let cell = weekday * 48 + (parts.hour ?? 0) * 2 + ((parts.minute ?? 0) >= 30 ? 1 : 0)
            s.heat[cell].tokens += e.total
            s.heat[cell].requests += 1
            s.heat[cell].amount.add(c)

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
            let title = named ?? meta?.firstPrompt ?? (v.5 == .claudeCode ? tr("未命名会话") : v.5.rawValue + tr(" 会话"))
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
