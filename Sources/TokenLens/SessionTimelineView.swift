import SwiftUI
import Charts

/// All three charts share the same sample. Full-resolution rows stay available for inspection.
struct TimelinePlotRows: Sendable {
    let rows: [AnalysisRecord]
    let estimated: [AnalysisRecord]
    let overview: [AnalysisRecord]
    let switches: [AnalysisRecord]
    let indices: [String: Int]
    let hasClaudeCode: Bool

    init(_ timeline: SessionTimeline = .init()) {
        hasClaudeCode = timeline.records.contains { $0.event.client == .claudeCode }
        rows = timeline.requests
        estimated = timeline.records.filter { $0.event.client == .chat && !$0.event.kind.isHidden }
        overview = SessionTimeline.sampled(rows)
        switches = zip(rows, rows.dropFirst()).compactMap { $0.event.model == $1.event.model ? nil : $1 }
        var indices: [String: Int] = [:]
        for (index, row) in rows.enumerated() where indices[row.id] == nil { indices[row.id] = index }
        self.indices = indices
    }

    func sample(in domain: ClosedRange<Date>) -> [AnalysisRecord] {
        let lower = rows.partitioningIndex { $0.event.date >= domain.lowerBound }
        let upper = rows.partitioningIndex { $0.event.date > domain.upperBound }
        return SessionTimeline.sampled(Array(rows[lower..<upper]))
    }

    func nearest(to date: Date) -> AnalysisRecord? {
        let index = rows.partitioningIndex { $0.event.date >= date }
        guard index > 0 else { return rows.first }
        let before = rows[index - 1].event.date
        if index < rows.count, rows[index].event.date.timeIntervalSince(date) < date.timeIntervalSince(before) {
            return rows[index]
        }
        // Match the first record on ties, including duplicated timestamps.
        return rows[rows.partitioningIndex { $0.event.date >= before }]
    }
}

struct SessionTimelineView: View {
    let sessionID: String
    let title: String
    let activitySession: ConsentSession?
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var fullSession = false
    @ViewState private var showEstimates = false
    @ViewState private var timeline = SessionTimeline()
    @ViewState private var execution = ExecutionSnapshot()
    @ViewState private var selectedID: String?
    @ViewState private var zoom: ClosedRange<Date>?
    @ViewState private var dragStart: Date?
    @ViewState private var dragEnd: Date?
    @ViewState private var detail: AnalysisRecord?
    @ViewState private var prepared = TimelinePlotRows()
    @ViewState private var loadedScope: String?
    @ViewState private var cacheMarks: [ClaudeCacheMark] = []
    @ViewState private var hoveredCache: ClaudeCacheMark?
    @ViewState private var cacheRevision = 0
    private struct ReplayScope: Equatable { let timeline: String?; let revision: Int }
    private struct PlotScope: Equatable { let loaded: String?; let range: ClosedRange<Date>? }
    @ViewState private var sampledScope: PlotScope?
    @ViewState private var zoomSample: [AnalysisRecord] = []
    private var plotScope: PlotScope { .init(loaded: loadedScope, range: zoom) }

    init(sessionID: String, title: String, fullSession: Bool = false, recordID: String? = nil, activitySession: ConsentSession? = nil) {
        self.sessionID = sessionID
        self.title = title
        self.activitySession = activitySession
        _fullSession = ViewState(initialValue: fullSession)
        _selectedID = ViewState(initialValue: recordID)
    }

    private var requests: [AnalysisRecord] { prepared.rows }
    private var selected: AnalysisRecord? { selectedID.flatMap { prepared.indices[$0] }.map { requests[$0] } }
    private var domain: ClosedRange<Date> {
        if let zoom { return zoom }
        let first = fullSession ? min(timeline.interval.start, execution.compactions.first?.date ?? timeline.interval.start, cacheMarks.first?.date ?? timeline.interval.start) : timeline.interval.start
        let lastEvent = fullSession ? max(timeline.interval.end, execution.compactions.last?.date ?? timeline.interval.end, cacheMarks.last?.date ?? timeline.interval.end) : timeline.interval.end
        let last = max(first.addingTimeInterval(1), lastEvent)
        let pad = max(1, last.timeIntervalSince(first) * 0.02)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }
    private var visible: [AnalysisRecord] {
        zoom == nil ? prepared.overview : sampledScope == plotScope ? zoomSample : []
    }
    private var taskID: String { "\(sessionID)|\(fullSession)|\(store.analysisGeneration)" }

