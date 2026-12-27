import SwiftUI
import Charts

struct QuotaHistoryView: View {
    let provider: HomeProvider
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var days = 7
    @ViewState private var history: QuotaHistoryData?
    @ViewState private var recoveryMarks: [String: [String: WindowRecoveryMarks]] = [:]
    @ViewState private var source = ""
    @ViewState private var window = ""
    @ViewState private var showCounts = false
    @ViewState private var hovered: Date?
    @ViewState private var pinned: Date?
    @FocusState private var chartFocused: Bool
    private var cursor: Date? { pinned ?? hovered }
    @ViewState private var interval = DateInterval()
    @ViewState private var loadedScope: HistoryScope?

    private struct HistoryScope: Equatable {
        let provider: HomeProvider
        let days: Int
        let root: String
        let account: String?
        let enabled: Bool
        var webScope: String?
    }
    private struct Revision: Equatable {
        let scope: HistoryScope
        let ledger: Int
        let quota: Int
        let official: Date?
        let cli: Date?
    }

    private var historyScope: HistoryScope {
        if provider == .antigravity {
            return .init(provider: provider, days: days, root: store.settings.antigravityPath, account: store.antigravityQuota?.accountKey,
                         enabled: store.settings.antigravityEnabled)
        }
        if provider == .claude {
            return .init(provider: provider, days: days, root: ClaudeCodeQuota.profile.path,
                         account: store.account.cliQuota?.account, enabled: store.settings.claudeEnabled,
                         webScope: store.account.chatScope)
        }
        let codex = provider == .chatgpt
        return .init(provider: provider, days: days, root: codex ? store.quotaRoot : "",
                     account: codex ? (store.currentAccountLimits?.accountKey ?? store.reportedQuotas.first?.snapshot.accountKey) : nil,
                     enabled: codex ? store.settings.codexEnabled : store.settings.claudeEnabled)
    }

