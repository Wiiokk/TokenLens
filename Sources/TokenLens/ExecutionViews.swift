import SwiftUI
import Charts

private enum ExecutionSection: String, CaseIterable, Identifiable {
    case turns = "轮次", agents = "协作", tools = "工具", models = "模型"
    var id: String { rawValue }
}

private struct ExecutionSessionSelection: Identifiable {
    let id: String
}

private enum ExecutionFormat {
    static func duration(_ ms: Double?) -> String {
        guard let ms, ms.isFinite, ms >= 0 else { return "—" }
        if ms < 1000 { return String(format: "%.0f ms", ms) }
        if ms < 60_000 { return String(format: "%.1f s", ms / 1000) }
        if ms < 3_600_000 {
            let seconds = Int((ms / 1000).rounded())
            return String(format: "%dm %02ds", seconds / 60, seconds % 60)
        }
        let minutes = Int((ms / 60_000).rounded())
        return "\(minutes / 60)h \(minutes % 60)m"
    }
    static func status(_ status: String) -> String {
        switch status.lowercased() {
        case "completed", "complete", "succeeded", "success": "完成"
        case "failed", "error": "失败"
        case "interrupted", "aborted", "cancelled", "canceled": "已中止"
        case "inprogress", "in_progress", "running", "started": "进行中"
        default: "状态未记录"
        }
    }
    static func model(_ value: String) -> String {
        value.isEmpty || value == "unknown" || value == "gpt-unknown" ? "模型未记录" : Pricing.displayName(value)
    }
    static func effort(_ value: String) -> String {
        value.isEmpty || value == "unknown" ? "强度未记录" : value
    }
    static func tokens(_ totals: Totals) -> String { totals.requests > 0 ? Fmt.tokens(totals.total) : "—" }
    static func money(_ totals: Totals) -> String {
        guard totals.requests > 0 else { return "—" }
        return Fmt.coveredMoney(totals)
    }
    static func time(_ date: Date) -> String { date.formatted(.dateTime.month(.defaultDigits).day().hour().minute()) }
    static func share(_ numerator: Int, _ denominator: Int) -> String {
        denominator == 0 ? "—" : "\(numerator)/\(denominator)"
    }
}

struct ExecutionPage: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        ExecutionWorkspace(snapshot: store.execution, scope: store.snapshot.rangeTitle + " · " + (store.scope.label))
    }
}

struct ExecutionSessionView: View {
    let sessionID: String
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var snapshot = ExecutionSnapshot()
    @ViewState private var loading = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("会话执行").font(.mono(14, weight: .semibold))
                    Text(store.sessionTitle(sessionID)).font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            Divider()
            if loading {
                ProgressView("正在整理执行记录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ExecutionWorkspace(snapshot: snapshot, scope: "当前筛选 · " + store.snapshot.rangeTitle)
            }
        }
        .frame(width: 900, height: 640)
        .task(id: sessionID + "|" + String(store.analysisGeneration)) {
            let result = await store.executionSnapshot(for: sessionID)
            guard !Task.isCancelled else { return }
            snapshot = result
            loading = false
        }
    }
}

private struct ExecutionWorkspace: View {
    let snapshot: ExecutionSnapshot
    let scope: String
    @ViewState private var section: ExecutionSection = .turns
    @ViewState private var selectedSession: ExecutionSessionSelection?

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                GlassCard(padding: 10) {
                    CardHeader(title: "执行分析", subtitle: scope + " · Codex 事件", symbol: "waveform.path", tag: "execution") {
                        Picker("分析内容", selection: $section) {
                            ForEach(ExecutionSection.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 250)
                    }
                }.fixedSize(horizontal: false, vertical: true)
                if snapshot.turns.isEmpty && snapshot.activities.isEmpty {
                    GlassCard {
                        EmptyHint(text: "执行事件目前来自 Codex，本筛选暂无记录")
                        Text("切换到 ChatGPT 或全部来源，查看已记录的轮次与工具活动。")
                            .font(.mono(10)).foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true)
                } else {
                    NavigationSurface(selection: section) { content }
                }
                ExecutionCoverageCard(snapshot: snapshot)
            }.padding(14)
        }
        .sheet(item: $selectedSession) { selection in ExecutionSessionView(sessionID: selection.id) }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .turns: ExecutionTurnsCard(snapshot: snapshot)
        case .agents: ExecutionAgentsCard(snapshot: snapshot) { selectedSession = ExecutionSessionSelection(id: $0) }
        case .tools: ExecutionToolsCard(snapshot: snapshot)
        case .models: ExecutionMatrixCard(snapshot: snapshot)
        }
    }
}

private struct ExecutionTurnsCard: View {
    let snapshot: ExecutionSnapshot
    @ViewState private var selectedID: String?
    @ViewState private var page = 0
    private let pageSize = 12
    private var turns: [ExecutionTurn] { snapshot.turns }
    private var selected: ExecutionTurn? {
        guard let selectedID else { return turns.first }
        return turns.first { $0.id == selectedID } ?? turns.first
    }