    // Alert windows are bound to one complete session. Keep its last reading on screen during a ledger refresh.
    private var hasCurrentTimeline: Bool { loadedScope == taskID || (activitySession != nil && loadedScope != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !hasCurrentTimeline {
                ProgressView(tr("正在整理完整会话记录…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !prepared.estimated.isEmpty && (requests.isEmpty || showEstimates) {
                estimatedReplies
            } else if requests.isEmpty {
                ContentUnavailableView(tr("此范围没有实测请求"), systemImage: "waveform.path",
                                       description: Text(activitySession != nil ? tr("客户端尚未写入此会话的请求用量。有新记录后会自动显示。") : tr("后台用量仍计入摘要；可切换完整会话查看其他时间的请求。")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        chartTitle(tr("请求上下文"), note: tr("淡色区域为缓存读取"))
                        contextChart.frame(height: prepared.hasClaudeCode ? 133 : 155)
                            .help(tr("拖选缩放，点击定位，左右键逐请求查看"))
                        if prepared.hasClaudeCode { CacheReplayReadout(mark: hoveredCache, isEmpty: cacheMarks.isEmpty) }
                        chartTitle(tr("输出"))
                        outputChart.frame(height: 90)
                        chartTitle(tr("API 等价金额"))
                        costChart.frame(height: 90)
                        HStack {
                            Spacer()
                            Button { zoomAroundSelection() } label: { Image(systemName: "plus.magnifyingglass") }
                                .help(tr("围绕所选请求放大（⌘+）")).keyboardShortcut("+", modifiers: .command)
                                .controlSize(.small)
                            if zoom != nil { Button(tr("重置缩放")) { zoom = nil }.controlSize(.small) }
                        }.interactionMotion(value: zoom != nil)
                        eventLegend
                    }.frame(maxWidth: .infinity)
                    selectionPanel.frame(width: 245)
                }
            }
            if hasCurrentTimeline {
                HStack {
                    RollingNumber(tr("\(timeline.measuredRequests) 次实测请求 · 后台/压缩 ") + Fmt.tokens(timeline.totals.hiddenTokens) + " tok")
                    if timeline.estimatedReplies > 0 {
                        RollingNumber(tr("估算回复 \(timeline.estimatedReplies) 条 · ") + Fmt.tokens(timeline.estimatedReplyTokens) + " tok")
                    }
                    Spacer()
                    RollingNumber(tr("合计 ") + Fmt.tokens(timeline.totals.total) + tr(" tok · API 等价 ") + Fmt.coveredMoney(timeline.totals))
                }.font(.mono(10)).foregroundStyle(.secondary)
                if timeline.totals.estimatedTokens > 0 {
                    RollingNumber(tr("后台/压缩中有 ") + Fmt.tokens(timeline.totals.estimatedTokens) + tr(" tok 为估算"))
                        .font(.mono(10)).foregroundStyle(Palette.warning)
                }
                if timeline.totals.unpriced > 0 {
                    RollingNumber(tr("\(timeline.totals.unpriced) 条金额待核，已知分项已计入。")).font(.mono(10)).foregroundStyle(Palette.warning)
                }
            }
        }
        .padding(20).frame(width: 900, height: 640)
        .task(id: taskID) {
            let scope = taskID
            async let executionResult = store.executionSnapshot(for: sessionID, fullSession: fullSession,
                                                                 alertClient: activitySession?.client)
            let result = await store.timeline(for: sessionID, fullSession: fullSession, client: activitySession?.client)
            guard !Task.isCancelled else { return }
            let rows = await Task.detached(priority: .userInitiated) { TimelinePlotRows(result) }.value
            let annotations = await executionResult
            guard !Task.isCancelled, taskID == scope else { return }
            timeline = result; execution = annotations; prepared = rows; loadedScope = scope
            if let selectedID, rows.estimated.contains(where: { $0.id == selectedID }) { showEstimates = true }
            if selectedID.flatMap({ rows.indices[$0] }) == nil {
                selectedID = activitySession == nil ? rows.rows.first?.id : rows.rows.last?.id
            }
        }
        .task(id: ReplayScope(timeline: loadedScope, revision: cacheRevision)) {
            guard prepared.hasClaudeCode, loadedScope == taskID else { cacheMarks = []; hoveredCache = nil; return }
            let scope = taskID, id = sessionID
            if store.isDemo, let first = prepared.rows.first, let last = prepared.rows.last {
                cacheMarks = ClaudeCacheReplay.demoMarks(from: first.event.date, to: last.event.date)
                hoveredCache = nil
                return
            }
            let interval = fullSession ? nil : timeline.interval
            let marks = await Task.detached(priority: .utility) {
                ClaudeCacheReplay.marks(for: id, interval: interval)
            }.value
            guard !Task.isCancelled, taskID == scope else { return }
            cacheMarks = marks
            hoveredCache = nil
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: ClaudeCacheReplay.changed,
                            object: LedgerIndex.key(sessionID) as NSString)) { _ in cacheRevision += 1 }
        .task(id: plotScope) {
            let key = plotScope
            guard let range = key.range, key.loaded == taskID else { return }
            let rows = prepared
            let sample = await Task.detached(priority: .userInitiated) { rows.sample(in: range) }.value
            guard !Task.isCancelled, plotScope == key else { return }
            zoomSample = sample; sampledScope = key
        }
        .onChange(of: fullSession) { _, _ in zoom = nil }
        .lensSheet(item: $detail) { RecordDetailSheet(record: $0) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(activitySession == nil ? tr("上下文时间轴") : title)
                        .font(.mono(18, weight: .semibold)).lineLimit(2)
                    if activitySession == nil {
                        Text(title).font(.mono(11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                if !requests.isEmpty && !prepared.estimated.isEmpty {
                    GlassSegments(tr("记录"), selection: $showEstimates, values: [false, true]) { $0 ? tr("估算回复") : tr("实测请求") }
                        .fixedSize()
                        .interactionMotion(value: showEstimates)
                }
                if let activitySession {
                    CodexThreadButton(destination: activitySession)
                    if let signal = store.activeAgents.first(where: { $0.destination == activitySession }) {
                        Label(signal.phase.label, systemImage: signal.phase == .waiting ? "hand.raised.fill" : "terminal")
                            .font(.mono(11)).foregroundStyle(signal.phase == .waiting ? Palette.warning : .secondary)
                    }
                } else {
                    GlassSegments(tr("范围"), selection: $fullSession, values: [false, true]) { $0 ? tr("完整会话") : tr("当前筛选") }
                        .frame(width: 200)
                        .interactionMotion(value: fullSession)
                }
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let activitySession {
                Text(activitySession.client.short + " · " + activitySession.session)
                    .font(.mono(10)).foregroundStyle(.secondary).textSelection(.enabled)
            } else if loadedScope == taskID {
                Text((fullSession ? tr("完整会话") : store.snapshot.rangeTitle) + " · " + (store.scope.label)
                     + " · " + timeline.interval.start.formatted(.dateTime.month().day().hour().minute())
                     + " — " + timeline.interval.end.formatted(.dateTime.month().day().hour().minute()))
                    .font(.mono(10)).foregroundStyle(.secondary)
            }
        }
    }

    private var estimatedReplies: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Claude 对话 · 估算回复")).font(.mono(13, weight: .semibold))
            List(prepared.estimated) { record in
                Button { detail = record } label: {
                    HStack {
                        Text(record.event.date, format: .dateTime.month().day().hour().minute().second())
                            .foregroundStyle(.secondary)
                        Text(Pricing.displayName(record.event.model)).lineLimit(1)
                        Spacer()
                        Text(Fmt.tokens(record.event.total) + " tok")
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.font(.mono(11)).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.listStyle(.inset)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func chartTitle(_ title: String, note: String? = nil) -> some View {
        HStack {
            Text(title).font(.mono(11, weight: .semibold))
            if let note { Text(note).font(.mono(9)).foregroundStyle(.secondary) }
            Spacer()
        }
    }

    private var contextChart: some View {
        let points = visible
        return Chart {
            ForEach(points) { r in
                AreaMark(x: .value(tr("时间"), r.event.date), y: .value(tr("缓存读取"), r.event.cacheRead))
                    .foregroundStyle(TokenKind.cacheRead.color.opacity(0.17))
                LineMark(x: .value(tr("时间"), r.event.date), y: .value(tr("上下文"), r.event.promptSize))
                    .foregroundStyle(Palette.accent).lineStyle(StrokeStyle(lineWidth: 1.7))
                if points.count == 1 {
                    PointMark(x: .value(tr("时间"), r.event.date), y: .value(tr("上下文"), r.event.promptSize))
                        .foregroundStyle(Palette.accent)
                }
            }
            ForEach(timeline.compactions.filter { domain.contains($0.date) }) { c in
                RuleMark(x: .value(tr("压缩"), c.date)).foregroundStyle(Palette.warning.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(additionalCompactions.filter { domain.contains($0.date) }) { c in
                RuleMark(x: .value(tr("上下文压缩"), c.date)).foregroundStyle(Palette.warning.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            CacheReplayTicks(marks: cacheMarks.filter { domain.contains($0.date) }, selectedID: hoveredCache?.id)
            cursorMarks
        }
        .chartXScale(domain: domain).chartYAxis { yAxis }.chartXAxis { xAxis }
        .chartOverlay { proxy in interaction(proxy, showCache: true) }
        .accessibilityLabel(tr("请求上下文随时间变化，淡色区域表示缓存读取。使用左右按钮逐请求查看。"))
    }

    private var outputChart: some View {
        Chart {
            ForEach(visible) { r in
                BarMark(x: .value(tr("时间"), r.event.date), y: .value(tr("输出"), r.event.output), width: .fixed(3))
                    .foregroundStyle(TokenKind.output.color.opacity(0.8))
            }
            cursorMarks
        }.chartXScale(domain: domain).chartYAxis { yAxis }.chartXAxis { xAxis }
            .chartOverlay { proxy in interaction(proxy) }
    }

    private var costChart: some View {
        Chart {
            ForEach(visible) { r in
                if let cost = r.cost {
                    BarMark(x: .value(tr("时间"), r.event.date), y: .value(tr("API 等价金额"), cost), width: .fixed(3))
                        .foregroundStyle(Palette.series(4).opacity(0.8))
                }
            }
            cursorMarks
        }.chartXScale(domain: domain)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine(); AxisValueLabel() } }
            .chartXAxis { xAxis }
            .chartOverlay { proxy in interaction(proxy) }
    }

    @ChartContentBuilder private var cursorMarks: some ChartContent {
        if let selected, domain.contains(selected.event.date) {
            RuleMark(x: .value(tr("所选请求"), selected.event.date)).foregroundStyle(Color.primary.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
        if let start = dragStart, let end = dragEnd, start != end {
            RectangleMark(xStart: .value(tr("选区开始"), min(start, end)), xEnd: .value(tr("选区结束"), max(start, end)))
                .foregroundStyle(Palette.accent.opacity(0.12))
        }
    }

    private var yAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 3)) { value in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
            AxisValueLabel { if let n = value.as(Double.self) { Text(Fmt.compact(n)).font(.mono(9)) } }
        }
    }
    private var xAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisValueLabel(format: .dateTime.month().day().hour().minute()).font(.system(size: 8))
        }
    }

    private func interaction(_ proxy: ChartProxy, showCache: Bool = false) -> some View {
        GeometryReader { geo in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard showCache, !cacheMarks.isEmpty else { return }
                    var nearest: ClaudeCacheMark?
                    if case let .active(location) = phase, let plot = proxy.plotFrame {
                        let x = location.x - geo[plot].minX
                        if let date: Date = proxy.value(atX: x) {
                            let i = cacheMarks.partitioningIndex { $0.date >= date }
                            let candidates = cacheMarks[max(0, i-1)..<min(cacheMarks.count, i+1)]
                            nearest = candidates.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                            if let mark = nearest, !domain.contains(mark.date) || abs((proxy.position(forX: mark.date) ?? .infinity) - x) > 8 { nearest = nil }
                        }
                    }
                    if hoveredCache != nearest { hoveredCache = nearest }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard let plot = proxy.plotFrame else { return }
                        let origin = geo[plot].minX
                        let width = geo[plot].width
                        dragStart = proxy.value(atX: min(width, max(0, drag.startLocation.x - origin)))
                        dragEnd = proxy.value(atX: min(width, max(0, drag.location.x - origin)))
                    }
                    .onEnded { drag in
                        defer { dragStart = nil; dragEnd = nil }
                        guard let start = dragStart, let end = dragEnd else { return }
                        if let range = TimelineViewport.selection(start: start, end: end, dragWidth: drag.translation.width) {
                            zoom = range
                        } else if let nearest = prepared.nearest(to: end) {
                            selectedID = nearest.id
                        }
                    })
        }
    }

    private var selectionPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("所选请求")).font(.mono(12, weight: .semibold))
                Spacer()
                Button { move(-1) } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: []).help(tr("上一个请求"))
                Button { move(1) } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: []).help(tr("下一个请求"))
            }
            if let r = selected {
                Text(r.event.date.formatted(.dateTime.month().day().hour().minute().second()))
                    .font(.mono(10)).foregroundStyle(.secondary)
                Text(Pricing.displayName(r.event.model)).font(.mono(13, weight: .semibold)).lineLimit(2)
                Text(r.event.project).font(.mono(10)).foregroundStyle(.secondary).lineLimit(2)
                Divider()
                stat(tr("上下文"), Fmt.tokens(r.event.promptSize), Double(r.event.promptSize))
                if let limit = r.event.contextWindow, limit > 0 {
                    stat(tr("窗口占用"), Fmt.percent(Double(r.event.promptSize) / Double(limit)), Double(r.event.promptSize) / Double(limit))
                    MeterBar(fraction: Double(r.event.promptSize) / Double(limit), color: Palette.accent, height: 3)
                    stat(tr("记录的窗口上限"), Fmt.tokens(limit), Double(limit))
                }
                stat(tr("缓存占比"), r.event.promptSize > 0 ? Fmt.percent(Double(r.event.cacheRead) / Double(r.event.promptSize)) : "—", r.event.promptSize > 0 ? Double(r.event.cacheRead) / Double(r.event.promptSize) : nil)
                if r.event.client == .claudeCode { stat(tr("缓存写入"), Fmt.tokens(r.event.cacheWrite), Double(r.event.cacheWrite)) }
                stat(tr("输出（含思考）"), Fmt.tokens(r.event.output), Double(r.event.output))
                stat(tr("其中思考"), Fmt.tokens(r.event.thinking), Double(r.event.thinking))
                stat(tr("API 等价"), RequestsPage.money(r.charge), r.cost)
                Button(tr("查看请求详情")) { detail = r }.buttonStyle(.glass).controlSize(.small)
            }
            Spacer(minLength: 0)
        }.padding(12).lensSurface(in: RoundedRectangle(cornerRadius: 12))
    }

    private var additionalCompactions: [ExecutionCompaction] {
        let detailedMarkIDs = Set(timeline.compactions.map(\.id))
        return execution.compactions.filter { !detailedMarkIDs.contains($0.id) }
    }

    private var eventLegend: some View {
        let switches = prepared.switches
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(timeline.compactions) { c in
                    Text(tr("压缩 ") + c.date.formatted(.dateTime.month().day().hour().minute()) + " · "
                         + (c.preTokens > 0 ? Fmt.tokens(c.preTokens) : tr("未知")) + " → "
                         + (c.postTokens > 0 ? Fmt.tokens(c.postTokens) : tr("未知")))
                        .foregroundStyle(Palette.warning)
                }
                ForEach(additionalCompactions) { c in
                    Text(tr("上下文压缩 ") + c.date.formatted(.dateTime.month().day().hour().minute()))
                        .foregroundStyle(Palette.warning)
                }
                ForEach(cacheMarks) { mark in
                    Button {
                        hoveredCache = mark
                        if let nearest = prepared.nearest(to: mark.date) { selectedID = nearest.id }
                        if !domain.contains(mark.date) { zoom = nil }
                    } label: {
                        Text(mark.title + " " + mark.date.formatted(.dateTime.hour().minute()))
                    }.buttonStyle(.plain).foregroundStyle(Palette.series(4)).help(mark.detail)
                        .accessibilityLabel(mark.title + " · " + mark.detail)
                }
                ForEach(switches) { r in
                    Button { selectedID = r.id; zoom = nil } label: {
                        Text(tr("切换 ") + r.event.date.formatted(.dateTime.month().day().hour().minute()) + " · " + Pricing.displayName(r.event.model))
                    }.buttonStyle(.plain).foregroundStyle(Palette.accent)
                }
                if timeline.compactions.isEmpty && execution.compactions.isEmpty && switches.isEmpty && cacheMarks.isEmpty {
                    Text(tr("此范围没有记录到压缩或模型切换")).foregroundStyle(.secondary)
                }
            }.font(.mono(9)).padding(.vertical, 3)
        }.scrollIndicators(.hidden)
    }

    private func stat(_ name: String, _ value: String, _ numeric: Double?) -> some View {
        HStack { Text(name).foregroundStyle(.secondary); Spacer(); RollingNumber(value, value: numeric).monospacedDigit() }.font(.mono(10))
    }
    private func zoomAroundSelection() {
        let center = selected?.event.date ?? domain.lowerBound.addingTimeInterval(domain.upperBound.timeIntervalSince(domain.lowerBound) / 2)
        zoom = TimelineViewport.zoom(domain, around: center)
    }

    private func move(_ step: Int) {
        guard !requests.isEmpty else { return }
        let index = selectedID.flatMap { prepared.indices[$0] } ?? 0
        let row = requests[min(requests.count - 1, max(0, index + step))]
        selectedID = row.id
        if !domain.contains(row.event.date) { zoom = nil }
    }
}

struct CacheReplayReadout: View {
    let mark: ClaudeCacheMark?
    let isEmpty: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.dashed").foregroundStyle(Palette.series(4))
            if let mark {
                Text(mark.date.formatted(.dateTime.hour().minute().second()) + (mark.approximateTime ? tr(" 观测") : ""))
                Text(mark.detail)
            } else if isEmpty {
                Text(tr("此范围暂无重建记录")).help(tr("在数据源中接入 Claude Code 状态栏，可记录此后的主会话缓存重建。"))
            } else {
                Text(tr("缓存重建")).help(tr("悬停刻度查看对应的重建记录"))
            }
            Spacer(minLength: 0)
        }.font(.mono(9)).foregroundStyle(.secondary)
    }

}

struct CacheReplayTicks: ChartContent {
    let marks: [ClaudeCacheMark]
    let selectedID: String?
    var body: some ChartContent {
        ForEach(marks) { mark in
            RuleMark(x: .value(tr("缓存重建"), mark.date))
                .foregroundStyle(Palette.series(4).opacity(mark.id == selectedID ? 1 : 0.65))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
        }
    }
}