    private func range(endingAt end: Date) -> DateInterval {
        if days == 1 { return DateInterval(start: end.addingTimeInterval(-86400), end: end) }
        let start = Calendar.current.date(byAdding: .day, value: 1 - days, to: Calendar.current.startOfDay(for: end))!
        return DateInterval(start: start, end: end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Label((provider == .chatgpt ? "ChatGPT / Codex" : provider.label) + tr(" 额度时间线"), systemImage: "gauge.with.dots.needle.33percent").font(.title3.weight(.semibold))
                Spacer()
                GlassSegments(tr("时间范围"), selection: $days, values: [1, 7, 30, 90]) { $0 == 1 ? tr("24 小时") : tr("\($0) 天") }
                .fixedSize()
                Button(tr("完成")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .fixedSize()
            }
            if let history, loadedScope == historyScope {
                if history.readings.isEmpty && history.counts.isEmpty {
                    if let cards = history.resetCards { CodexResetCardHistoryView(history: cards.history) }
                    ContentUnavailableView(tr("当前时段没有额度快照"), systemImage: "clock",
                                           description: Text(tr("选择更长的时段，或在数据源检查本地记录。")))
                } else {
                    if !history.counts.isEmpty && !history.readings.isEmpty {
                        GlassSegments(tr("额度单位"), selection: $showCounts, values: [false, true]) { $0 ? tr("剩余额度数") : tr("已用百分比") }.fixedSize()
                    }
                    if !history.counts.isEmpty && (showCounts || history.readings.isEmpty) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("剩余额度数")).font(.caption).foregroundStyle(.secondary)
                            Table(history.counts) {
                                TableColumn(tr("观测时间")) { Text(Fmt.stamp($0.date)) }
                                TableColumn(tr("额度窗口"), value: \.label)
                                TableColumn(tr("剩余")) { Text($0.remaining.formatted()).monospacedDigit() }
                                TableColumn(tr("预定重置")) { Text($0.reset.map { Fmt.stamp($0) } ?? "—") }
                                TableColumn(tr("来源"), value: \.source)
                            }
                        }
                    } else { charts(history) }
                }
            } else { LensLoadingStatus(tr("历史读数")).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .padding(20).frame(width: 716, height: provider == .chatgpt ? 538 : 492, alignment: .topLeading)
        .onChange(of: historyScope) {
            clearSelection()
            source = ""
            window = ""
        }
        .task(id: Revision(scope: historyScope, ledger: store.analysisGeneration,
                           quota: provider == .chatgpt ? store.codexQuotaRevision : 0,
                           official: provider == .claude ? store.account.usage?.fetchedAt : nil,
                           cli: provider == .claude ? store.account.cliQuota?.observed : provider == .antigravity ? store.antigravityQuota?.observed : nil)) {
            let requested = historyScope
            let range = range(endingAt: .now)
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("历史读数"), since: loadStarted) }
            let result = await store.quotaHistory(for: provider, interval: range, hourly: days == 1)
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .utility) { WindowRecoveryMarks.index(result) }
            let marks = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, requested == historyScope else { return }
            loadedScope = requested
            interval = range
            history = result
            recoveryMarks = marks
        }
    }

    @ViewBuilder private func charts(_ data: QuotaHistoryData) -> some View {
        let sources = data.series.keys.sorted()
        let currentSource = data.series[source] == nil ? (data.latestSource ?? "") : source
        let byWindow = data.series[currentSource] ?? [:]
        let windows = byWindow.keys.sorted {
            let lhs = byWindow[$0]?.points.first?.minutes ?? 0, rhs = byWindow[$1]?.points.first?.minutes ?? 0
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        // On opening, match the pool and window visible in the collapsed allowance card.
        let preferred = provider == .chatgpt ? store.reportedQuotas.first : nil
        let matching = preferred.flatMap { report in
            windows.first { key in
                guard let point = byWindow[key]?.points.last, let first = report.snapshot.windows.first else { return false }
                return point.poolID == report.id && point.window == first.id && point.minutes == first.minutes
            }
        }
        let currentWindow = byWindow[window] == nil ? (matching ?? windows.first ?? "") : window
        let series = byWindow[currentWindow]
        let marks = recoveryMarks[currentSource]?[currentWindow]
        let cards = data.resetCards.flatMap { $0.scope == currentSource ? $0.history : nil }
        let selected = series?.nearest(to: cursor)
        let domain = interval.start...interval.end
        let resets = series?.resets ?? []
        HStack {
            if sources.count > 1 {
                Picker(tr("来源"), selection: Binding(get: { currentSource }, set: { source = $0; clearSelection() })) {
                    ForEach(sources, id: \.self) { key in
                        if let r = data.series[key]?.values.first?.points.first { Text(sourceLabel(r)).tag(key) }
                    }
                }.fixedSize()
            } else if let r = series?.points.last {
                Label(sourceLabel(r), systemImage: "person.crop.circle")
                    .font(.caption).foregroundStyle(.secondary).help(sourceLabel(r))
            }
            Picker(tr("额度窗口"), selection: Binding(get: { currentWindow }, set: { window = $0; clearSelection() })) {
                ForEach(windows, id: \.self) { key in
                    if let label = byWindow[key]?.label { Text(label).tag(key) }
                }
            }.fixedSize()
            Spacer()
            RollingNumber(tr("\(series?.points.count ?? 0) 次观测"), value: Double(series?.points.count ?? 0)).font(.caption).foregroundStyle(.secondary)
        }.controlSize(.small)
        if let cards {
            CodexResetCardHistoryView(history: cards)
        }
        HStack(alignment: .firstTextBaseline) {
            RollingNumber(selected.map { Fmt.percent($0.used / 100, digits: 1) } ?? "—", value: selected?.used).font(.mono(27, weight: .semibold))
            Text(tr("已用")).font(.caption).foregroundStyle(.secondary)
            Spacer()
            if pinned != nil {
                Button { clearSelection() } label: { Label(tr("回到最新"), systemImage: "pin.slash") }
                    .controlSize(.small)
            }
            if let selected {
                let origin = provider == .antigravity ? (selected.direct == true ? tr("CLI 账户查询 · ") : tr("CLI 状态栏 · "))
                    : selected.poolID == nil ? "" : selected.direct == true ? tr("账户直读 · ") : tr("本机快照 · ")
                Text(origin + Fmt.stamp(selected.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        if let changes = series?.replenishment {
            QuotaChangeSummary(changes: changes, marks: marks) { date in
                pinned = date
                chartFocused = true
            }.id([currentSource, currentWindow])
        }
        Chart {
            ForEach(series?.trace ?? []) { sample in
                let r = sample.reading
                let recovery = marks?.byObservation[r.date]
                LineMark(x: .value(tr("观测"), r.date), y: .value(tr("已用 %"), r.used),
                         series: .value(tr("连续观测"), sample.run))
                    .interpolationMethod(.stepEnd)
                    .lineStyle(StrokeStyle(lineWidth: 1.4))
                    .foregroundStyle(Palette.accent.opacity(0.65))
                if recovery != .official && recovery != .inferred {
                    PointMark(x: .value(tr("观测"), r.date), y: .value(tr("已用 %"), r.used))
                        .symbol(recovery?.shape ?? .circle)
                        .symbolSize(recovery != nil ? 28 : 10)
                        .foregroundStyle(recovery?.color ?? Palette.accent)
                }
            }
            // Account-linked changes remain visible even when the regular trace is downsampled.
            ForEach(marks?.cardPoints ?? []) { point in
                PointMark(x: .value(tr("恢复观测"), point.date), y: .value(tr("已用 %"), point.used))
                    .symbol(point.cause.shape).symbolSize(58).foregroundStyle(point.cause.color)
                    .accessibilityLabel(localizedLabel(point.cause.rawValue))
            }
            ForEach(resets, id: \.self) { d in
                RuleMark(x: .value(tr("重置"), d)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .foregroundStyle(Palette.series(6).opacity(0.75))
            }
            if let selected {
                if cursor != nil {
                    RuleMark(x: .value(tr("所选观测"), selected.date))
                        .foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                }
                PointMark(x: .value(tr("选中"), selected.date), y: .value(tr("已用 %"), selected.used))
                    .symbol(marks?.byObservation[selected.date]?.shape ?? .circle)
                    .symbolSize(60).foregroundStyle(marks?.byObservation[selected.date]?.color ?? Palette.accent)
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: [0, 50, 100]) { v in
            AxisGridLine().foregroundStyle(.secondary.opacity(0.16))
            AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").frame(width: 38, alignment: .trailing) }
        } }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: domain)
        .chartXAxis { timeAxis }
        .chartOverlay { proxy in inspector(proxy, series: series) }
        .frame(height: 145)
        .focusable().focused($chartFocused)
        .onKeyPress(.leftArrow) { move(series, forward: false) }
        .onKeyPress(.rightArrow) { move(series, forward: true) }
        .onKeyPress(.escape) {
            guard pinned != nil else { return .ignored }
            clearSelection()
            return .handled
        }
        .help(tr("悬停查看读数，点击固定，左右键逐次查看"))
        .accessibilityLabel(tr("额度观测，左右键查看相邻读数"))

        HStack {
            Label(tr("实测"), systemImage: "circle.fill").foregroundStyle(Palette.accent)
            ForEach(marks?.legend ?? [], id: \.self) { cause in
                Label(localizedLabel(cause.rawValue), systemImage: cause.symbol).foregroundStyle(cause.color)
            }
            if !resets.isEmpty { Label(tr("预定重置"), systemImage: "line.diagonal").foregroundStyle(Palette.series(6)) }
            Spacer()
            if let reset = selected?.reset { Text(tr("窗口重置 ") + Fmt.stamp(reset)) }
        }.font(.caption).foregroundStyle(.secondary)
        Divider()
        Text(provider == .chatgpt ? tr("同期本机项目活动 · 全部 Codex 账户") : provider == .antigravity ? tr("同期本机项目活动 · Antigravity 所有模型") : tr("同期本机项目活动")).font(.subheadline.weight(.semibold))
        let activityUnit: Calendar.Component = days == 1 ? .hour : .day
        Chart(data.activity) { a in
            if let bucket = Calendar.current.dateInterval(of: activityUnit, for: a.date),
               let visible = bucket.intersection(with: interval), visible.duration > 0 {
                let inset = visible.duration * 0.12
                RectangleMark(xStart: .value(tr("开始"), visible.start.addingTimeInterval(inset)),
                              xEnd: .value(tr("结束"), visible.end.addingTimeInterval(-inset)),
                              yStart: .value(tr("请求"), 0), yEnd: .value(tr("请求"), a.requests))
                    .foregroundStyle(Palette.series(2).opacity(0.72))
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 2)) { v in
            AxisGridLine(); AxisValueLabel { Text(Fmt.compact(v.as(Double.self) ?? 0)).frame(width: 38, alignment: .trailing) }
        } }
        .chartXScale(domain: domain)
        .chartXAxis { timeAxis }
        .chartOverlay { proxy in inspector(proxy, series: nil) }
        .frame(height: 63)
        let date = cursor ?? selected?.date ?? interval.end
        let activity = data.activity.first { Calendar.current.isDate($0.date, equalTo: date, toGranularity: activityUnit) }
        let projects = (activity?.projects ?? [:]).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3)
        HStack(spacing: 8) {
            Text(date, format: days == 1 ? .dateTime.month().day().hour() : .dateTime.month().day()).fixedSize()
            if projects.isEmpty { Text(tr("暂无已记录请求")) }
            ForEach(projects, id: \.key) { project in
                Text("·").accessibilityHidden(true)
                HStack(spacing: 3) {
                    Text(project.key).lineLimit(1).truncationMode(.middle)
                    Text(tr("\(project.value) 次")).fixedSize()
                }
                .help(project.key + tr(" · \(project.value) 次"))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private var timeAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { value in
            if let date = value.as(Date.self) {
                let position = date.timeIntervalSince(interval.start) / max(1, interval.duration)
                let anchor: UnitPoint = position > 0.92 ? .topTrailing : position < 0.08 ? .topLeading : .top
                AxisGridLine()
                AxisValueLabel(centered: false, anchor: anchor) {
                    Text(date, format: days == 1 ? .dateTime.hour() : .dateTime.month(.defaultDigits).day())
                        .monospacedDigit()
                }
            }
        }
    }

    private func clearSelection() {
        hovered = nil
        pinned = nil
    }

    private func move(_ series: QuotaSeries?, forward: Bool) -> KeyPress.Result {
        guard let next = series?.adjacent(to: series?.nearest(to: cursor)?.date, forward: forward) else { return .ignored }
        pinned = next.date
        return .handled
    }

    /// Resolve the pointer inside the plot, excluding axis labels and chart padding.
    private func inspector(_ proxy: ChartProxy, series: QuotaSeries?) -> some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let plot = geometry[anchor]
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard pinned == nil else { return }
                        var next: Date?
                        if case let .active(point) = phase, plot.contains(point),
                           let date: Date = proxy.value(atX: point.x - plot.minX) {
                            next = series?.nearest(to: date)?.date ?? date
                        }
                        if next != hovered { hovered = next }
                    }
                    .onTapGesture { point in
                        guard plot.contains(point), let date: Date = proxy.value(atX: point.x - plot.minX) else { return }
                        let selected = series?.nearest(to: date)?.date ?? date
                        let sameBucket = series == nil && pinned.map {
                            Calendar.current.isDate($0, equalTo: date, toGranularity: days == 1 ? .hour : .day)
                        } == true
                        pinned = pinned == selected || sameBucket ? nil : selected
                        hovered = pinned == nil ? nil : selected
                        chartFocused = true
                    }
            }
        }
    }

    private func sourceLabel(_ r: QuotaReading) -> String {
        if store.isDemo { return tr("演示账户") }
        if r.source == "Antigravity CLI", r.account == nil { return tr("Antigravity CLI · 账户标识未上报") }
        let name = URL(fileURLWithPath: r.source).lastPathComponent
        let origin = r.source.hasPrefix("/") ? name + " " + String(LedgerIndex.key(r.source).prefix(4)) : name
        return origin + (r.account.map { " · " + String($0.prefix(6)) } ?? tr(" · 账户未知"))
    }
}