    var body: some View {
        let current = selected
        VStack(spacing: 10) {
            if let selected = current {
                ExecutionScoreCard(turn: selected)
                ExecutionHealthCard(snapshot: snapshot, sessionID: selected.threadID, turnID: selected.id)
            }
            GlassCard(padding: 12, spacing: 8) {
                CardHeader(title: "任务轮次", subtitle: "一轮可包含多个模型请求与并行工具", symbol: "list.bullet.rectangle", tag: "turns") {
                    pagination
                }
                if snapshot.coverage.unpriced > 0 {
                    Text("“已计”金额只包含有价格的响应。").font(.mono(9)).foregroundStyle(Palette.warning)
                }
                ForEach(Array(turns.dropFirst(page * pageSize).prefix(pageSize))) { turn in
                    turnRow(turn, selected: current?.id == turn.id)
                    Divider()
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: turns.count) {
            page = min(page, max(0, (turns.count - 1) / pageSize))
        }
        .onChange(of: current?.id) { _, id in
            if selectedID != nil, selectedID != id { selectedID = nil }
        }
    }

    private var pagination: some View {
        HStack(spacing: 8) {
            RollingNumber("\(turns.count) 轮", value: Double(turns.count)).font(.mono(10)).foregroundStyle(.secondary)
            Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(page == 0).help("上一页轮次")
            RollingNumber(turns.isEmpty ? "0/0" : "\(page + 1)/\((turns.count + pageSize - 1) / pageSize)", value: Double(page + 1)).font(.mono(10))
            Button { page += 1 } label: { Image(systemName: "chevron.right") }
                .disabled((page + 1) * pageSize >= turns.count).help("下一页轮次")
        }.controlSize(.small)
    }

    private func turnRow(_ turn: ExecutionTurn, selected: Bool) -> some View {
        Button { selectedID = turn.id } label: {
            HStack(spacing: 10) {
                Circle().fill(selected ? Palette.accent : Color.secondary.opacity(0.3)).frame(width: 5, height: 5)
                Text(ExecutionFormat.time(turn.date)).frame(width: 104, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(turn.project.isEmpty ? "未归属项目" : turn.project).lineLimit(1).truncationMode(.middle)
                    Text(ExecutionFormat.model(turn.model) + " · " + ExecutionFormat.effort(turn.effort))
                        .font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(ExecutionFormat.status(turn.status)).font(.mono(9.5)).foregroundStyle(.secondary).frame(width: 65)
                RollingNumber(ExecutionFormat.duration(turn.durationMs), value: turn.durationMs).frame(width: 75, alignment: .trailing)
                RollingNumber(ExecutionFormat.tokens(turn.totals), value: Double(turn.totals.total)).frame(width: 70, alignment: .trailing)
                RollingNumber(ExecutionFormat.money(turn.totals), value: turn.totals.amount.entirelyUnpriced ? nil : turn.totals.cost).frame(width: 80, alignment: .trailing).foregroundStyle(.secondary)
            }.font(.mono(10.5)).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ExecutionScoreCard: View {
    let turn: ExecutionTurn
    @ViewState private var selectedActivityID: String?
    private var selectedActivity: ExecutionActivity? {
        selectedActivityID.flatMap { id in turn.activities.first { $0.id == id } }
    }

    var body: some View {
        GlassCard(padding: 12, spacing: 10) {
            CardHeader(title: "执行乐谱", subtitle: ExecutionFormat.time(turn.date) + " · " + ExecutionFormat.model(turn.model),
                       symbol: "chart.bar.xaxis", tag: "score") {
                TagLabel(text: turn.isPartial ? "部分轮次" : ExecutionFormat.status(turn.status))
            }
            readouts
            ExecutionScore(layout: ExecutionScoreLayout(turn), selectedID: $selectedActivityID)
            activityDetail
            Text(turn.isPartial ? "此轮跨出筛选范围，用量只含范围内响应；完整耗时不进入汇总。时间片段保留记录的起止时间。" : "时间轨道允许并行重叠；空白仅代表未归因，不等同于模型思考。首 Token 等待是轮次级读数。")
                .font(.mono(9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if turn.totals.unpriced > 0 {
                RollingNumber("\(turn.totals.unpriced) 条响应未定价，金额只含已定价部分。")
                    .font(.mono(9.5)).foregroundStyle(Palette.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: turn.id) { _, _ in selectedActivityID = nil }
    }

    private var readouts: some View {
        HStack(spacing: 18) {
            readout("总耗时", ExecutionFormat.duration(turn.durationMs), turn.durationMs)
            readout("首 Token 等待", ExecutionFormat.duration(turn.firstTokenMs), turn.firstTokenMs)
            readout("工具时间覆盖", ExecutionFormat.duration(turn.toolBusyMs), turn.toolBusyMs)
            readout("未归因", ExecutionFormat.duration(turn.unassignedMs), turn.unassignedMs)
            Spacer(minLength: 0)
            readout("Token / API 等价", ExecutionFormat.tokens(turn.totals) + " · " + ExecutionFormat.money(turn.totals), nil)
        }
    }
    private func readout(_ label: String, _ value: String, _ numeric: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.mono(9)).foregroundStyle(.secondary)
            RollingNumber(value, value: numeric).font(.mono(11.5, weight: .medium)).monospacedDigit().lineLimit(1)
        }
    }
    @ViewBuilder private var activityDetail: some View {
        if let activity = selectedActivity {
            HStack(spacing: 10) {
                TagLabel(text: activity.kind.label)
                if activity.isPartial { TagLabel(text: "区间内片段") }
                Text(ExecutionFormat.status(activity.status))
                RollingNumber(ExecutionFormat.duration(activity.durationMs), value: activity.durationMs)
                if let code = activity.exitCode { RollingNumber("退出码 \(code)", value: Double(code)) }
                if activity.fileChanges > 0 { RollingNumber("\(activity.fileChanges) 个文件操作", value: Double(activity.fileChanges)) }
                Spacer()
                Button("清除") { selectedActivityID = nil }.controlSize(.small)
            }.font(.mono(10)).foregroundStyle(.secondary)
        } else {
            Text("点击时间片段查看活动类型、耗时和结构化状态。")
                .font(.mono(10)).foregroundStyle(.secondary)
        }
    }
}

/// Layout metadata only. The visible spans retain their logged start and end times.
struct ScoreLane: Identifiable {
    let kind: ExecutionActivityKind
    let ordinal: Int
    var isParallel = false
    var activities: [ExecutionActivity]
    var id: String { "\(kind.rawValue)|\(ordinal)" }
    var label: String { isParallel ? "\(kind.label) \(ordinal)" : kind.label }
}

private extension ExecutionActivityKind {
    var trackColor: Color {
        switch self {
        case .model, .command: Palette.accent
        case .edit: Palette.series(2)
        case .search, .compaction: Palette.series(3)
        case .connector: Palette.series(6)
        case .agent: Color(light: 0x078494, dark: 0x46BDCA)
        case .image: Palette.series(4)
        case .plan: Palette.series(1)
        case .other: Palette.other
        }
    }
}

struct ExecutionScoreLayout {
    let start: Date
    let end: Date
    let timedCount: Int
    let missing: Int
    let lanes: [ScoreLane]

    init(_ turn: ExecutionTurn) {
        // Snapshot construction orders activities by start time. Only 240 spans are drawn,
        // but the window and missing count still cover every activity.
        var order: [ExecutionActivityKind] = []
        var tracks: [ExecutionActivityKind: [ScoreLane]] = [:]
        var first = turn.startedAt ?? turn.date, last = turn.endedAt ?? turn.date, count = 0
        for activity in turn.activities {
            guard let start = activity.startedAt, start <= activity.endedAt else { continue }
            first = min(first, start); last = max(last, activity.endedAt)
            count += 1
            guard count <= 240 else { continue }
            let kind = activity.kind
            if let lane = tracks[kind]?.firstIndex(where: { ($0.activities.last?.endedAt ?? .distantPast) <= start }) {
                tracks[kind]?[lane].activities.append(activity)
            } else {
                let ordinal = (tracks[kind]?.count ?? 0) + 1
                if ordinal == 1 { order.append(kind) }
                if ordinal == 2 { tracks[kind]?[0].isParallel = true }
                tracks[kind, default: []].append(ScoreLane(kind: kind, ordinal: ordinal,
                    isParallel: ordinal > 1, activities: [activity]))
            }
        }
        self.start = first; self.end = max(first.addingTimeInterval(0.001), last)
        self.timedCount = count; self.missing = turn.activities.count - count
        self.lanes = order.flatMap { tracks[$0] ?? [] }
    }
}

private struct ExecutionScore: View {
    let layout: ExecutionScoreLayout
    @Binding var selectedID: String?
    private let labelWidth: CGFloat = 88
    private let trackHeight: CGFloat = 17

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if layout.timedCount == 0 {
                Text("此轮没有同时记录起止时间的工具活动").font(.mono(10)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                // Both hosts scroll the entire card. An inner viewport used to cut
                // through track nine and separate the time axis from the last row.
                laneRows
                HStack {
                    Text(axisTime(layout.start))
                    Spacer()
                    Text(axisTime(layout.end))
                }.font(.mono(9.5)).foregroundStyle(.secondary).padding(.leading, labelWidth + 10)
            }
            let missing = layout.missing
            if missing > 0 || layout.timedCount > 240 {
                RollingNumber("\(missing) 项缺少起止时间" + (layout.timedCount > 240 ? " · 绘制前 240 项；汇总保留完整活动" : ""))
                    .font(.mono(9)).foregroundStyle(.secondary)
            }
        }
    }

    private var laneRows: some View {
        VStack(spacing: 3) {
            ForEach(layout.lanes) { lane in
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Circle().fill(lane.kind.trackColor).frame(width: 5, height: 5)
                        Text(lane.label).font(.mono(10)).lineLimit(1).minimumScaleFactor(0.85)
                    }.frame(width: labelWidth, alignment: .leading)
                    laneTrack(lane).frame(height: trackHeight)
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func axisTime(_ date: Date) -> String {
        if !Calendar.current.isDate(layout.start, inSameDayAs: layout.end) {
            return date.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second())
        }
        return date.formatted(.dateTime.hour().minute().second())
    }

    private func laneTrack(_ lane: ScoreLane) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.09)).frame(height: 1)
                ForEach(lane.activities) { activity in
                    activityBar(activity, width: geo.size.width)
                }
            }.frame(width: geo.size.width, height: trackHeight)
        }
    }

    private func activityBar(_ activity: ExecutionActivity, width: CGFloat) -> some View {
        let duration = layout.end.timeIntervalSince(layout.start)
        let x = (activity.startedAt ?? activity.endedAt).timeIntervalSince(layout.start) / duration * width
        let span = max(0, activity.endedAt.timeIntervalSince(activity.startedAt ?? activity.endedAt)) / duration * width
        let targetWidth = min(width, max(8, span))
        let targetX = min(max(0, x + (span - targetWidth) / 2), width - targetWidth)
        let barWidth = min(width, max(0.8, span))
        let barX = min(x, width - barWidth)
        let selected = selectedID == activity.id
        return Button { selectedID = activity.id } label: {
            ZStack(alignment: .leading) {
                Color.clear
                RoundedRectangle(cornerRadius: 2).fill(activity.kind.trackColor.opacity(selected ? 1 : 0.80))
                    .frame(width: barWidth, height: selected ? 13 : 10)
                    .offset(x: barX - targetX)
            }.frame(width: targetWidth, height: trackHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain).position(x: targetX + targetWidth / 2, y: trackHeight / 2)
        .help(activity.kind.label + " · " + ExecutionFormat.duration(activity.durationMs))
        .accessibilityLabel(activity.kind.label + "、" + ExecutionFormat.duration(activity.durationMs) + "、" + ExecutionFormat.status(activity.status))
    }
}

struct ExecutionHealthCard: View {
    private let series: ExecutionHealthSeries
    private let turnID: String?
    private let turnPoint: ExecutionHealthPoint?
    private let staticPreview: Bool
    private static let amber = Color(light: 0xA86406, dark: 0xFFBC56)
    @Environment(UsageStore.self) private var store
    @ViewState private var pinned: (index: Int, id: String)?
    @ViewState private var showTokens = false
    @ViewState private var detail: AnalysisRecord?
    @ViewState private var detailUnavailable = false

    init(snapshot: ExecutionSnapshot, sessionID: String? = nil, turnID: String? = nil, staticPreview: Bool = false) {
        self.staticPreview = staticPreview
        let series = ExecutionHealthSeries(snapshot: snapshot, sessionID: sessionID)
        self.series = series
        self.turnID = turnID
        self.turnPoint = turnID.flatMap { id in series.points.last { $0.turnID == id } }
    }

    private var usesTokens: Bool { showTokens || series.occupancy.count == 0 }
    private var plot: ExecutionHealthSeries.Plot { usesTokens ? series.tokens : series.occupancy }
    private var tint: Color { usesTokens ? Palette.series(6) : Palette.accent }
    private var pinnedPoint: ExecutionHealthPoint? {
        guard let pinned else { return nil }
        if series.points.indices.contains(pinned.index), series.points[pinned.index].id == pinned.id {
            return series.points[pinned.index]
        }
        // A refreshed ledger can insert earlier requests. Never replace the
        // pinned request with another record that happens to share its date.
        return series.points.first { $0.id == pinned.id }
    }
    private var selected: ExecutionHealthPoint? { pinnedPoint ?? turnPoint ?? series.points.last }

    var body: some View {
        GlassCard(padding: 12, spacing: 9) {
            CardHeader(title: "上下文健康", subtitle: "本会话 · \(series.points.count) 次请求", symbol: "waveform.path", tag: "context") {
                if staticPreview {
                    TagLabel(text: usesTokens ? "上下文 Token" : "窗口占用")
                } else if series.occupancy.count > 0 {
                    Picker("上下文纵轴", selection: $showTokens) {
                        Text("窗口占用").tag(false)
                        Text("Token").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 152)
                } else if !series.points.isEmpty {
                    TagLabel(text: "Token · 上限未知")
                }
            }
            if let point = selected {
                healthSummary(point)
                healthChart(point).frame(height: 110)
                HStack(spacing: 8) {
                    Text(coverageNote)
                    Spacer(minLength: 4)
                    if !series.marks.isEmpty {
                        VStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { _ in Rectangle().fill(Self.amber).frame(width: 2, height: 3) }
                        }.accessibilityHidden(true)
                    }
                    Text("实录压缩 \(series.marks.count) 次")
                        .help("只标记当前会话的压缩事件，未根据上下文下降推断。密集事件在图中合并显示。")
                }.font(.mono(10)).foregroundStyle(.secondary)
            } else {
                Text("当前范围没有可关联的 Codex 请求上下文 · 实录压缩 \(series.marks.count) 次")
                    .font(.mono(10)).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
        .sheet(item: $detail) { RecordDetailSheet(record: $0) }
        .alert("当前筛选下找不到这条请求", isPresented: $detailUnavailable) { Button("好") {} }
        .onChange(of: series.threadID) { pinned = nil }
        .onChange(of: turnID) { pinned = nil }
    }

    private var coverageNote: String {
        let known = series.occupancy.count
        guard known > 0 else { return "未记录窗口上限，仅展示请求上下文 Token。" }
        var note = "上限覆盖 \(known)/\(series.points.count)"
        if !usesTokens, known < series.points.count { note += " · 未知占用留空" }
        if plot.count > plot.samples.count { note += " · 图已抽样，读数保留全部请求" }
        return note
    }

    private func healthSummary(_ point: ExecutionHealthPoint) -> some View {
        let occupancy = point.occupancy.map { Fmt.percent($0) } ?? "—"
        let limit = point.occupancy == nil ? "—" : point.contextLimit.map(Fmt.tokens) ?? "—"
        let context = Fmt.tokens(point.promptTokens)
        let timestamp = point.date.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second())
        let source = point.id == pinned?.id ? "选中" : (turnPoint == nil ? "最新" : "本轮末次")
        return HStack(spacing: 16) {
            reading(usesTokens ? "上下文 Token" : "窗口占用", usesTokens ? context : occupancy, primary: true)
            Divider().frame(height: 28)
            reading(usesTokens ? "占用 / 上限" : "上下文 / 上限", (usesTokens ? occupancy : context) + " / " + limit)
                .help("请求上下文 " + Fmt.exact(point.promptTokens) + " Token · 窗口上限 " +
                      (point.occupancy == nil ? "未知" : point.contextLimit.map(Fmt.exact) ?? "未知"))
            reading("缓存占比", point.promptTokens > 0 ? Fmt.percent(point.cacheShare) : "—")
            reading("会话峰值", usesTokens ? Fmt.compact(plot.peak) : Fmt.percent(plot.peak))
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                Text(source + " · " + timestamp).font(.mono(9.5)).foregroundStyle(.secondary)
                if !staticPreview { detailButtons(for: point) }
            }
        }
    }

    private func detailButtons(for point: ExecutionHealthPoint) -> some View {
        HStack(spacing: 6) {
            if point.id == pinned?.id {
                Button(turnPoint == nil ? "回到最新" : "回到本轮") { pinned = nil }
            }
            Button("请求详情") {
                detail = store.exploration.records.first { $0.id == point.id }
                detailUnavailable = detail == nil
            }
        }.controlSize(.small)
    }

    private func reading(_ label: String, _ value: String, primary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.mono(10)).foregroundStyle(.secondary)
            Text(value).font(.mono(primary ? 18 : 12, weight: .semibold))
                .foregroundStyle(primary ? tint : Color.primary).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.85)
    }

    private func healthChart(_ selected: ExecutionHealthPoint) -> some View {
        let plot = self.plot
        let value = usesTokens ? Double(selected.promptTokens) : selected.occupancy
        let title = usesTokens ? "请求上下文 Token" : "窗口占用"
        let fill = LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom)
        return Chart {
            ForEach(plot.samples) { sample in
                AreaMark(x: .value("时间", sample.date), y: .value(title, sample.value),
                         series: .value("连续区段", sample.segment), stacking: .unstacked)
                    .foregroundStyle(fill)
                LineMark(x: .value("时间", sample.date), y: .value(title, sample.value),
                         series: .value("连续区段", sample.segment))
                    .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    .symbol(.circle).symbolSize(plot.samples.count < 70 ? 14 : 7)
            }
            ForEach(series.tickMarks) { mark in
                RuleMark(x: .value("实录压缩", mark.date)).foregroundStyle(Self.amber)
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
            RuleMark(x: .value("当前请求", selected.date)).foregroundStyle(Color.primary.opacity(0.42))
                .lineStyle(StrokeStyle(lineWidth: 1))
            if let value {
                PointMark(x: .value("当前请求", selected.date), y: .value(title, value))
                    .foregroundStyle(tint).symbolSize(48)
            }
        }
        .chartXScale(domain: series.domain, range: .plotDimension(startPadding: 5, endPadding: 5))
        .chartYScale(domain: 0...plot.ceiling, range: .plotDimension(startPadding: 5, endPadding: 6))
        .chartOverlay { proxy in
            if !staticPreview { selectionOverlay(proxy) }
        }
        .chartYAxis { AxisMarks(position: .leading, values: [0, plot.ceiling / 2, plot.ceiling]) { value in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.12))
            AxisValueLabel {
                if let y = value.as(Double.self) {
                    Text(usesTokens ? Fmt.compact(y) : Fmt.percent(y, digits: y * 100 == (y * 100).rounded() ? 0 : 1))
                        .font(.mono(9.5)).foregroundStyle(.secondary)
                }
            }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { value in
            AxisValueLabel {
                if let date = value.as(Date.self) {
                    Text(axisTime(date)).font(.mono(9.5)).foregroundStyle(.secondary)
                }
            }
        } }
        .accessibilityLabel("本会话\(title)随时间变化，金色虚线代表实录压缩事件")
    }

