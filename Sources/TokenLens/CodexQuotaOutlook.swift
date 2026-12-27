import SwiftUI

/// Used below measured quota in the dashboard and menu. Only data revisions rebuild the trend.
struct CodexQuotaOutlook: View {
    let report: ReportedQuota
    let window: CodexQuota.Window
    let now: Date
    var compact = false
    var expanded = false
    var explainsForecast = true
    var menu = false
    var hudCountdown: Bool?
    var hudFaceTitle: String?
    @Environment(\.locale) private var locale
    @Environment(\.dashboardColumns) private var columns
    @Environment(UsageStore.self) private var store
    @ViewState private var local = CodexOutlookSlot()
    @ViewState private var wake: Date = .distantPast

    private var slot: CodexOutlookSlot {
        guard report.supportsCodexWork, window.minutes == 10_080 else { return local }
        return store.weeklyOutlooks[report.id + "." + window.id] ?? local
    }

    private struct PresentedReading: Equatable {
        let measured: Double
        let estimate: Double?
        let boost: Bool
        let estimateDigits: Int?
        let state: AppDiagnostics.WeeklyState
        let direct: Bool
        let observed: Date
        let reset: Date?
    }

    private struct Revision: Equatable {
        let reading: CodexQuotaDisplay.Reading
        let history: Int
        let holding: Bool
        let boosted: Bool
    }

    // Only animate successive estimates for the same account and reset cycle.
    private struct ReadoutScope: Hashable {
        let root: String
        let account: String?
        let pool: String
        let window: String
        let minutes: Int?
        let resetAnchor: Date?
    }

