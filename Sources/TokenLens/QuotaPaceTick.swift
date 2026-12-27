import SwiftUI

extension UsageStore {
    /// Only a provider-supplied deadline can establish the start of a window.
    /// Desktop snapshots sometimes display a locally inferred reset instead.
    func claudePacingReading(_ window: PlanWindow?) -> QuotaReading? {
        guard let window, window.source == .official, !plan.officialFromDesktop,
              let end = window.end, let observed = plan.officialAt, let share = window.share else { return nil }
        let weekly = end.timeIntervalSince(window.start) == 604_800
        guard weekly ? plan.weekResetKnown : end.timeIntervalSince(window.start) == 18_000 else { return nil }
        let cli = plan.officialFromCLI
        let accountKey = cli ? account.cliQuota?.account : account.chatScope
        let synchronized = cli ? account.cliQuota?.observed == observed : account.usage?.fetchedAt == observed
        return QuotaReading(source: cli ? "Claude Code CLI" : "claude.ai", account: synchronized ? accountKey : nil,
                            window: weekly ? "seven_day" : "five_hour", minutes: weekly ? 10_080 : 300,
                            date: observed, used: share * 100, reset: end)
    }
}

extension CodexQuotaDisplay.Reading {
    func pacingReading(anchor: Date?) -> QuotaReading {
        QuotaReading(source: root, account: account, window: window.id, minutes: window.minutes,
                     date: observed, used: window.usedPercent, reset: anchor ?? window.resetsAt, poolID: pool, direct: direct)
    }
}

/// The dashboard and menu may ask for several meters at once. Share the same
/// background read, retain only compact hourly weights and never rescan requests.
private actor QuotaPaceCache {
    static let shared = QuotaPaceCache()
    typealias Series = QuotaPaceBenchmark.Series
    typealias Profile = QuotaPaceBenchmark.Profile

    enum Origin: Hashable {
        case codex(String, String)
        case claudeWeb(String)
        case claudeCLI(String)
        case antigravity(String, String?)
    }

    struct Key: Hashable {
        let origin: Origin
        let calendar: Calendar
        let today: Date
        let refresh: Int
    }

    struct Request: Hashable {
        let series: Series
        let reset: Date
        let key: Key

        @MainActor init?(_ reading: QuotaReading, store: UsageStore, now: Date) {
            guard let series = Series(reading), let reset = reading.reset, !store.isDemo else { return nil }
            self.series = series
            self.reset = reset
            let origin: Origin
            switch reading.source {
            case "claude.ai": origin = .claudeWeb(series.account)
            case "Claude Code CLI": origin = .claudeCLI(series.account)
            case "Antigravity CLI": origin = .antigravity(store.settings.antigravityPath, store.antigravityQuota?.tier)
            default:
                guard reading.source == store.quotaRoot, reading.poolID != nil else { return nil }
                origin = .codex(reading.source, series.account)
            }
            let calendar = Calendar.current
            key = Key(origin: origin, calendar: calendar, today: calendar.startOfDay(for: now),
                      refresh: Int(now.timeIntervalSinceReferenceDate / 21_600))
        }
    }

    private var tasks: [Key: Task<[Series: Profile], Never>] = [:]

    func schedule(for request: Request, store: UsageStore) async -> QuotaPaceBenchmark.Schedule? {
        guard !Task.isCancelled else { return nil }
        let key = request.key
        let task: Task<[Series: Profile], Never>
        if let saved = tasks[key] {
            task = saved
        } else {
            tasks = tasks.filter { $0.key.refresh == key.refresh && $0.key.today == key.today }
            if tasks.count >= 8, let oldest = tasks.keys.first { tasks[oldest] = nil }
            task = Task.detached(priority: .utility) {
                guard let start = key.calendar.date(byAdding: .day, value: -28, to: key.today) else { return [:] }
                let range = DateInterval(start: start, end: key.today)
                let rows: [QuotaReading]
                switch key.origin {
                case .codex(let root, _):
                    guard await store.quotaRoot == root else { return [:] }
                    rows = await store.codexPacingReadings(since: start)
                case .claudeWeb(let account):
                    rows = WebQuotaHistory.observations(in: range, account: account)
                case .claudeCLI(let account):
                    let file = ClaudeCodeQuota.file(for: ClaudeCodeQuota.profile)
                    rows = ClaudeCodeQuota.history(beside: file, account: account, in: range)
                case .antigravity(let root, let tier):
                    let file = AntigravityQuota.file(root: root)
                    rows = CLIQuotaJournal.read(AntigravityQuota.self, beside: file, in: range)
                        .filter { $0.tier == tier }.flatMap { $0.historyReadings().percentages }
                }
                return Profile.fit(rows, before: key.today, calendar: key.calendar)
            }
            tasks[key] = task
        }
        guard let profile = await task.value[request.series], !Task.isCancelled else { return nil }
        return QuotaPaceBenchmark.Schedule(profile: profile, end: request.reset, calendar: key.calendar)
    }
}

