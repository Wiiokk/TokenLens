import SwiftUI

/// Used below measured quota in the dashboard and menu. Only data revisions rebuild the trend.
struct CodexQuotaOutlook: View {
    let report: ReportedQuota
    let window: CodexQuota.Window
    let now: Date
    var compact = false
    var expanded = false
    @Environment(UsageStore.self) private var store
    @ViewState private var prepared: (scope: Scope, window: CodexQuota.Window, observed: Date, direct: Bool, forecast: CodexQuotaForecast)?

    /// Keep the previous trend while a new observation of this cycle is being processed.
    private struct Scope: Hashable {
        let root: String
        let account: String?
        let pool: String
        let window: String
        let minutes: Int?
        let reset: Date?
    }
    private struct Revision: Equatable {
        let scope: Scope
        let observation: Date
        let used: Double
        let direct: Bool
        let history: Int
    }

    @ViewBuilder var body: some View {
        // A newly appended record can be newer than the enclosing minute timeline's last tick.
        let localUsage = store.codexLocalUsageAt(for: report)
        let activityDate = max(report.snapshot.observedAt, localUsage ?? .distantPast)
        let asOf = max(now, min(Date.now, activityDate))
        if !window.expired(at: asOf), window.resetsAt != nil {
            let scope = Scope(root: store.quotaRoot, account: report.snapshot.accountKey, pool: report.id,
                              window: window.id, minutes: window.minutes, reset: window.resetsAt)
            let key = Revision(scope: scope, observation: report.snapshot.observedAt, used: window.usedPercent,
                               direct: report.direct, history: store.codexQuotaRevision)
            // A newly measured value (including an explicit refresh at the same percentage)
            // immediately owns the main number. No old estimate crosses that calibration.
            let previous = prepared.flatMap { entry in
                entry.scope == scope && entry.observed == key.observation && entry.direct == key.direct && entry.window.usedPercent == key.used
                    ? entry.forecast : nil
            }
            let forecast = previous ?? .empty
            let estimate = forecast.estimate.flatMap { asOf < $0.validUntil ? $0 : nil }
            let projection = forecast.projection(window: window, observed: key.observation, now: asOf,
                                                 remainingEstimate: estimate?.remaining)
            VStack(alignment: .leading, spacing: 4) {
                CodexQuotaGauge(window: window, now: asOf, measuredAt: key.observation, estimate: estimate, compact: compact)
                content(forecast, projection, at: asOf)
                if expanded, let estimate {
                    Text("参考 " + String(estimate.intervals) + " 段相近用量 · 已计 " + String(estimate.requests) + " 次本机请求")
                        .font(.mono(9)).foregroundStyle(.secondary)
                        .help("最近计入 " + estimate.lastWork.formatted(date: .abbreviated, time: .standard)
                              + "。缓存、输出构成或其他设备的用量会影响估算。")
                } else if expanded {
                    Text("有相似的已校准请求和新用量后，这里会显示本地估余。")
                        .font(.mono(9)).foregroundStyle(.secondary)
                }
            }
            .task(id: key) {
                async let readings = store.codexQuotaReadings()
                async let work = store.codexQuotaWork(for: report)
                let input = await (readings, work)
                guard !Task.isCancelled else { return }
                let worker = Task.detached(priority: .utility) { [report, window] in
                    CodexQuotaForecast.build(report: report, window: window, root: scope.root,
                                             readings: input.0, work: input.1, at: .now)
                }
                let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { return }
                prepared = (scope, window, key.observation, key.direct, result)
            }
        } else {
            CodexQuotaGauge(window: window, now: asOf, measuredAt: report.snapshot.observedAt, compact: compact)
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
        case .beforeReset(let end): end <= now ? "估计接近用尽" : "约 " + Self.duration(end.timeIntervalSince(now)) + "后用尽"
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
            if expanded { Text(detail).font(.mono(9)).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .help(detail)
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
                             allowance: String?) -> String {
        if case .exhausted = projection.outcome { return "已用比例来自最近一次额度观测，重置后等待新值。" }
        guard projection.outcome != nil, let rate = forecast.pointsPerSecond else {
            let note = forecast.sampleCount >= 3 ? "近期变化太小、观测跨度不足或读数已过期。" : "正在积累本周期的同账户观测。"
            return note + "可用节奏按当前显示的剩余额度均摊至重置。"
        }
        let unit = projection.budgetUnit
        let speed = (rate * unit).formatted(.number.precision(.fractionLength(1)))
        let pace = "近 " + Self.duration(forecast.duration) + " · " + String(forecast.sampleCount) + " 次有效观测 · 净耗 " +
            speed + (unit >= 86_400 ? " 点/天" : " 点/小时")
        let scenario: String
        if case .beforeReset(let end) = projection.outcome {
            scenario = "。保持近期速度，预计在 " + Fmt.quotaResetText(end) + " 用尽。"
        } else {
            scenario = "。按近期速度继续使用时推算。"
        }
        return pace + (allowance.map { " · " + $0 } ?? "") + scenario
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