    private func selectionOverlay(_ proxy: ChartProxy) -> some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        guard frame.contains(tap.location) else { return }
                        pinRequest(at: tap.location, in: frame, proxy: proxy)
                    })
                    .simultaneousGesture(DragGesture(minimumDistance: 2)
                        .onChanged { drag in
                            guard frame.contains(drag.startLocation) else { return }
                            pinRequest(at: drag.location, in: frame, proxy: proxy)
                        }
                        .onEnded { drag in
                            guard frame.contains(drag.startLocation) else { return }
                            pinRequest(at: drag.location, in: frame, proxy: proxy)
                        })
            }
        }
    }

    private func pinRequest(at location: CGPoint, in frame: CGRect, proxy: ChartProxy) {
        let x = min(frame.width, max(0, location.x - frame.minX))
        let y = min(frame.height, max(0, location.y - frame.minY))
        guard let date = proxy.value(atX: x, as: Date.self), let nearest = series.nearest(to: date) else { return }
        let target = proxy.value(atY: y, as: Double.self)
        let center = proxy.position(forX: nearest.date) ?? x
        // Resolve records sharing a timestamp or a screen column by their
        // plotted height. The search still includes every unsampled request.
        let first = min(nearest.date, proxy.value(atX: center - 1, as: Date.self) ?? nearest.date)
        let last = max(nearest.date, proxy.value(atX: center + 1, as: Date.self) ?? nearest.date)
        let points = series.points
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if points[mid].date < first { lo = mid + 1 } else { hi = mid }
        }
        var best: Int?
        var bestY = Double.infinity, bestTime = Double.infinity
        while lo < points.count, points[lo].date <= last {
            let point = points[lo]
            let value = usesTokens ? Double(point.promptTokens) : point.occupancy
            let dy = target.flatMap { t in value.map { abs($0 - t) } } ?? Double.infinity
            let dt = abs(point.date.timeIntervalSince(date))
            if dy < bestY || (dy == bestY && dt < bestTime) {
                best = lo
                bestY = dy
                bestTime = dt
            }
            lo += 1
        }
        guard let best, points[best].id != pinned?.id else { return }
        pinned = (best, points[best].id)
    }

    private func axisTime(_ date: Date) -> String {
        let seconds = series.domain.upperBound.timeIntervalSince(series.domain.lowerBound)
        if seconds < 300 { return date.formatted(.dateTime.hour().minute().second()) }
        if seconds < 86_400 { return date.formatted(.dateTime.hour().minute()) }
        if seconds < 3 * 86_400 { return date.formatted(.dateTime.month(.defaultDigits).day().hour()) }
        return date.formatted(.dateTime.month(.defaultDigits).day())
    }
}

