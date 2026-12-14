import SwiftUI

/// Used below measured quota in the dashboard and menu. Only data revisions rebuild the trend.
struct CodexQuotaOutlook: View {
    let report: ReportedQuota
    let window: CodexQuota.Window
    let now: Date
    var compact = false
    var expanded = false
    var explainsForecast = true
    @Environment(UsageStore.self) private var store
    @ViewState private var display: CodexQuotaDisplay?
    @ViewState private var prepared: (reading: CodexQuotaDisplay.Reading, resetAnchor: Date?, revision: Int, forecast: CodexQuotaForecast)?

    private struct Revision: Equatable {
        let reading: CodexQuotaDisplay.Reading
        let history: Int
        let holding: Bool
    }

    var body: some View {
        let snapshot = report.snapshot
        let direct = store.currentAccountLimits
        let accountSnapshot = direct?.buckets.first(where: { $0.id == report.id })?.snapshot
        let lastDirect = accountSnapshot?.observedAt
        let window = snapshot.anchoredWeeklyWindow(self.window, accountSnapshot: accountSnapshot)
        let input = CodexQuotaDisplay.Reading(root: store.quotaRoot, account: snapshot.accountKey, pool: report.id,
                                              window: window, observed: snapshot.observedAt,
                                              direct: report.direct, lastDirect: lastDirect)
        let next = display?.receiving(input, at: .now) ?? CodexQuotaDisplay(input)
        let visible = next.reading
        let localUsage = store.codexLocalUsageAt(for: report)
        let asOf = max(now, min(Date.now, max(input.observed, localUsage ?? .distantPast)))
        let key = Revision(reading: input, history: store.codexQuotaRevision, holding: next.pending != nil)
        return Group {
            if !visible.window.expired(at: asOf), visible.window.resetsAt != nil {
                let forecast = prepared.flatMap {
                    visible.allowsForecast(from: $0.reading, anchor: $0.resetAnchor) ? $0.forecast : nil
                } ?? .empty
                let newMeasuredStep = prepared.map {
                    visible.sameCycle(as: $0.reading, anchor: $0.resetAnchor)
                        && visible.observed >= $0.reading.observed
                        && visible.window.usedPercent > $0.reading.window.usedPercent
                        && $0.forecast.estimate?.showsFractionalRemaining == true
                } ?? false
                let estimate = forecast.estimate?.displayable(against: visible.window.remainingPercent, at: asOf)
                VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                    CodexQuotaGauge(window: visible.window, now: asOf, measuredAt: visible.observed, estimate: estimate,
                                    separateEstimate: report.id == "codex" && visible.window.minutes == 10_080,
                                    atMeasurement: forecast.atMeasurement || newMeasuredStep,
                                    calibrationLabel: forecast.calibrationLabel(at: asOf, computing: prepared == nil),
                                    compact: compact, showDetails: expanded)
                    // Reuse the LIVE expiry boundary so an open, idle panel loses its
                    // scenario on time without polling the account or the ledger.
                    TimelineView(.explicit(StatusDot.refreshDates(last: forecast.lastActivity, presentedAt: asOf))) { _ in
                        let clock = max(asOf, Date.now)
                        let projection = forecast.projection(window: visible.window, observed: visible.observed,
                                                             now: clock, remainingEstimate: estimate?.remaining)
                        if projection.outcome != nil {
                            content(forecast, projection, at: clock)
                        }
                    }
                    if expanded && explainsForecast {
                        if let pending = next.pending {
                            Text("最新日志剩余 " + Fmt.percent(pending.reading.window.remainingPercent / 100, digits: 0) + " · 正在核对并发回报")
                                .font(.mono(9)).foregroundStyle(.secondary)
                        } else if let fit = forecast.estimate {
                            Text("校准 " + String(fit.intervals) + " 段 · 后续验证 " + String(fit.validationIntervals) + " 段 · 新增 " + String(fit.requests) + " 次请求")
                                .font(.mono(9)).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                CodexQuotaGauge(window: visible.window, now: asOf, measuredAt: visible.observed,
                                compact: compact, showDetails: expanded)
            }
        }
        .onChange(of: next, initial: true) {
            display = next
            if let prior = prepared, !visible.sameCycle(as: prior.reading, anchor: prior.resetAnchor) {
                prepared = nil
            }
        }
        .task(id: next.pending?.until) {
            guard let until = next.pending?.until else { return }
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) } catch { return }
            guard let current = display, let pending = current.pending, pending.until == until else { return }
            display = current.receiving(pending.reading, at: max(until, .now))
        }
        .task(id: key) {
            guard !key.holding, input == visible, !window.expired(at: asOf), window.resetsAt != nil else { return }
            // Reattaching a cached dashboard restarts view tasks. A still-valid fit of the
            // same ledger revision and official reading already contains the requested result.
            if let prepared, prepared.revision == key.history, prepared.reading == input,
               let validUntil = prepared.forecast.estimate?.validUntil, asOf < validUntil { return }
            async let readings = store.codexQuotaReadings()
            async let work = store.codexQuotaWork(for: report)
            let data = await (readings, work)
            guard !Task.isCancelled, store.codexQuotaRevision == key.history else { return }
            let worker = Task.detached(priority: .utility) { [report, window] in
                CodexQuotaForecast.build(report: report, window: window, root: input.root,
                                         readings: data.0, work: data.1, at: .now, accountSnapshot: accountSnapshot)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, store.codexQuotaRevision == key.history else { return }
            prepared = (input, next.resetAnchor, key.history, result)
        }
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
        case .beforeReset(let end): end <= now ? "估计接近用尽" : "按近期用量，约 " + Self.duration(end.timeIntervalSince(now)) + "后用尽"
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
            if expanded && explainsForecast, let detail { Text(detail).font(.mono(9)).foregroundStyle(.secondary) }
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

extension CodexQuotaForecast {
    /// A fitted estimate can be withheld by validation. Show that decision separately
    /// from a genuinely missing calibration or an in-flight first load.
    func calibrationLabel(at date: Date, computing: Bool) -> String {
        if let estimate {
            if date >= estimate.validUntil { return "等待新读数" }
            return estimate.workWeight < 0.6 ? "回测偏差较大" : "等待更清晰的变化"
        }
        switch waitingReason {
        case .insufficientSteps: return "等有效消耗区间"
        case .awaitingConfirmedWork: return "等已确认请求"
        case .unmatchedWork: return "等相近用量样本"
        case .unstableCalibration: return "消耗率波动较大"
        case .unreliableValidation: return "回测偏差较大"
        case .staleMeasurement: return "等待新读数"
        case nil: return computing ? "正在核对" : "等校准样本"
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
