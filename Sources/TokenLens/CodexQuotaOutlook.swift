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
    @Environment(\.locale) private var locale
    @Environment(UsageStore.self) private var store
    @ViewState private var local = CodexOutlookSlot()
    @ViewState private var wake: Date = .distantPast

    private var slot: CodexOutlookSlot {
        guard report.id == "codex", window.minutes == 10_080 else { return local }
        return store.weeklyOutlooks[window.id] ?? local
    }

    private struct PresentedReading: Equatable {
        let measured: Double
        let estimate: Double?
        let boost: Bool
        let estimateDigits: Int?
        let state: String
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
                                              direct: report.direct, lastDirect: lastDirect, lastDirectUsed: official?.usedPercent)
        let slot = self.slot
        let next = slot.display?.receiving(input, at: .now) ?? CodexQuotaDisplay(input)
        let visible = next.reading
        let boosted = visible.isAccountWeekly && store.boost.enabled
        let preparation = slot[boosted]
        let localUsage = store.codexLocalUsageAt(for: report)
        let asOf = max(now, wake, min(Date.now, max(input.observed, localUsage ?? .distantPast)))
        let key = Revision(reading: input, history: store.codexQuotaRevision, holding: next.pending != nil, boosted: boosted)
        return Group {
            if !visible.window.expired(at: asOf), visible.window.resetsAt != nil {
                let matching = preparation.forecast(for: visible)
                // During the first Boost fit the last ordinary estimate retains its actual
                // precision. An explicit Boost decision always supersedes this handoff.
                let ordinary = boosted && matching == nil ? slot[false].forecast(for: visible) : nil
                let forecast = matching ?? ordinary ?? .empty
                let syncing = preparation.syncing(reading: visible, revision: key.history)
                let computing = matching == nil
                let previous = preparation.previousEstimate(for: visible, at: asOf)
                let estimate = previous ?? forecast.estimate?.displayable(against: visible.window.remainingPercent, at: asOf)
                let retained = estimate != nil && (previous != nil || syncing || ordinary != nil)
                let highPrecision = boosted && (matching != nil || previous != nil) && estimate?.showsFractionalRemaining == true
                let rawLabel = forecast.atMeasurement && !syncing ? "已与实测同步" :
                    forecast.calibrationLabel(at: asOf, computing: computing, syncing: syncing)
                let clock = max(asOf, Date.now)
                let recovery = slot.display.map { visible.window.usedPercent < $0.reading.window.usedPercent } ?? false
                let urgent = !visible.isAccountWeekly || recovery || estimate != nil || forecast.waitingReason == .staleMeasurement ||
                    forecast.estimate.map { asOf >= $0.validUntil } == true
                let message = slot.message.updating(estimate == nil ? rawLabel : "", reading: visible, anchor: next.resetAnchor,
                                                    at: clock, immediate: urgent, computing: computing)
                let label = message.text
                let deadline = [estimate?.validUntil, previous.flatMap { _ in preparation.bridgeDeadline },
                                message.deadline].compactMap { $0 }.filter { $0 > asOf }.min()
                let state = next.pending != nil ? "checking_log" : input.observed < visible.observed ? "older_log" :
                    retained ? "last_estimate" : estimate != nil ? "estimated" : label
                let places = estimate.map {
                    QuotaNumberPlaces(measured: visible.window.remainingPercent, estimate: $0, locale: locale, boosted: highPrecision)
                }
                let presented = PresentedReading(measured: visible.window.remainingPercent, estimate: places?.displayedValue,
                    boost: boosted, estimateDigits: places?.fractionCount, state: state, direct: visible.direct,
                    observed: visible.observed, reset: visible.window.resetsAt)
                VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                    CodexQuotaGauge(window: visible.window, now: asOf, measuredAt: visible.observed, estimate: estimate,
                                    showsCalibration: report.id == "codex" && visible.window.minutes == 10_080,
                                    boostEnabled: store.boost.enabled, showsHundredths: highPrecision,
                                    calibrationLabel: label,
                                    syncingRequests: syncing, retainedEstimate: retained,
                                    compact: compact, showDetails: expanded)
                        .id(ReadoutScope(root: visible.root, account: visible.account, pool: visible.pool,
                                         window: visible.window.id, minutes: visible.window.minutes, resetAnchor: next.resetAnchor))
                    // Reuse the LIVE expiry boundary so an open, idle panel loses its
                    // scenario on time without polling the account or the ledger.
                    TimelineView(.explicit(StatusDot.refreshDates(last: forecast.lastActivity, presentedAt: asOf))) { _ in
                        let clock = max(asOf, Date.now)
                        let projection = forecast.projection(window: visible.window, observed: visible.observed,
                                                             now: clock, remainingEstimate: retained ? nil : estimate?.remaining)
                        if projection.outcome != nil {
                            content(forecast, projection, at: clock)
                        }
                    }
                    if expanded {
                        if let pending = next.pending {
                            Text("最新日志剩余 " + Fmt.percent(pending.reading.window.remainingPercent / 100, digits: 0) + " · 正在核对并发回报")
                                .font(.mono(10.5)).foregroundStyle(.secondary)
                        } else if let fit = forecast.estimate {
                            Text("校准 \(fit.intervals) 段 · 验证 \(fit.validationIntervals) 段" +
                                 (fit.validationError.map { " · 加权偏差 " + $0.formatted(.number.precision(.fractionLength(2))) + " 个百分点" } ?? ""))
                                .font(.mono(10.5)).foregroundStyle(.secondary)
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
                                                  state: presented.state, direct: presented.direct, observed: presented.observed,
                                                  reset: presented.reset, surface: menu ? "menu" : "dashboard", boost: presented.boost,
                                                  estimateDigits: presented.estimateDigits)
                    }
                }
            } else {
                CodexQuotaGauge(window: visible.window, now: asOf, measuredAt: visible.observed,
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
            guard !visible.isAccountWeekly, let until = next.pending?.until else { return }
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) } catch { return }
            guard let current = slot.display, let pending = current.pending, pending.until == until else { return }
            slot.display = current.receiving(pending.reading, at: max(until, .now))
        }
        .task(id: key) {
            await prepare(key, for: next, accountSnapshot: accountSnapshot, at: asOf)
        }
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

    private func content(_ forecast: CodexQuotaForecast, _ projection: CodexQuotaForecast.Projection, at now: Date) -> some View {
        let tint: Color = switch projection.outcome {
        case .beforeReset, .exhausted: Palette.series(1)
        case .atReset, .steady: Vendor.openai.color
        case nil: .secondary
        }
        let allowance = projection.budget.map {
            let unit = (window.resetsAt?.timeIntervalSince(now) ?? 0) < 3_600 ? "到重置可用 "
                : projection.budgetUnit >= 86_400 ? "日均可用 " : "每小时可用 "
            return unit + Fmt.percent($0 / 100, digits: 1)
        }
        let headline: String = switch projection.outcome {
        case .beforeReset(let end): end <= now ? "估计接近用尽" : (menu ? "约 " : "按近期用量，约 ") + Self.duration(end.timeIntervalSince(now)) + "后用尽"
        case .atReset(let remaining): "重置前预计余 " + Fmt.percent(remaining / 100, digits: 0)
        case .steady: "近期额度持平"
        case .exhausted: "本窗口已用尽"
        case nil: allowance ?? "等待额度样本"
        }
        let detail = explanation(forecast, projection, allowance: allowance)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if forecast.trace.count >= 3 {
                    QuotaPaceTrace(points: forecast.trace, tint: tint)
                        .frame(width: 28, height: 11).accessibilityHidden(true)
                } else {
                    Image(systemName: "hourglass").font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Text(headline).font(.mono(9.5, weight: .medium))
                    .foregroundStyle(projection.outcome == nil ? .secondary : .primary)
            }
            if expanded && explainsForecast, let detail { Text(detail).font(.mono(10.5)).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .help(detail ?? headline)
        .accessibilityElement(children: .combine)
    }

    private static func duration(_ interval: TimeInterval) -> String {
        let minutes = max(1, Int((interval / 60).rounded()))
        let hours = minutes / 60
        if hours >= 24 {
            return "\(hours / 24) 天" + (hours % 24 == 0 ? "" : " \(hours % 24) 小时")
        }
        if hours == 0 { return "\(minutes) 分钟" }
        return "\(hours) 小时" + (minutes % 60 == 0 ? "" : " \(minutes % 60) 分钟")
    }

    private func explanation(_ forecast: CodexQuotaForecast, _ projection: CodexQuotaForecast.Projection,
                             allowance: String?) -> String? {
        guard projection.outcome != nil, let rate = forecast.pointsPerSecond else { return nil }
        let unit = projection.budgetUnit
        let speed = (rate * unit).formatted(.number.precision(.fractionLength(1)))
        let pace = "近 " + Self.duration(forecast.duration) + " · " + String(forecast.sampleCount) + " 次观测 · 净耗 " +
            speed + (unit >= 86_400 ? " 点/天" : " 点/小时")
        return pace + (allowance.map { " · " + $0 } ?? "")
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
    private var lastFit: (reading: CodexQuotaDisplay.Reading, anchor: Date?, estimate: CodexQuotaEstimate)?
    private(set) var bridgeDeadline: Date?

    func previousEstimate(for reading: CodexQuotaDisplay.Reading, at now: Date) -> CodexQuotaEstimate? {
        guard forecast(for: reading)?.estimate == nil, let fit = lastFit,
              reading.isAccountWeekly, reading.sameCycle(as: fit.reading, anchor: fit.anchor),
              reading.observed >= fit.reading.observed, reading.window.remainingPercent > 0,
              !reading.window.expired(at: now) else { return nil }
        let step = reading.window.usedPercent - fit.reading.window.usedPercent
        // A new whole-percent measurement may corroborate the previously inferred tenth.
        // Allow that handoff only when the estimate lies just below the new measurement.
        guard step == 0 || (step == 1 && (0...0.5).contains(reading.window.remainingPercent - fit.estimate.remaining)),
              now < (bridgeDeadline ?? reading.observed.addingTimeInterval(CodexQuotaForecast.Point.weeklyDipGrace))
        else { return nil }
        return fit.estimate.displayable(against: reading.window.remainingPercent, at: now)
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
            if let fit = value.estimate, reading.isAccountWeekly, fit.showsFractionalRemaining {
                lastFit = (reading, resetAnchor, fit)
                bridgeDeadline = nil
            } else if let fit = lastFit, value.estimate == nil,
                      value.atMeasurement || value.waitingReason == .awaitingConfirmedWork || value.waitingReason == .smallChange,
                      let activity = value.lastActivity, activity >= fit.estimate.lastWork,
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
    /// A fitted estimate can be withheld by validation. Show that decision separately
    /// from a genuinely missing calibration or an in-flight first load.
    func calibrationLabel(at date: Date, computing: Bool, syncing: Bool = false) -> String {
        if syncing { return "正在同步请求记录" }
        if computing { return "正在计算估余" }
        if let estimate {
            if date >= estimate.validUntil { return "等待新读数" }
            return !estimate.beatsBaseline || estimate.workWeight < 0.6 ? "回测偏差较大" : "等待更清晰的变化"
        }
        switch waitingReason {
        case .insufficientSteps: return "正在积累额度样本"
        case .awaitingConfirmedWork: return "暂无已记账的新请求"
        case .smallChange: return "新增用量尚小"
        case .unmatchedWork: return "缺少相似请求样本"
        case .unstableCalibration: return "消耗率波动较大"
        case .unreliableValidation: return "回测偏差较大"
        case .staleMeasurement: return "等待新读数"
        case nil: return "额度样本不足"
        }
    }
}

private struct QuotaPaceTrace: View {
    let points: [CodexQuotaForecast.Point]
    let tint: Color

    var body: some View {
        Canvas { context, size in
            guard let first = points.first, let last = points.last, last.date > first.date else { return }
            let span = last.date.timeIntervalSince(first.date)
            let delta = max(2, last.used - first.used)
            func position(_ point: CodexQuotaForecast.Point) -> CGPoint {
                CGPoint(x: 1 + (size.width - 2) * point.date.timeIntervalSince(first.date) / span,
                        y: size.height - 2 - (size.height - 4) * (point.used - first.used) / delta)
            }
            var path = Path()
            path.move(to: position(first))
            for point in points.dropFirst() { path.addLine(to: position(point)) }
            context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            let end = position(last)
            context.fill(Path(ellipseIn: CGRect(x: end.x - 1.4, y: end.y - 1.4, width: 2.8, height: 2.8)),
                         with: .color(tint))
        }
    }
}