enum QuotaRecoveryCause: String, CaseIterable, Sendable {
    case official = "官方已兑换"
    case inferred = "疑似用卡"
    case other = "其他额度恢复"
    case cycle = "周期重置"

    var color: Color {
        switch self {
        case .official: Palette.series(2)
        case .inferred: Palette.series(1)
        case .other: Palette.series(6)
        case .cycle: .secondary
        }
    }

    var shape: BasicChartSymbolShape {
        switch self {
        case .official: .diamond
        case .inferred: .triangle
        case .other: .square
        case .cycle: .circle
        }
    }

    var symbol: String {
        switch self {
        case .official: "diamond.fill"
        case .inferred: "triangle.fill"
        case .other: "square.fill"
        case .cycle: "circle.fill"
        }
    }
}

/// Resolve evidence once per history revision, before a pointer starts scrubbing the chart.
struct WindowRecoveryMarks: Sendable {
    struct CardPoint: Identifiable, Sendable {
        var id: Date { date }
        let date: Date
        let used: Double
        let cause: QuotaRecoveryCause
    }
    var byObservation: [Date: QuotaRecoveryCause] = [:]
    var cardPoints: [CardPoint] = []
    var legend: [QuotaRecoveryCause] = []

    static func index(_ data: QuotaHistoryData) -> [String: [String: Self]] {
        data.series.mapValues { windows in
            windows.compactMapValues { series in
                guard !series.replenishmentObservations.isEmpty, let changes = series.replenishment,
                      let point = series.points.first else { return nil }
                let cards = data.resetCards.flatMap { CodexQuota.supportsCodexWork(point.poolID) && $0.scope == point.scope ? $0.history : nil }
                var marks = Self()
                for event in changes.events {
                    if Task.isCancelled { return nil }
                    let cause: QuotaRecoveryCause
                    if event.kind == .cycleReset {
                        cause = .cycle
                    } else if cards?.sawRedemption(between: event.previousDate, and: event.observedAt) == true {
                        cause = .official
                    } else if cards?.sawInferredRedemption(between: event.previousDate, and: event.observedAt) == true {
                        cause = .inferred
                    } else {
                        cause = .other
                    }
                    marks.byObservation[event.observedAt] = cause
                    if (cause == .official || cause == .inferred), let sample = series.nearest(to: event.observedAt) {
                        marks.cardPoints.append(CardPoint(date: sample.date, used: sample.used, cause: cause))
                    }
                }
                let present = Set(marks.byObservation.values)
                marks.legend = QuotaRecoveryCause.allCases.filter { present.contains($0) }
                return marks
            }
        }
    }
}