private struct ExecutionAgentsCard: View {
    let snapshot: ExecutionSnapshot
    let openSession: (String) -> Void
    @ViewState private var collapsed = Set<String>()
    private var nodes: [ExecutionAgent] {
        let all = Dictionary(uniqueKeysWithValues: snapshot.agents.map { ($0.id, $0) })
        return snapshot.agents.filter { node in
            var parent = node.parentID, seen = Set<String>()
            while let id = parent, seen.insert(id).inserted {
                if collapsed.contains(id) { return false }
                parent = all[id]?.parentID
            }
            return true
        }
    }

    var body: some View {
        GlassCard(padding: 12, spacing: 8) {
            CardHeader(title: "代理协作树", subtitle: "父子关系来自记录；普通分叉单独标记", symbol: "point.3.connected.trianglepath.dotted", tag: "agents") {
                Button(collapsed.isEmpty ? "折叠分支" : "展开全部") {
                    collapsed = collapsed.isEmpty ? Set(snapshot.agents.filter { !$0.childrenIDs.isEmpty }.map(\.id)) : []
                }.controlSize(.small)
            }
            if snapshot.agents.contains(where: { $0.unpriced > 0 }) {
                Text("部分响应未定价；带“部分定价”的金额仅含已定价记录。")
                    .font(.mono(9.5)).foregroundStyle(Palette.warning)
            }
            HStack {
                Text("会话 / 代理").frame(maxWidth: .infinity, alignment: .leading)
                Text("自身用量").frame(width: 140, alignment: .trailing)
                Text("含子级合计").frame(width: 140, alignment: .trailing)
            }.font(.mono(9.5)).foregroundStyle(.secondary)
            LazyVStack(spacing: 0) {
                ForEach(nodes) { node in
                    agentRow(node)
                    Divider()
                }
            }
            Text("自身与含子级合计不能相加。合计按全局时间与来源计算；祖先节点可能包含未在此列出的其他分支。点击会话查看其自身执行记录。")
                .font(.mono(9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func agentRow(_ node: ExecutionAgent) -> some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: CGFloat(min(node.depth, 8) * 12), height: 1)
            Button {
                if collapsed.contains(node.id) { collapsed.remove(node.id) } else { collapsed.insert(node.id) }
            } label: { Image(systemName: collapsed.contains(node.id) ? "chevron.right" : "chevron.down").frame(width: 12) }
                .buttonStyle(.plain).disabled(node.childrenIDs.isEmpty).opacity(node.childrenIDs.isEmpty ? 0.25 : 1)
                .accessibilityLabel(collapsed.contains(node.id) ? "展开子代理" : "折叠子代理")
            Button { openSession(node.id) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(node.label).font(.mono(11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        Text(ExecutionFormat.model(node.model)).lineLimit(1)
                        if node.forkParentID != nil { Text("分叉") }
                        if node.parentID == nil { Text("根节点") }
                    }.font(.mono(9)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("打开该会话的执行记录")
            amount(tokens: node.directTokens, cost: node.directCost, unpriced: node.unpriced)
            amount(tokens: node.subtreeTokens, cost: node.subtreeCost, unpriced: node.subtreeUnpriced)
        }.padding(.vertical, 8)
    }
    private func amount(tokens: Int, cost: Double, unpriced: Int) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            RollingNumber(Fmt.tokens(tokens) + " tok", value: Double(tokens)).font(.mono(10.5)).monospacedDigit()
            RollingNumber(cost == 0 && unpriced > 0 ? "价格缺失" : Fmt.money(cost) + (unpriced > 0 ? " · 部分定价" : ""), value: cost == 0 && unpriced > 0 ? nil : cost)
                .font(.mono(9)).foregroundStyle(.secondary)
        }.frame(width: 140, alignment: .trailing)
    }
}

private struct ExecutionToolsCard: View {
    let snapshot: ExecutionSnapshot
    @ViewState private var selectedActivityID: String?
    private var slowest: [ExecutionActivity] {
        snapshot.activities.filter { $0.kind != .model && $0.durationMs != nil }
            .sorted { ($0.durationMs ?? 0) > ($1.durationMs ?? 0) }.prefix(12).map { $0 }
    }
    private var maxDuration: Double { max(1, snapshot.tools.map(\.summedDurationMs).max() ?? 1) }
    private var nonzeroExits: Int { snapshot.tools.filter { $0.kind == .command }.reduce(0) { $0 + $1.nonzeroExits } }
    private var fileChanges: Int { snapshot.tools.reduce(0) { $0 + $1.fileChanges } }

    var body: some View {
        VStack(spacing: 10) {
            ToolPartnersCard(snapshot: snapshot)
            GlassCard(padding: 12, spacing: 8) {
                CardHeader(title: "工具活动谱", subtitle: "累计操作耗时允许重叠，不代表任务墙钟总时间", symbol: "wrench.and.screwdriver", tag: "tools")
                ForEach(snapshot.tools) { tool in toolRow(tool) }
                RollingNumber("命令非零退出 \(nonzeroExits) 次 · 文件操作 \(fileChanges) 次")
                    .font(.mono(10, weight: .medium)).foregroundStyle(.secondary)
                Text("命令非零退出单独计数，不等于任务失败；文件数是编辑活动，不代表最终产出。")
                    .font(.mono(9.5)).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
            GlassCard(padding: 12, spacing: 8) {
                CardHeader(title: "耗时较长的操作", subtitle: "最多列出 12 项；不显示原始命令、参数或文件路径", symbol: "clock", tag: "slow")
                if slowest.isEmpty { EmptyHint(text: "当前范围没有已记录耗时的工具操作") }
                ForEach(slowest) { activity in
                    slowRow(activity)
                    Divider()
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toolRow(_ tool: ExecutionToolSummary) -> some View {
        HStack(spacing: 12) {
            Text(tool.kind.label).font(.mono(10.5)).frame(width: 104, alignment: .leading)
            MeterBar(fraction: tool.summedDurationMs / maxDuration, color: Palette.accent, height: 3)
            RollingNumber("\(tool.count) 次", value: Double(tool.count)).frame(width: 60, alignment: .trailing)
            RollingNumber(tool.timedCount == 0 ? "—" : ExecutionFormat.duration(tool.summedDurationMs), value: tool.timedCount == 0 ? nil : tool.summedDurationMs).frame(width: 90, alignment: .trailing)
            RollingNumber("\(tool.timedCount)/\(tool.count) 有耗时").foregroundStyle(.secondary).frame(width: 115, alignment: .trailing)
        }.font(.mono(10)).padding(.vertical, 4)
        .help("非零退出 \(tool.nonzeroExits) 次；文件操作 \(tool.fileChanges) 次")
    }

    private func slowRow(_ activity: ExecutionActivity) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { selectedActivityID = selectedActivityID == activity.id ? nil : activity.id } label: {
                HStack {
                    Text(ExecutionFormat.time(activity.endedAt)).frame(width: 110, alignment: .leading)
                    Text(activity.kind.label).frame(maxWidth: .infinity, alignment: .leading)
                    Text(ExecutionFormat.status(activity.status)).foregroundStyle(.secondary)
                    RollingNumber(ExecutionFormat.duration(activity.durationMs), value: activity.durationMs).frame(width: 95, alignment: .trailing)
                    Image(systemName: selectedActivityID == activity.id ? "chevron.up" : "chevron.down").font(.system(size: 9))
                }.font(.mono(10.5)).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if selectedActivityID == activity.id {
                HStack(spacing: 14) {
                    Text("开始 " + (activity.startedAt.map(ExecutionFormat.time) ?? "未记录"))
                    Text("结束 " + ExecutionFormat.time(activity.endedAt))
                    if let code = activity.exitCode { RollingNumber("退出码 \(code)", value: Double(code)) }
                    if activity.fileChanges > 0 { RollingNumber("\(activity.fileChanges) 个文件操作", value: Double(activity.fileChanges)) }
                }.font(.mono(9.5)).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 5)
    }
}

private enum ExecutionMatrixMetric: String, CaseIterable, Identifiable {
    case tokens = "Token", cost = "API 金额", duration = "总耗时中位数", firstToken = "首 Token 中位数"
    var id: String { rawValue }
    func value(_ cell: ExecutionMatrixCell) -> Double? {
        switch self {
        case .tokens: Double(cell.tokens)
        case .cost: cell.cost
        case .duration: cell.medianDurationMs
        case .firstToken: cell.medianFirstTokenMs
        }
    }
    func text(_ cell: ExecutionMatrixCell) -> String {
        switch self {
        case .tokens: Fmt.tokens(cell.tokens)
        case .cost: Fmt.money(cell.cost)
        case .duration: ExecutionFormat.duration(cell.medianDurationMs)
        case .firstToken: ExecutionFormat.duration(cell.medianFirstTokenMs)
        }
    }
    func samples(_ cell: ExecutionMatrixCell) -> Int {
        switch self {
        case .tokens, .cost: cell.turns
        case .duration: cell.durationSamples
        case .firstToken: cell.firstTokenSamples
        }
    }
}

private struct ExecutionMatrixCard: View {
    let snapshot: ExecutionSnapshot
    var staticPreview = false
    @ViewState private var metric: ExecutionMatrixMetric = .tokens
    @ViewState private var selectedID: String?
    private var models: [String] { Set(snapshot.matrix.map(\.model)).sorted() }
    private var efforts: [String] {
        let rank = ["minimal", "low", "medium", "high", "xhigh", "ultra", "unknown"]
        return Set(snapshot.matrix.map(\.effort)).sorted {
            (rank.firstIndex(of: $0) ?? 99, $0) < (rank.firstIndex(of: $1) ?? 99, $1)
        }
    }
    private var maximum: Double { max(1, snapshot.matrix.compactMap(metric.value).max() ?? 1) }
    private var selected: ExecutionMatrixCell? { snapshot.matrix.first { $0.id == selectedID } }

    var body: some View {
        GlassCard(padding: 12, spacing: 10) {
            CardHeader(title: "模型 × 思考强度", subtitle: "每格显示当前范围的指标与可用样本数", symbol: "square.grid.3x3", tag: "effort") {
                Picker("矩阵指标", selection: $metric) {
                    ForEach(ExecutionMatrixMetric.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu).labelsHidden().frame(width: 155)
            }
            if metric == .cost && snapshot.coverage.unpriced > 0 {
                RollingNumber("\(snapshot.coverage.unpriced) 条响应未定价；带 * 的金额仅含已定价记录。")
                    .font(.mono(9.5)).foregroundStyle(Palette.warning)
            }
            if staticPreview {
                matrixGrid
            } else {
                ScrollView(.horizontal) { matrixGrid }
                    .frame(height: CGFloat(models.count * 55 + 24))
            }
            if let selected { selectedDetail(selected) }
            Text("颜色仅表示本指标大小；任务难度未控制，不能据此比较质量或推断因果。少样本照实标注，不生成评分。")
                .font(.mono(9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var matrixGrid: some View {
        VStack(alignment: .leading, spacing: 5) {
            matrixHeader
            ForEach(models, id: \.self) { model in matrixRow(model) }
        }
    }

    private var matrixHeader: some View {
        HStack(spacing: 5) {
            Text("模型").frame(width: 155, alignment: .leading)
            ForEach(efforts, id: \.self) { effort in
                Text(effort == "unknown" ? "未记录" : effort).frame(width: 106)
            }
        }.font(.mono(10)).foregroundStyle(.secondary)
    }
    private func matrixRow(_ model: String) -> some View {
        HStack(spacing: 5) {
            Text(ExecutionFormat.model(model)).font(.mono(10.5, weight: .medium))
                .lineLimit(2).frame(width: 155, alignment: .leading)
            ForEach(efforts, id: \.self) { effort in matrixCell(model, effort: effort) }
        }
    }
    private func usageSamples(_ cell: ExecutionMatrixCell) -> Int {
        snapshot.turns.filter { $0.model == cell.model && $0.effort == cell.effort && $0.totals.requests > 0 }.count
    }
    private func priceCoverage(_ cell: ExecutionMatrixCell) -> (requests: Int, unpriced: Int, pricedTurns: Int) {
        let turns = snapshot.turns.filter { $0.model == cell.model && $0.effort == cell.effort }
        let requests = turns.reduce(0) { $0 + $1.totals.requests }
        let unpriced = turns.reduce(0) { $0 + $1.totals.unpriced }
        let pricedTurns = turns.filter { $0.totals.requests > $0.totals.unpriced }.count
        return (requests, unpriced, pricedTurns)
    }
    private func cellSamples(_ cell: ExecutionMatrixCell) -> Int {
        switch metric {
        case .tokens: usageSamples(cell)
        case .cost: priceCoverage(cell).pricedTurns
        default: metric.samples(cell)
        }
    }
    private func cellText(_ cell: ExecutionMatrixCell) -> String {
        if (metric == .tokens || metric == .cost) && usageSamples(cell) == 0 { return "—" }
        if metric == .cost {
            let coverage = priceCoverage(cell)
            if coverage.requests > 0 && coverage.unpriced >= coverage.requests { return "未定价" }
        }
        return metric.text(cell) + (cell.unpriced > 0 && metric == .cost ? "*" : "")
    }
    private func sampleText(_ cell: ExecutionMatrixCell) -> String {
        "n=\(cellSamples(cell))" + (metric == .cost ? " 已定价" : "")
    }
    @ViewBuilder private func matrixCell(_ model: String, effort: String) -> some View {
        if let cell = snapshot.matrix.first(where: { $0.model == model && $0.effort == effort }) {
            let value = metric.value(cell)
            let opacity: Double = value == nil ? 0.025 : 0.05 + 0.18 * (value ?? 0) / maximum
            let outline: Color = selectedID == cell.id ? Palette.accent.opacity(0.8) : Color.clear
            let title = cellText(cell)
            let samples = sampleText(cell)
            let hint = [ExecutionFormat.model(model), effort, title, samples].joined(separator: " · ")
            Button { selectedID = cell.id } label: {
                VStack(spacing: 4) {
                    RollingNumber(title, value: value).font(.mono(12, weight: .medium)).lineLimit(1)
                    RollingNumber(samples)
                        .font(.mono(9)).foregroundStyle(.secondary)
                }.frame(width: 106, height: 50)
                    .background(Palette.accent.opacity(opacity),
                                in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(outline))
            }.buttonStyle(.plain).help(hint)
        } else {
            Text("—").font(.mono(11)).foregroundStyle(.tertiary).frame(width: 106, height: 50)
                .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 5))
        }
    }
    private func selectedDetail(_ cell: ExecutionMatrixCell) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(ExecutionFormat.model(cell.model) + " · " + ExecutionFormat.effort(cell.effort) + " · \(cell.turns) 轮")
                .font(.mono(10.5, weight: .medium))
            RollingNumber("总耗时中位数 " + ExecutionFormat.duration(cell.medianDurationMs) + "（n=\(cell.durationSamples)） · 首 Token "
                 + ExecutionFormat.duration(cell.medianFirstTokenMs) + "（n=\(cell.firstTokenSamples)）")
                .font(.mono(10)).foregroundStyle(.secondary)
            if cell.unpriced > 0 { RollingNumber("\(cell.unpriced) 条响应未定价").font(.mono(9.5)).foregroundStyle(Palette.warning) }
        }
    }
}

struct ExecutionCoverageCard: View {
    let snapshot: ExecutionSnapshot
    @ViewState private var expanded = false
    private var coverage: ExecutionCoverage { snapshot.coverage }

    var body: some View {
        GlassCard(padding: 10, spacing: 7) {
            CardHeader(title: "执行数据覆盖", subtitle: "来自当前筛选内的 Codex 日志", symbol: "checkmark.shield", tag: "coverage") {
                Button(expanded ? "收起" : "缺口明细") { expanded.toggle() }.controlSize(.small)
            }
            HStack(spacing: 18) {
                coverageItem("总耗时", coverage.timedTurns, coverage.turns)
                coverageItem("首 Token", coverage.firstTokenTurns, coverage.turns)
                coverageItem("轮次关联", coverage.linkedResponses, coverage.responses)
                coverageItem("上下文上限", coverage.contextResponses, coverage.responses)
                coverageItem("活动起止", coverage.positionedActivities, coverage.activities)
                coverageItem("已定价", coverage.pricedResponses, coverage.responses)
            }
            if expanded {
                RollingNumber("缺少总耗时 \(max(0, coverage.turns - coverage.timedTurns)) 轮；首 Token \(max(0, coverage.turns - coverage.firstTokenTurns)) 轮；未关联响应 \(max(0, coverage.responses - coverage.linkedResponses)) 条；未定价 \(max(0, coverage.unpriced)) 条。")
                    .font(.mono(9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("计数来自结构化记录；没有数据与 0 不同。轮次跨出筛选区间时，不把完整耗时混入当前范围。")
                    .font(.mono(9.5)).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func coverageItem(_ label: String, _ numerator: Int, _ denominator: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1)
            RollingNumber(ExecutionFormat.share(numerator, denominator), value: denominator > 0 ? Double(numerator) / Double(denominator) : nil).font(.mono(11, weight: .medium)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Deterministic, synthetic-data rendering entry point used by release diagnostics.
struct ExecutionPreviewView: View {
    let snapshot: ExecutionSnapshot
    let section: String
    @ViewBuilder var body: some View {
        switch section {
        case "agents": ExecutionAgentsCard(snapshot: snapshot, openSession: { _ in })
        case "tools": ExecutionToolsCard(snapshot: snapshot)
        case "models": ExecutionMatrixCard(snapshot: snapshot, staticPreview: true)
        default:
            if let turn = snapshot.turns.first {
                VStack(spacing: 10) {
                    ExecutionScoreCard(turn: turn)
                    ExecutionHealthCard(snapshot: snapshot, sessionID: turn.threadID, turnID: turn.id, staticPreview: true)
                }
            } else { EmptyHint(text: "暂无合成轮次") }
        }
    }
}
