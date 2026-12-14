import SwiftUI
import Charts

struct QuotaHistoryView: View {
    let provider: HomeProvider
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var days = 7
    @ViewState private var history: QuotaHistoryData?
    @ViewState private var source = ""
    @ViewState private var window = ""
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
    }
    private struct Revision: Equatable {
        let scope: HistoryScope
        let ledger: Int
        let quota: Int
        let official: Date?
    }

    private var historyScope: HistoryScope {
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
                Label((provider == .chatgpt ? "ChatGPT / Codex" : provider.label) + " 额度时间线", systemImage: "gauge.with.dots.needle.33percent").font(.title3.weight(.semibold))
                Spacer()
                GlassSegments("时间范围", selection: $days, values: [1, 7, 30, 90]) { $0 == 1 ? "24 小时" : "\($0) 天" }
                .fixedSize()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .fixedSize()
            }
            if let history, loadedScope == historyScope {
                if history.readings.isEmpty {
                    if let cards = history.resetCards { CodexResetCardHistoryView(history: cards.history) }
                    ContentUnavailableView("当前时段没有额度快照", systemImage: "clock",
                                           description: Text("选择更长的时段，或在数据源检查本地记录。"))
                } else {
                    charts(history)
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .padding(20).frame(width: 716, height: provider == .chatgpt ? 538 : 492, alignment: .topLeading)
        .onChange(of: historyScope) {
            clearSelection()
            source = ""
            window = ""
        }
        .task(id: Revision(scope: historyScope, ledger: store.analysisGeneration,
                           quota: provider == .chatgpt ? store.codexQuotaRevision : 0,
                           official: provider == .claude ? store.account.usage?.fetchedAt : nil)) {
            let requested = historyScope
            let range = range(endingAt: .now)
            let result = await store.quotaHistory(for: provider, interval: range, hourly: days == 1)
            guard !Task.isCancelled, requested == historyScope else { return }
            loadedScope = requested
            interval = range
            history = result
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
        let cards = data.resetCards.flatMap { $0.scope == currentSource ? $0.history : nil }
        let selected = series?.nearest(to: cursor)
        let domain = interval.start...interval.end
        let resets = series?.resets ?? []
        HStack {
            if sources.count > 1 {
                Picker("来源", selection: Binding(get: { currentSource }, set: { source = $0; clearSelection() })) {
                    ForEach(sources, id: \.self) { key in
                        if let r = data.series[key]?.values.first?.points.first { Text(sourceLabel(r)).tag(key) }
                    }
                }.fixedSize()
            } else if let r = series?.points.last {
                Label(r.account == nil ? "账户未知" : "当前账户", systemImage: "person.crop.circle")
                    .font(.caption).foregroundStyle(.secondary).help(sourceLabel(r))
            }
            Picker("额度窗口", selection: Binding(get: { currentWindow }, set: { window = $0; clearSelection() })) {
                ForEach(windows, id: \.self) { key in
                    if let label = byWindow[key]?.label { Text(label).tag(key) }
                }
            }.fixedSize()
            Spacer()
            RollingNumber("\(series?.points.count ?? 0) 次观测", value: Double(series?.points.count ?? 0)).font(.caption).foregroundStyle(.secondary)
        }.controlSize(.small)
        if let cards {
            CodexResetCardHistoryView(history: cards)
        }
        HStack(alignment: .firstTextBaseline) {
            RollingNumber(selected.map { Fmt.percent($0.used / 100, digits: 1) } ?? "—", value: selected?.used).font(.mono(27, weight: .semibold))
            Text("已用").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if pinned != nil {
                Button { clearSelection() } label: { Label("回到最新", systemImage: "pin.slash") }
                    .controlSize(.small)
            }
            if let selected { Text((selected.poolID == nil ? "" : selected.direct == true ? "账户直读 · " : "本机快照 · ") + Fmt.stamp(selected.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
        if let changes = series?.replenishment {
            QuotaChangeSummary(changes: changes, cards: series?.points.first?.poolID == "codex" ? cards : nil) { date in
                pinned = date
                chartFocused = true
            }.id([currentSource, currentWindow])
        }
        Chart {
            ForEach(series?.trace ?? []) { sample in
                let r = sample.reading
                let confirmed = series?.replenishmentObservations.contains(r.date) == true
                LineMark(x: .value("观测", r.date), y: .value("已用 %", r.used),
                         series: .value("连续观测", sample.run))
                    .interpolationMethod(.stepEnd)
                    .lineStyle(StrokeStyle(lineWidth: 1.4))
                    .foregroundStyle(Palette.accent.opacity(0.65))
                PointMark(x: .value("观测", r.date), y: .value("已用 %", r.used))
                    .symbolSize(confirmed ? 25 : 10)
                    .foregroundStyle(confirmed ? Palette.series(2) : Palette.accent)
            }
            ForEach(resets, id: \.self) { d in
                RuleMark(x: .value("重置", d)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .foregroundStyle(Palette.series(6).opacity(0.75))
            }
            if let selected {
                if cursor != nil {
                    RuleMark(x: .value("所选观测", selected.date))
                        .foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                }
                PointMark(x: .value("选中", selected.date), y: .value("已用 %", selected.used))
                    .symbolSize(45).foregroundStyle(Palette.accent)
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
        .help("悬停查看读数，点击固定，左右键逐次查看")
        .accessibilityLabel("额度观测，左右键查看相邻读数")

        HStack {
            Label("实测", systemImage: "circle.fill").foregroundStyle(Palette.accent)
            if series?.replenishmentObservations.isEmpty == false {
                Label("确认变动", systemImage: "circle.fill").foregroundStyle(Palette.series(2))
            }
            if !resets.isEmpty { Label("预定重置", systemImage: "line.diagonal").foregroundStyle(Palette.series(6)) }
            Spacer()
            if let reset = selected?.reset { Text("窗口重置 " + Fmt.stamp(reset)) }
        }.font(.caption).foregroundStyle(.secondary)
        Divider()
        Text(provider == .chatgpt ? "同期本机项目活动 · 全部 Codex 账户" : "同期本机项目活动").font(.subheadline.weight(.semibold))
        let activityUnit: Calendar.Component = days == 1 ? .hour : .day
        Chart(data.activity) { a in
            if let bucket = Calendar.current.dateInterval(of: activityUnit, for: a.date),
               let visible = bucket.intersection(with: interval), visible.duration > 0 {
                let inset = visible.duration * 0.12
                RectangleMark(xStart: .value("开始", visible.start.addingTimeInterval(inset)),
                              xEnd: .value("结束", visible.end.addingTimeInterval(-inset)),
                              yStart: .value("请求", 0), yEnd: .value("请求", a.requests))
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
            if projects.isEmpty { Text("暂无已记录请求") }
            ForEach(projects, id: \.key) { project in
                Text("·").accessibilityHidden(true)
                HStack(spacing: 3) {
                    Text(project.key).lineLimit(1).truncationMode(.middle)
                    Text("\(project.value) 次").fixedSize()
                }
                .help(project.key + " · \(project.value) 次")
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
        if store.isDemo { return "演示账户" }
        let name = URL(fileURLWithPath: r.source).lastPathComponent
        let origin = r.source.hasPrefix("/") ? name + " " + String(LedgerIndex.key(r.source).prefix(4)) : name
        return origin + (r.account.map { " · " + String($0.prefix(6)) } ?? " · 账户未知")
    }
}

private struct QuotaChangeSummary: View {
    let changes: QuotaReplenishment
    let cards: CodexResetCardHistory?
    let inspect: (Date) -> Void
    @ViewState private var showingDetails = false

    var body: some View {
        HStack(spacing: 18) {
            metric("观测消耗", changes.consumed)
            metric("观测净补回", changes.restored)
            Spacer()
            Button { showingDetails.toggle() } label: {
                HStack(spacing: 4) {
                    Text("变动记录")
                    Text("\(changes.events.count)").monospacedDigit()
                    Image(systemName: "chevron.right")
                }
            }
            .controlSize(.small)
            .disabled(changes.events.isEmpty)
            .popover(isPresented: $showingDetails, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("窗口额度变动").font(.headline)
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
                                .help("在图中定位确认快照")
                            }
                        }
                    }
                    .frame(height: min(295, CGFloat(changes.events.count) * 76))
                }
                .padding(14).frame(width: 390)
            }
        }
        .font(.caption)
        .help("按当前窗口已观测的变化累计，单位为百分点。观测之间的额外消耗和补回可能未被记录。")
    }

    private func metric(_ label: String, _ value: Double) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            if changes.hasCoverage {
                Text(value.formatted(.number.precision(.fractionLength(0...2))) + " 个百分点")
                    .fontWeight(.semibold).monospacedDigit()
            } else {
                Text("—").accessibilityLabel("可比观测不足")
            }
        }
    }

    private func eventRow(_ event: QuotaReplenishment.Event) -> some View {
        let title: String
        switch event.kind {
        case .cycleReset: title = "周期重置"
        case .earlyReset: title = "提前重置"
        case .inCycleRecovery: title = "窗口内补回"
        case .observedRecovery: title = "额度补回 · 新周期待定"
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).fontWeight(.semibold)
                if event.points > 0 {
                    Text("净补回 " + event.points.formatted(.number.precision(.fractionLength(0...2))) + " 个百分点")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(Fmt.stamp(event.date)).monospacedDigit()
            }
            HStack {
                Text("已用 \(Fmt.percent(event.beforeUsed / 100)) → \(Fmt.percent(event.afterUsed / 100))")
                Spacer()
                Text(event.evidence == .direct ? "账户直读" : "连续快照佐证")
            }
            Text("快照 " + event.previousDate.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second())
                 + " → " + event.observedAt.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second()))
                .monospacedDigit().foregroundStyle(.secondary)
            if event.kind != .cycleReset {
                if cards?.sawRedemption(between: event.previousDate, and: event.observedAt) == true {
                    Label("同期确认用卡", systemImage: "ticket").foregroundStyle(.secondary)
                } else {
                    Text("补回原因未披露").foregroundStyle(.secondary)
                }
            }
            Divider()
        }
        .font(.caption)
    }
}