private struct QuotaChangeSummary: View {
    let changes: QuotaReplenishment
    let marks: WindowRecoveryMarks?
    let inspect: (Date) -> Void
    @ViewState private var showingDetails = false

    var body: some View {
        HStack(spacing: 18) {
            metric(tr("观测消耗"), changes.consumed)
            metric(tr("观测净补回"), changes.restored)
            Spacer()
            Button { showingDetails.toggle() } label: {
                HStack(spacing: 4) {
                    Text(tr("变动记录"))
                    Text("\(changes.events.count)").monospacedDigit()
                    Image(systemName: "chevron.right")
                }
            }
            .controlSize(.small)
            .disabled(changes.events.isEmpty)
            .popover(isPresented: $showingDetails, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("窗口额度变动")).font(.headline)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(changes.events.reversed()) { event in
                                Button {
                                    inspect(event.observedAt)
                                    showingDetails = false
                                } label: {
                                    eventRow(event).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(tr("在图中定位确认快照"))
                            }
                        }
                    }
                    .frame(height: min(295, CGFloat(changes.events.count) * 76))
                }
                .padding(14).frame(width: 390)
            }
        }
        .font(.caption)
        .help(tr("按当前窗口已观测的变化累计，单位为百分点。观测之间的额外消耗和补回可能未被记录。"))
    }

    private func metric(_ label: String, _ value: Double) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            if changes.hasCoverage {
                Text(value.formatted(.number.precision(.fractionLength(0...2))) + tr(" 个百分点"))
                    .fontWeight(.semibold).monospacedDigit()
            } else {
                Text("—").accessibilityLabel(tr("可比观测不足"))
            }
        }
    }

    private func eventRow(_ event: QuotaReplenishment.Event) -> some View {
        let cause = marks?.byObservation[event.observedAt] ?? (event.kind == .cycleReset ? .cycle : .other)
        let title: String
        switch event.kind {
        case .cycleReset: title = tr("周期重置")
        case .earlyReset: title = tr("提前重置")
        case .inCycleRecovery: title = tr("窗口内补回")
        case .observedRecovery: title = tr("额度补回 · 新周期待定")
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).fontWeight(.semibold)
                if event.points > 0 {
                    Text(tr("净补回 ") + event.points.formatted(.number.precision(.fractionLength(0...2))) + tr(" 个百分点"))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(Fmt.stamp(event.date)).monospacedDigit()
            }
            HStack {
                Text(tr("已用 \(Fmt.percent(event.beforeUsed / 100)) → \(Fmt.percent(event.afterUsed / 100))"))
                Spacer()
                Text(event.evidence == .direct ? tr("账户直读") : tr("连续快照佐证"))
            }
            Text(tr("快照 ") + event.previousDate.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second())
                 + " → " + event.observedAt.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second()))
                .monospacedDigit().foregroundStyle(.secondary)
            if event.kind != .cycleReset {
                switch cause {
                case .official: Label(tr("同期官方已兑换"), systemImage: cause.symbol).foregroundStyle(cause.color)
                case .inferred: Label(tr("疑似用卡 · 库存和额度同步变化"), systemImage: cause.symbol).foregroundStyle(cause.color)
                default: Text(tr("其他额度恢复 · 原因未披露")).foregroundStyle(.secondary)
                }
            }
            Divider()
        }
        .font(.caption)
    }
}
