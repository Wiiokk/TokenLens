import SwiftUI

/// Only a rising, measured subscription meter can establish activity. Desktop
/// history lacks a reset timestamp and local token totals have no quota unit.
struct ClaudeQuotaPace: Equatable, Sendable {
    private static let webPollInterval: TimeInterval = 180
    private static let webPollDeadline: TimeInterval = 300
    let reading: QuotaReading
    let expires: Date
    let comparison: QuotaPaceComparison?
    let shortComparison: QuotaPaceComparison?
    let horizons: QuotaPaceHorizons
    var companionReset: Date?

    /// Only the two account meters are peers. Model-specific weeks stay independent.
    func paired(in snapshot: [QuotaReading]) -> Self {
        var result = self
        result.companionReset = snapshot.first { row in
            row.scope == reading.scope && row.poolID == reading.poolID &&
            ((reading.window == "five_hour" && row.window == "seven_day" && row.minutes == 10_080) ||
             (reading.window == "seven_day" && row.window == "five_hour" && row.minutes == 300)) &&
            (0..<100).contains(row.used) && row.date >= reading.date && (row.reset ?? row.date) > row.date
        }?.reset
        return result
    }

    func placement(at now: Date, mode: QuotaPaceWindow) -> QuotaPacePlacement {
        guard mode == .automatic, let companionReset, companionReset > now else { return .rotating }
        return reading.window == "five_hour" ? .shortOnly : .longOnly
    }

    static func fit(current: QuotaReading, history: [QuotaReading]) -> Self? {
        let web = current.source == "claude.ai"
        let modelWeek = web && (current.window == "seven_day_opus" || current.window == "seven_day_sonnet")
        guard let account = current.account, !account.isEmpty,
              let reset = current.reset, reset > current.date,
              let minutes = current.minutes,
              (current.window == "five_hour" && minutes == 300 ||
               (current.window == "seven_day" || modelWeek) && minutes == 10_080),
              web || current.source == "Claude Code CLI",
              (0..<100).contains(current.used) else { return nil }
        let start = reset.addingTimeInterval(-Double(minutes * 60))
        guard start <= current.date else { return nil }
        var points: [CodexQuotaForecast.Point] = []
        var lastIncrease: Date?
        // Avoid copying the entire journal for every window in the same snapshot.
        for index in 0...history.count {
            let row = index < history.count ? history[index] : current
            guard row.source == current.source, row.account == account,
                  row.window == current.window, row.minutes == minutes,
                  row.date >= start, row.date <= current.date else { continue }
            guard row.reset == reset, (0...100).contains(row.used) else {
                points.removeAll(keepingCapacity: true)
                lastIncrease = nil
                continue
            }
            if let prior = points.last {
                let gap = row.date.timeIntervalSince(prior.date)
                if gap == 0 && row.used == prior.used { continue }
                if gap <= 0 || gap > (web ? webPollDeadline : 900) || row.used < prior.used {
                    points.removeAll(keepingCapacity: true)
                    lastIncrease = nil
                } else if row.used > prior.used {
                    // Web usage arrives by polling every 3–4 minutes. Date the
                    // *confirmation* at the poll so it lasts until the next one.
                    // CLI callbacks use the conservative start of the interval.
                    lastIncrease = web ? row.date : prior.date
                } else if web, let confirmed = lastIncrease, row.date.timeIntervalSince(confirmed) >= webPollInterval {
                    // One full poll without a rise retires the forecast. Extra
                    // manual refreshes cannot extend its lifetime.
                    lastIncrease = nil
                }
            }
            points.append(.init(date: row.date, used: row.used))
        }
        guard let lastIncrease else { return nil }
        let freshness = web ? webPollDeadline : StatusDot.liveWindow
        let expires = min(reset, lastIncrease.addingTimeInterval(freshness))
        guard expires > current.date else { return nil }
        let comparison = QuotaPaceComparison.compare(points)
        return Self(reading: current, expires: expires,
                    comparison: comparison?.recentRateIsReliable == true ? comparison : nil,
                    shortComparison: QuotaPaceComparison.shortTrend(points),
                    horizons: .adaptive(points, now: current.date))
    }

    /// A short burst can be drawn before it supports an exhaustion forecast.
    /// Sparse web polling still uses the longer measured comparison.
    func displayedComparison(at now: Date, mode: QuotaPaceWindow) -> QuotaPaceComparison? {
        guard now >= reading.date, now < expires else { return nil }
        if mode != .long, let shortComparison, shortComparison.current(at: now) { return shortComparison }
        if let comparison, comparison.current(at: now) { return comparison }
        guard mode == .automatic else { return nil }
        return [horizons.short, horizons.long].compactMap { $0 }.first { $0.current(at: now) }
    }

    func scenario(at now: Date) -> QuotaPaceLine.Scenario? {
        guard now >= reading.date, now < expires, let reset = reading.reset,
              let comparison, comparison.current(at: now) else { return nil }
        let rate = comparison.recent / comparison.period
        guard rate.isFinite, rate > 0 else { return nil }
        let remaining = 100 - reading.used
        let end = reading.date.addingTimeInterval(remaining / rate)
        return end < reset ? .until(end) : .throughReset(max(0, remaining - rate * reset.timeIntervalSince(reading.date)))
    }
}