extension View {
    func quotaPaceTick(_ reading: QuotaReading?, remaining: Double, now: Date, details: Bool) -> some View {
        modifier(QuotaPaceTick(reading: reading, remaining: remaining, now: now, details: details))
    }
}

/// A marker lives in the meter's 0...1 coordinate space. It is independent
/// of how the leading numeric readout rounds its measured or estimated value.
enum QuotaWarningMark: Int {
    case low = 20
    case critical = 5

    var fraction: Double { Double(rawValue) / 100 }

    init?(reading: QuotaReading?, remaining: Double, now: Date) {
        guard let reading, (0..<3600).contains(now.timeIntervalSince(reading.date)),
              reading.reset.map({ $0 > now }) ?? true, (0..<100).contains(reading.used),
              remaining > 0, remaining <= 0.35 else { return nil }
        self = remaining > 0.20 ? .low : .critical
    }
}

private struct QuotaPaceTick: ViewModifier {
    @Environment(\.pixelLength) private var pixel
    let reading: QuotaReading?
    let remaining: Double
    let now: Date
    let details: Bool

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Keep the actual fill mounted when crossing a threshold so its
            // animation never restarts or moves the adjacent percentage.
            content.overlay {
                if let mark = QuotaWarningMark(reading: reading, remaining: remaining, now: now) {
                    let hint = tr("提醒阈值") + " · " + tr("剩余 ") + Fmt.percent(mark.fraction, digits: 0)
                    GeometryReader { proxy in
                        let x = (proxy.size.width * mark.fraction / pixel).rounded() * pixel
                        Capsule()
                            .fill(mark == .low ? Palette.warning : Palette.critical)
                            .overlay(Capsule().stroke(.background, lineWidth: pixel))
                            .frame(width: 2, height: proxy.size.height + 4)
                            .position(x: x, y: proxy.size.height / 2)
                    }
                    .contentShape(Rectangle().inset(by: -3))
                    .help(hint)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(hint)
                    .transaction { $0.animation = nil }
                }
            }
            if details, let reading, let linear = QuotaPaceBenchmark.target(for: reading, now: now) {
                QuotaPaceReference(reading: reading, remaining: remaining, now: now, linear: linear)
            }
        }
    }
}

/// Mount only with expanded details. Collapsed meters don't construct a
/// history request, subscribe to its dependencies or create a SwiftUI task.
private struct QuotaPaceReference: View {
    @Environment(UsageStore.self) private var store: UsageStore?
    @ViewState private var loaded: (QuotaPaceCache.Request, QuotaPaceBenchmark.Schedule)?
    let reading: QuotaReading
    let remaining: Double
    let now: Date
    let linear: QuotaPaceBenchmark

    var body: some View {
        let request = store.flatMap { QuotaPaceCache.Request(reading, store: $0, now: now) }
        let learned = loaded.flatMap { key, schedule in
            key == request ? QuotaPaceBenchmark.target(for: reading, now: now, schedule: schedule) : nil
        }
        let target = learned ?? linear
        let label = target.days > 0 ? tr("个人配速 · \(target.days) 天") : tr("均匀配速")
        let baseline = tr("参考剩余 \(Fmt.percent(target.remaining))")
        let gap = abs(remaining - target.remaining)
        let points = (gap * 100).formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(1)))
        let status = gap < 0.0005 ? tr("与参考持平") :
            remaining < target.remaining ? tr("低于参考 \(points) 个百分点") : tr("高于参考 \(points) 个百分点")
        let hint = label + " · " + baseline + " · " + status
        Text(hint).font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .task(id: request, priority: .utility) {
                guard !Task.isCancelled, let request, let store else { return }
                let schedule = await QuotaPaceCache.shared.schedule(for: request, store: store)
                guard !Task.isCancelled else { return }
                loaded = schedule.map { (request, $0) }
            }
    }
}