    var body: some View {
        let snapshot = report.snapshot
        let direct = store.currentAccountLimits
        let accountSnapshot = direct?.buckets.first(where: { $0.id == report.id && $0.snapshot.accountKey == snapshot.accountKey })?.snapshot
        let lastDirect = accountSnapshot?.observedAt
        let window = snapshot.anchoredWeeklyWindow(self.window, accountSnapshot: accountSnapshot)
        let official = accountSnapshot?.windows.first {
            $0.id == window.id && $0.minutes == window.minutes && CodexQuota.Window.sameReset($0.resetsAt, window.resetsAt)
        }
        let input = CodexQuotaDisplay.Reading(root: store.quotaRoot, account: snapshot.accountKey, pool: report.id,
                                              window: window, observed: snapshot.observedAt,
                                              direct: report.direct, lastDirect: lastDirect, lastDirectUsed: official?.usedPercent,
                                              isShared: report.isShared)
        let slot = self.slot
        let next = slot.display?.receiving(input, at: .now) ?? CodexQuotaDisplay(input)
        let visible = next.reading
        let boosted = visible.isAccountWeekly && store.boost.enabled
        let preparation = slot[boosted]
        let localUsage = store.codexLocalUsageAt(for: report)
        let asOf = max(now, wake, min(Date.now, max(input.observed, localUsage ?? .distantPast)))
        let clock = max(asOf, Date.now)
        let key = Revision(reading: input, history: store.codexQuotaRevision, holding: next.pending != nil, boosted: boosted)
        return Group {
            if !visible.window.expired(at: clock), let reset = visible.window.resetsAt {
                let reading = preparation.readout(for: visible, at: clock, fallback: boosted ? slot[false] : nil)
                let forecast = reading.forecast
                let paceWindow = store.settings.quotaPaceWindow
                let estimate = reading.estimate
                let syncing = preparation.syncing(reading: visible, revision: key.history)
                let computing = reading.computing
                let highPrecision = boosted && !reading.ordinary && estimate?.showsFractionalRemaining == true
                let rawLabel = forecast.unattributedUsage != nil ? tr("额外消耗 · 以实测为准") :
                    forecast.atMeasurement && !syncing ? tr("已与实测同步") :
                    forecast.calibrationLabel(at: clock, computing: computing, syncing: syncing)
                let recovery = slot.display.map { visible.window.usedPercent < $0.reading.window.usedPercent } ?? false
                let urgent = forecast.unattributedUsage != nil || !visible.isAccountWeekly || recovery || estimate != nil || forecast.waitingReason == .staleMeasurement ||
                    forecast.estimate.map { clock >= $0.validUntil } == true
                let message = slot.message.updating(estimate == nil ? rawLabel : "", reading: visible, anchor: next.resetAnchor,
                                                    at: clock, immediate: urgent, computing: computing)
                let label = message.text
                let deadline = [estimate?.validUntil, reading.bridgeDeadline,
                                message.deadline].compactMap { $0 }.filter { $0 > asOf }.min()
                let state: AppDiagnostics.WeeklyState = next.pending != nil ? .checking :
                    input.observed < visible.observed ? .older : reading.bridged ? .bridged :
                    estimate != nil ? .estimated : .reason(forecast, at: clock, computing: computing, syncing: syncing)
                let places = estimate.map {
                    QuotaNumberPlaces(measured: visible.window.remainingPercent, estimate: $0, locale: locale, boosted: highPrecision)
                }
                let presented = PresentedReading(measured: visible.window.remainingPercent, estimate: places?.displayedValue,
                    boost: boosted, estimateDigits: places?.fractionCount, state: state, direct: visible.direct,
                    observed: visible.observed, reset: visible.window.resetsAt)
                let summary = visible.isAccountWeekly && !expanded
                let inline = summary && !menu && report.snapshot.windows.count == 1 && columns?.inlineContext == true
                let scope = ReadoutScope(root: visible.root, account: visible.account, pool: visible.pool,
                                         window: visible.window.id, minutes: visible.window.minutes, resetAnchor: next.resetAnchor)
                Group {
                    if let hudFaceTitle {
                        let value = places ?? QuotaNumberPlaces(measured: visible.window.remainingPercent, estimate: nil, locale: locale)
                        HUDQuotaFace(title: hudFaceTitle, label: value.label, percent: value.displayedValue,
                                     reset: reset, countdown: hudCountdown ?? true,
                                     icon: highPrecision ? "bolt.fill" : "gauge.with.dots.needle.50percent")
                    } else {
                        QuotaWindowLayout(inline: inline, compact: compact) {
                            CodexQuotaGauge(window: visible.window, now: clock, measuredAt: visible.observed, estimate: estimate,
                                            showsCalibration: report.supportsCodexWork && visible.window.minutes == 10_080,
                                            boostEnabled: store.boost.enabled, showsHundredths: highPrecision,
                                            calibrationLabel: label,
                                            compact: compact, showDetails: expanded,
                                            pacing: visible.pacingReading(anchor: next.resetAnchor), hudCountdown: hudCountdown)
                                .id(scope)
                        } context: {
                            // Reuse the LIVE expiry boundary so an open, idle panel loses its
                            // scenario on time without polling the account or the ledger.
                            TimelineView(.explicit(forecast.refreshDates(at: clock, paceWindow: paceWindow))) { _ in
                                let clock = max(asOf, Date.now)
                                let projection = reading.projection(for: visible, at: clock, paceWindow: paceWindow)
                                if summary {
                                    let evidence = WeeklyReadingSummary(window: visible.window, now: clock,
                                                                        estimate: estimate, calibration: label)
                                    WeeklyReadingContext(summary: evidence, reset: reset, inline: inline, boosted: boosted,
                                        hasOutlook: projection.hasContent && (projection.outcome != .exhausted || !inline)) {
                                        content(projection, at: clock)
                                    }
                                } else if projection.hasContent {
                                    content(projection, at: clock)
                                } else if hudCountdown == nil && !expanded && report.snapshot.windows.count > 1 {
                                    QuotaResetCaption(reset: reset)
                                }
                            }
                            .id(scope)
                            .id(paceWindow)
                            if expanded {
                                if let pending = next.pending {
                                    Text(tr("最新日志剩余 ") + Fmt.percent(pending.reading.window.remainingPercent / 100, digits: 0) + tr(" · 正在核对并发回报"))
                                        .font(.mono(10.5)).foregroundStyle(.secondary)
                                } else if let extra = forecast.unattributedUsage {
                                    let amount = extra.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(1)))
                                    Text(estimate?.usesHistoricalRate == true
                                         ? tr("约 \(amount) 个百分点来自未核对的消耗。暂用上周期初估，不预测用尽时间。")
                                         : tr("约 \(amount) 个百分点无法与本机请求对应，已暂停估算。"))
                                        .font(.mono(10.5)).foregroundStyle(.secondary)
                                } else if let fit = forecast.estimate {
                                    Text(calibrationDetail(fit))
                                        .font(.mono(10.5)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .onChange(of: message, initial: true) {
                    if slot.message != message { slot.message = message }
                }
                .task(id: deadline) {
                    guard let deadline else { return }
                    do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
                    wake = max(.now, deadline)
                }
                .onChange(of: presented, initial: true) {
                    if visible.isAccountWeekly, !store.isDemo {
                        store.diagnostics?.weekly(measured: presented.measured, estimate: presented.estimate,
                                                  state: presented.state.rawValue, direct: presented.direct, observed: presented.observed,
                                                  reset: presented.reset, surface: menu ? "menu" : "dashboard", boost: presented.boost,
                                                  estimateDigits: presented.estimateDigits)
                    }
                }
            } else {
                CodexQuotaGauge(window: visible.window, now: clock, measuredAt: visible.observed,
                                compact: compact, showDetails: expanded)
            }
        }
        .onChange(of: next, initial: true) {
            if slot.display != next {
                slot.select(visible)
                slot.display = next
            }
        }
        .task(id: next.pending?.until) {
            guard let candidate = next.pending, !visible.isAccountWeekly ||
                    candidate.reading.point.isRapidWeeklyDip(after: visible.point) else { return }
            let until = candidate.until
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) } catch { return }
            guard let current = slot.display, let pending = current.pending, pending.until == until else { return }
            slot.display = current.receiving(pending.reading, at: max(until, .now))
        }
        .task(id: key) {
            await prepare(key, for: next, accountSnapshot: accountSnapshot, at: asOf)
        }
    }

    private func calibrationDetail(_ fit: CodexQuotaEstimate) -> String {
        let counts = tr("校准 \(fit.intervals) 段 · 验证 \(fit.validationIntervals) 段")
        guard let error = fit.validationError else { return counts }
        return counts + tr(" · 加权偏差 ") + error.formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(2))) + tr(" 个百分点")
    }