/// A bounded history for all meters, shared by the popover and the dashboard.
/// New statusLine callbacks append to memory without decoding an entire month.
private actor ClaudePaceHistory {
    static let shared = ClaudePaceHistory()
    private var rows: [QuotaReading] = []
    private var latestInput: [QuotaReading] = []
    private var latestResult: [String: ClaudeQuotaPace] = [:]

    func load(_ input: [QuotaReading]) -> [String: ClaudeQuotaPace] {
        guard let latest = input.first, let account = latest.account else { return [:] }
        if input == latestInput { return latestResult }
        let range = DateInterval(start: latest.date.addingTimeInterval(-15_300), end: latest.date)
        let continuous = rows.last.map {
            $0.scope == latest.scope && (0...900).contains(latest.date.timeIntervalSince($0.date))
        } ?? false
        if !continuous {
            let saved: [QuotaReading]
            if latest.source == "claude.ai" {
                saved = WebQuotaHistory.observations(in: range, account: account)
            } else {
                let file = ClaudeCodeQuota.file(for: ClaudeCodeQuota.profile)
                saved = ClaudeCodeQuota.history(beside: file, account: account, in: range)
            }
            guard !Task.isCancelled else { return [:] }
            rows = saved.sorted { $0.date < $1.date }
        }
        rows.removeAll { $0.date < range.start || $0.date >= latest.date }
        var result: [String: ClaudeQuotaPace] = [:]
        for row in input { result[row.window] = ClaudeQuotaPace.fit(current: row, history: rows) }
        rows.append(contentsOf: input)
        if !Task.isCancelled {
            latestInput = input
            latestResult = result
        }
        return result
    }
}

struct ClaudePaceGroup<Content: View>: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var values: [String: ClaudeQuotaPace] = [:]
    var modelWindows = false
    @ViewBuilder let content: (ClaudeQuotaPace?, ClaudeQuotaPace?) -> Content

    private var input: [QuotaReading] {
        let plan = store.plan
        guard !store.isDemo, !plan.officialFromDesktop, plan.officialAt != nil else { return [] }
        if plan.officialFromCLI {
            guard let cli = store.account.cliQuota, cli.account != nil else { return [] }
            return cli.historyReadings()
        }
        guard let usage = store.account.usage, let account = store.account.chatScope else { return [] }
        return WebQuotaHistory.readings(usage, account: account)
    }

    var body: some View {
        let snapshot = input
        // The account publishes first. Keep the previous result for the same
        // account while UsageStore is recomputing the rest of the plan.
        let pending = snapshot.first?.date != store.plan.officialAt
        func matched(_ key: String) -> ClaudeQuotaPace? {
            guard let pace = values[key], let row = snapshot.first(where: { $0.window == key }),
                  row.scope == pace.reading.scope, row.reset == pace.reading.reset,
                  row.date >= pace.reading.date, row.used >= pace.reading.used, row.used < 100 else { return nil }
            return pace.paired(in: snapshot)
        }
        return content(matched(modelWindows ? "seven_day_opus" : "five_hour"),
                       matched(modelWindows ? "seven_day_sonnet" : "seven_day"))
            .task(id: pending ? nil : snapshot, priority: .utility) {
                guard !pending else { return }
                let updated = await ClaudePaceHistory.shared.load(snapshot)
                if !Task.isCancelled { values = updated }
            }
    }
}

struct ClaudePaceReadout: View {
    private struct PaceScope: Hashable {
        let account: String
        let window: String
        let reset: Date?
        let mode: QuotaPaceWindow
    }

    @Environment(UsageStore.self) private var store
    let pace: ClaudeQuotaPace?
    let compact: Bool

    var body: some View {
        let now = Date.now
        if let pace, now < pace.expires {
            let mode = store.settings.quotaPaceWindow
            let horizons = mode == .automatic ? pace.horizons : nil
            let expiry = mode != .long ? pace.shortComparison?.validUntil : nil
            let dates = [expiry, horizons?.short?.validUntil, horizons?.long?.validUntil, pace.expires,
                         mode == .automatic ? pace.companionReset : nil]
            let upcoming = Set(dates.compactMap { $0 }).filter { $0 > now && $0 <= pace.expires }.sorted()
            TimelineView(.explicit([now] + upcoming)) { context in
                let now = max(.now, context.date)
                let comparison = pace.displayedComparison(at: now, mode: mode)
                let sampling = comparison == nil && now >= pace.reading.date && now < pace.expires
                ZStack(alignment: .leading) {
                    if let comparison {
                        let basis = pace.comparison.map {
                            tr("按 Claude 账户近 ") + Fmt.duration($0.period) + tr(" 的额度消耗推算。")
                        } ?? tr("竖柱显示 Claude 账户的实测消耗，时间预测还需要更多连续读数。")
                        QuotaPaceLine(comparison: comparison, scenario: pace.scenario(at: now), now: now,
                                      basis: basis, horizons: horizons, detailHorizons: pace.horizons,
                                      placement: pace.placement(at: now, mode: mode))
                            .id(PaceScope(account: pace.reading.scope, window: pace.reading.windowKey,
                                          reset: pace.reading.reset, mode: mode))
                            .transition(.opacity)
                    } else if sampling {
                        QuotaSamplingHint(kind: .claude, compact: compact)
                    }
                }
                .quotaSamplingTransition(active: sampling)
            }
        }
    }
}