    private func prepare(_ key: Revision, for next: CodexQuotaDisplay, accountSnapshot: CodexQuota?, at asOf: Date) async {
        let input = key.reading, visible = next.reading, window = input.window
        guard !Task.isCancelled, !key.holding, input == visible, !window.expired(at: asOf), window.resetsAt != nil else { return }
        // Reattaching a cached dashboard restarts view tasks. A still-valid fit of the
        // same ledger revision and official reading already contains the requested result.
        let slot = self.slot
        if slot[key.boosted].hasCurrentEstimate(for: input, revision: key.history, at: asOf) { return }
        async let readings = store.codexQuotaReadings()
        async let evidence = store.codexQuotaWorkEvidence(for: report)
        let data = await (readings, evidence)
        guard !Task.isCancelled, store.codexQuotaRevision == key.history, store.quotaRoot == input.root,
              slot.display?.reading == input else { return }
        guard let work = data.1 else {
            slot[key.boosted].receive(nil, for: input, resetAnchor: next.resetAnchor, revision: key.history)
            return
        }
        let worker = Task.detached(priority: .utility) { [report, window] in
            CodexQuotaForecast.build(report: report, window: window, root: input.root,
                                     readings: data.0, work: work, at: .now, accountSnapshot: accountSnapshot, boosted: key.boosted)
        }
        let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, store.codexQuotaRevision == key.history, store.quotaRoot == input.root,
              slot.display?.reading == input else { return }
        slot[key.boosted].receive(result, for: input, resetAnchor: next.resetAnchor, revision: key.history)
    }

    @ViewBuilder
    private func content(_ projection: CodexQuotaForecast.Projection, at now: Date) -> some View {
        // Preserve the histogram and its refresh deadline while the ETA changes.
        let scenario: QuotaPaceLine.Scenario? = switch projection.outcome {
        case .beforeReset(let end): .until(end)
        case .atReset(let remaining): .throughReset(remaining)
        default: nil
        }
        if projection.outcome == .exhausted {
            Label(tr("本窗口已用尽"), systemImage: "hourglass.bottomhalf.filled").font(.mono(10))
        } else if projection.comparison != nil || scenario != nil {
            pace(scenario, projection, at: now)
        } else if projection.outcome == .steady {
            Label(tr("近期额度持平"), systemImage: "equal").font(.mono(10))
        }
    }

    private func pace(_ scenario: QuotaPaceLine.Scenario?, _ projection: CodexQuotaForecast.Projection,
                      at now: Date) -> some View {
        let allowance = projection.budget.map {
            let unit = (window.resetsAt?.timeIntervalSince(now) ?? 0) < 3_600 ? tr("到重置可用 ")
                : projection.budgetUnit >= 86_400 ? tr("日均可用 ") : tr("每小时可用 ")
            return unit + Fmt.percent($0 / 100, digits: 1)
        }
        let basis: String
        if let rate = projection.rate, let duration = projection.rateDuration {
            let speed = (rate * 3600).formatted(.number.locale(AppLanguage.displayLocale).precision(.fractionLength(0...2)))
            let method = projection.weightedRate ? tr("加权平均") : tr("平均")
            basis = tr("按近 ") + Fmt.duration(duration) + method + tr("，每小时消耗 ") + speed + tr(" 个百分点")
        } else {
            basis = scenario == nil ? tr("还没有足够的额度变化来推算用尽时间。") : tr("按当前估余推算")
        }
        return VStack(alignment: .leading, spacing: 3) {
            QuotaPaceLine(comparison: projection.comparison, scenario: scenario, now: now, basis: basis,
                          horizons: projection.horizons, detailHorizons: projection.detailHorizons,
                          placement: .codex(window, among: report.snapshot.windows, at: now))
            if expanded && explainsForecast {
                Text(basis + (allowance.map { " · " + $0 } ?? ""))
                    .font(.mono(10.5)).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

/// Keep one gauge alive while changing the arrangement. In the wide case
/// the two context rows occupy the space to the right of the 192 pt meter.
struct QuotaWindowLayout<Gauge: View, Context: View>: View {
    let inline: Bool
    let compact: Bool
    @ViewBuilder let gauge: () -> Gauge
    @ViewBuilder let context: () -> Context

    var body: some View {
        let layout = inline ? AnyLayout(HStackLayout(spacing: 22))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: compact ? 7 : 9))
        layout {
            gauge().frame(width: inline ? 192 : nil, alignment: .leading)
            context()
        }
        // ViewThatFits measures ideal width before the pace label can shorten.
        // A longer ETA must not push the entire set of controls to a new row.
        .frame(idealWidth: inline ? 404 : (compact ? 192 : nil), maxWidth: .infinity, alignment: .leading)
    }
}

/// The two weekly presentations share their accepted reading across popover and page lifetimes.
@MainActor @Observable
final class CodexOutlookSlot {
    var display: CodexQuotaDisplay?
    private var ordinary = CodexOutlookPreparation()
    private var boost = CodexOutlookPreparation()

    subscript(boosted: Bool) -> CodexOutlookPreparation {
        get { boosted ? boost : ordinary }
        set {
            if boosted { boost = newValue } else { ordinary = newValue }
        }
    }

    func select(_ reading: CodexQuotaDisplay.Reading) {
        ordinary.select(reading)
        boost.select(reading)
    }

    var message = CodexOutlookMessage()
}

/// A soft diagnostic must persist for a short time before it replaces another.
struct CodexOutlookMessage: Equatable {
    private var scope: CodexQuotaDisplay.Reading?
    private var anchor: Date?
    private var candidate: String?
    private var transient = false
    private(set) var deadline: Date?
    private(set) var text = ""

    func updating(_ label: String, reading: CodexQuotaDisplay.Reading, anchor: Date?, at now: Date,
                  immediate: Bool = false, computing: Bool = false) -> Self {
        var next = self
        let sameScope = scope.map { reading.sameCycle(as: $0, anchor: self.anchor) } ?? false
        if sameScope, text == label, candidate == nil, transient == computing { return self }
        if immediate || text.isEmpty || (transient && !computing) || !sameScope {
            next.scope = reading
            next.anchor = anchor
            next.text = label
            next.transient = computing
            next.candidate = nil
            next.deadline = nil
        } else if label == text {
            next.candidate = nil
            next.deadline = nil
        } else if label == candidate {
            if let deadline, now >= deadline {
                next.text = label
                next.candidate = nil
                next.deadline = nil
            }
        } else {
            // A refresh that is still computing supplies no new reason to display.
            if computing { return self }
            next.candidate = label
            next.deadline = now.addingTimeInterval(15)
        }
        return next
    }
}

/// A pending snapshot is distinct from a completed calculation with no usable work.
/// Keep the last completed result available only to compatible readings.
struct CodexOutlookPreparation {
    private var completed: (reading: CodexQuotaDisplay.Reading, anchor: Date?, revision: Int, value: CodexQuotaForecast)?
    private var pending: (reading: CodexQuotaDisplay.Reading, revision: Int)?
    // Keep the original receipt time and validity. Repeated polls cannot renew a held fraction.
    private var lastFit: (reading: CodexQuotaDisplay.Reading, anchor: Date?, forecast: CodexQuotaForecast)?
    private(set) var bridgeDeadline: Date?

    /// A pending ledger revision is not a different balance. The number and its
    /// time projection must use the same validated estimate throughout a refresh.
    struct Readout: Equatable {
        let forecast: CodexQuotaForecast
        let estimate: CodexQuotaEstimate?
        let computing: Bool
        let ordinary: Bool
        let bridged: Bool
        let bridgeDeadline: Date?

        func projection(for reading: CodexQuotaDisplay.Reading, at now: Date, paceWindow: QuotaPaceWindow = .short) -> CodexQuotaForecast.Projection {
            forecast.projection(window: reading.window, observed: reading.observed, now: now,
                                remainingEstimate: estimate?.remaining, paceWindow: paceWindow)
        }
    }

    func readout(for reading: CodexQuotaDisplay.Reading, at now: Date,
                 fallback: Self? = nil) -> Readout {
        let current = forecast(for: reading)
        let previous = previousEstimate(for: reading, at: now)
        // Preserve the original activity timestamp during a corroborating integer step.
        // A finished calculation (including a negative result) takes precedence.
        let carried = previous == nil ? nil : lastFit?.forecast
        let ordinary = current == nil && carried == nil ? fallback?.forecast(for: reading) : nil
        let forecast = current ?? carried ?? ordinary ?? .empty
        let estimate = previous ?? forecast.estimate?.displayable(against: reading.window.remainingPercent, at: now)
        return Readout(forecast: forecast, estimate: estimate, computing: current == nil,
                       ordinary: ordinary != nil, bridged: previous != nil || (ordinary != nil && estimate != nil),
                       bridgeDeadline: previous == nil ? nil : bridgeDeadline)
    }

    func previousEstimate(for reading: CodexQuotaDisplay.Reading, at now: Date) -> CodexQuotaEstimate? {
        guard forecast(for: reading)?.unattributedUsage == nil, forecast(for: reading)?.estimate == nil, let fit = lastFit, let estimate = fit.forecast.estimate,
              reading.isAccountWeekly, reading.sameCycle(as: fit.reading, anchor: fit.anchor),
              reading.observed >= fit.reading.observed, reading.window.remainingPercent > 0,
              !reading.window.expired(at: now) else { return nil }
        let step = reading.window.usedPercent - fit.reading.window.usedPercent
        // A new whole-percent measurement may corroborate the previously inferred tenth.
        // Allow that handoff only when the estimate lies just below the new measurement.
        guard step == 0 || (step == 1 && (0...0.5).contains(reading.window.remainingPercent - estimate.remaining)),
              now < (bridgeDeadline ?? reading.observed.addingTimeInterval(CodexQuotaForecast.Point.weeklyDipGrace))
        else { return nil }
        return estimate.displayable(against: reading.window.remainingPercent, at: now)
    }

    func forecast(for reading: CodexQuotaDisplay.Reading) -> CodexQuotaForecast? {
        guard let completed, reading.allowsForecast(from: completed.reading, anchor: completed.anchor) else { return nil }
        return completed.value
    }

    func syncing(reading: CodexQuotaDisplay.Reading, revision: Int) -> Bool {
        pending?.reading == reading && pending?.revision == revision
    }

    func hasCurrentEstimate(for reading: CodexQuotaDisplay.Reading, revision: Int, at now: Date) -> Bool {
        guard let completed, completed.revision == revision, completed.reading == reading,
              let validUntil = completed.value.estimate?.validUntil else { return false }
        return now < validUntil
    }

    mutating func select(_ reading: CodexQuotaDisplay.Reading) {
        if let lastFit, !reading.allowsForecast(from: lastFit.reading, anchor: lastFit.anchor) {
            if previousEstimate(for: reading, at: reading.observed) == nil {
                self.lastFit = nil
                bridgeDeadline = nil
            } else if bridgeDeadline == nil {
                bridgeDeadline = reading.observed.addingTimeInterval(CodexQuotaForecast.Point.weeklyDipGrace)
            }
        }
        if let completed, !reading.allowsForecast(from: completed.reading, anchor: completed.anchor) { self.completed = nil }
        if let pending, !reading.sameCycle(as: pending.reading, anchor: pending.reading.window.resetsAt) { self.pending = nil }
    }

    mutating func receive(_ value: CodexQuotaForecast?, for reading: CodexQuotaDisplay.Reading, resetAnchor: Date?, revision: Int) {
        if let value {
            completed = (reading, resetAnchor, revision, value)
            pending = nil
            if value.unattributedUsage != nil {
                lastFit = nil
                bridgeDeadline = nil
            } else if let fit = value.estimate, reading.isAccountWeekly, fit.showsFractionalRemaining {
                lastFit = (reading, resetAnchor, value)
                bridgeDeadline = nil
            } else if let fit = lastFit, value.estimate == nil,
                      value.atMeasurement || value.waitingReason == .awaitingConfirmedWork || value.waitingReason == .smallChange,
                      let activity = value.lastActivity, let lastWork = fit.forecast.estimate?.lastWork, activity >= lastWork,
                      previousEstimate(for: reading, at: reading.observed) != nil {
                if bridgeDeadline == nil { bridgeDeadline = reading.observed.addingTimeInterval(CodexQuotaForecast.Point.weeklyDipGrace) }
            } else {
                lastFit = nil
                bridgeDeadline = nil
            }
        } else {
            pending = (reading, revision)
        }
    }
}

extension CodexQuotaForecast {
    func refreshDates(at now: Date, paceWindow: QuotaPaceWindow) -> [Date] {
        let dates = StatusDot.refreshDates(last: lastActivity, presentedAt: now)
        guard let expiry = dates.last else { return dates }
        let samples = paceWindow == .automatic ? [shortComparison, horizons.short, horizons.long] : [shortComparison]
        var deadlines = paceWindow == .long ? [] : samples.compactMap { $0?.validUntil }
        if let limit = weeklyPace?.validUntil { deadlines.append(limit) }
        if paceWindow == .long, pointsPerSecond == nil, shortComparison?.recentRateIsReliable == true,
           let limit = shortComparison?.validUntil { deadlines.append(limit) }
        let changes = deadlines.filter { $0 > now && $0 < expiry }
        return changes.isEmpty ? dates : Set(dates + changes).sorted()
    }

    /// A fitted estimate can be withheld by validation. Show that decision separately
    /// from a genuinely missing calibration or an in-flight first load.
    func calibrationLabel(at date: Date, computing: Bool, syncing: Bool = false) -> String {
        if syncing { return tr("正在同步请求记录") }
        if computing { return tr("正在计算估余") }
        if let estimate {
            if date >= estimate.validUntil { return tr("等待新读数") }
            return !estimate.beatsBaseline || estimate.workWeight < 0.6 ? tr("回测偏差较大") : tr("等待更清晰的变化")
        }
        switch waitingReason {
        case .insufficientSteps: return tr("正在积累额度样本")
        case .awaitingConfirmedWork: return tr("暂无已记账的新请求")
        case .smallChange: return tr("新增用量尚小")
        case .unmatchedWork: return tr("缺少相似请求样本")
        case .unstableCalibration: return tr("消耗率波动较大")
        case .unreliableValidation: return tr("回测偏差较大")
        case .staleMeasurement: return tr("等待新读数")
        case nil: return tr("额度样本不足")
        }
    }
}
