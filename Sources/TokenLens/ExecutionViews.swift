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
        if totals.requests > 0 && totals.unpriced >= totals.requests { return "未定价" }
        return Fmt.money(totals.cost) + (totals.unpriced > 0 ? "*" : "")
    }
    static func time(_ date: Date) -> String { date.formatted(.dateTime.month(.defaultDigits).day().hour().minute()) }
    static func share(_ numerator: Int, _ denominator: Int) -> String {
        denominator == 0 ? "—" : "\(numerator)/\(denominator)"
    }
}

struct ExecutionPage: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        ExecutionWorkspace(snapshot: store.execution, scope: store.snapshot.range.longLabel + " · " + (store.vendorFilter?.label ?? "全部来源"))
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
                ExecutionWorkspace(snapshot: snapshot, scope: "当前筛选 · " + store.snapshot.range.longLabel)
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
                    content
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
    private var turns: [ExecutionTurn] { snapshot.turns.sorted { $0.date > $1.date } }
    private var selected: ExecutionTurn? { turns.first { $0.id == selectedID } ?? turns.first }

    var body: some View {
        VStack(spacing: 10) {
            if let selected {
                ExecutionScoreCard(turn: selected)
                ExecutionHealthCard(snapshot: snapshot, sessionID: selected.threadID)
            }
            GlassCard(padding: 12, spacing: 8) {
                CardHeader(title: "任务轮次", subtitle: "一轮可包含多个模型请求与并行工具", symbol: "list.bullet.rectangle", tag: "turns") {
                    pagination
                }
                if turns.contains(where: { $0.totals.unpriced > 0 }) {
                    Text("* 金额仅含已定价响应；全部缺少价格时显示“未定价”。").font(.mono(9)).foregroundStyle(Palette.warning)
                }
                ForEach(Array(turns.dropFirst(page * pageSize).prefix(pageSize))) { turn in
                    turnRow(turn)
                    Divider()
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: snapshot.turns.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
            page = min(page, max(0, (ids.count - 1) / pageSize))
        }
    }

    private var pagination: some View {
        HStack(spacing: 8) {
            Text("\(turns.count) 轮").font(.mono(10)).foregroundStyle(.secondary)
            Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(page == 0).help("上一页轮次")
            Text(turns.isEmpty ? "0/0" : "\(page + 1)/\((turns.count + pageSize - 1) / pageSize)").font(.mono(10))
            Button { page += 1 } label: { Image(systemName: "chevron.right") }
                .disabled((page + 1) * pageSize >= turns.count).help("下一页轮次")
        }.controlSize(.small)
    }

    private func turnRow(_ turn: ExecutionTurn) -> some View {
        Button { selectedID = turn.id } label: {
            HStack(spacing: 10) {
                Circle().fill(selected?.id == turn.id ? Palette.accent : Color.secondary.opacity(0.3)).frame(width: 5, height: 5)
                Text(ExecutionFormat.time(turn.date)).frame(width: 104, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(turn.project.isEmpty ? "未归属项目" : turn.project).lineLimit(1).truncationMode(.middle)
                    Text(ExecutionFormat.model(turn.model) + " · " + ExecutionFormat.effort(turn.effort))
                        .font(.mono(9.5)).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(ExecutionFormat.status(turn.status)).font(.mono(9.5)).foregroundStyle(.secondary).frame(width: 65)
                Text(ExecutionFormat.duration(turn.durationMs)).frame(width: 75, alignment: .trailing)
                Text(ExecutionFormat.tokens(turn.totals)).frame(width: 70, alignment: .trailing)
                Text(ExecutionFormat.money(turn.totals)).frame(width: 80, alignment: .trailing).foregroundStyle(.secondary)
            }.font(.mono(10.5)).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct ExecutionScoreCard: View {
    let turn: ExecutionTurn
    var staticPreview = false
    @ViewState private var selectedActivityID: String?
    private var selectedActivity: ExecutionActivity? { turn.activities.first { $0.id == selectedActivityID } }

    var body: some View {
        GlassCard(padding: 12, spacing: 10) {
            CardHeader(title: "执行乐谱", subtitle: ExecutionFormat.time(turn.date) + " · " + ExecutionFormat.model(turn.model),
                       symbol: "chart.bar.xaxis", tag: "score") {
                TagLabel(text: turn.isPartial ? "部分轮次" : ExecutionFormat.status(turn.status))
            }
            readouts
            ExecutionScore(turn: turn, selectedID: $selectedActivityID, staticPreview: staticPreview)
            activityDetail
            Text(turn.isPartial ? "此轮跨出筛选范围，用量只含范围内响应；完整耗时不进入汇总。时间片段保留记录的起止时间。" : "时间轨道允许并行重叠；空白仅代表未归因，不等同于模型思考。首 Token 等待是轮次级读数。")
                .font(.mono(9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if turn.totals.unpriced > 0 {
                Text("\(turn.totals.unpriced) 条响应未定价，金额只含已定价部分。")
                    .font(.mono(9.5)).foregroundStyle(Palette.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: turn.id) { _, _ in selectedActivityID = nil }
    }

    private var readouts: some View {
        HStack(spacing: 18) {
            readout("总耗时", ExecutionFormat.duration(turn.durationMs))
            readout("首 Token 等待", ExecutionFormat.duration(turn.firstTokenMs))
            readout("工具时间覆盖", ExecutionFormat.duration(turn.toolBusyMs))
            readout("未归因", ExecutionFormat.duration(turn.unassignedMs))
            Spacer(minLength: 0)
            readout("Token / API 等价", ExecutionFormat.tokens(turn.totals) + " · " + ExecutionFormat.money(turn.totals))
        }
    }
    private func readout(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.mono(9)).foregroundStyle(.secondary)
            Text(value).font(.mono(11.5, weight: .medium)).monospacedDigit().lineLimit(1)
        }
    }
    @ViewBuilder private var activityDetail: some View {
        if let activity = selectedActivity {
            HStack(spacing: 10) {
                TagLabel(text: activity.kind.label)
                if activity.isPartial { TagLabel(text: "区间内片段") }
                Text(ExecutionFormat.status(activity.status))
                Text(ExecutionFormat.duration(activity.durationMs))
                if let code = activity.exitCode { Text("退出码 \(code)") }
                if activity.fileChanges > 0 { Text("\(activity.fileChanges) 个文件操作") }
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
private struct ScoreLane: Identifiable {
    var id: String
    var label: String
    var activities: [ExecutionActivity]
}

private struct ExecutionScore: View {
    let turn: ExecutionTurn
    @Binding var selectedID: String?
    var staticPreview = false
    private var timed: [ExecutionActivity] {
        turn.activities.filter { a in a.startedAt.map { $0 <= a.endedAt } ?? false }
            .sorted { ($0.startedAt ?? $0.endedAt) < ($1.startedAt ?? $1.endedAt) }
    }
    private var lanes: [ScoreLane] {
        var result: [ScoreLane] = []
        for activity in timed.prefix(240) {
            let kind = activity.kind.label
            if let i = result.firstIndex(where: { $0.label == kind && ($0.activities.last?.endedAt ?? .distantPast) <= activity.startedAt! }) {
                result[i].activities.append(activity)
            } else {
                result.append(ScoreLane(id: "\(kind)|\(result.count)", label: kind, activities: [activity]))
            }
        }
        return result
    }
    private var start: Date { min(turn.startedAt ?? turn.date, timed.first?.startedAt ?? turn.date) }
    private var end: Date { max(start.addingTimeInterval(0.001), max(turn.endedAt ?? turn.date, timed.map(\.endedAt).max() ?? turn.date)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if timed.isEmpty {
                Text("此轮没有同时记录起止时间的工具活动").font(.mono(10)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                if staticPreview {
                    laneRows
                } else {
                    ScrollView(.vertical) { laneRows }
                        .frame(height: min(170, CGFloat(lanes.count * 20)))
                }
                HStack {
                    Text(start.formatted(.dateTime.hour().minute().second()))
                    Spacer()
                    Text(end.formatted(.dateTime.hour().minute().second()))
                }.font(.mono(9)).foregroundStyle(.tertiary).padding(.leading, 74)
            }
            let missing = turn.activities.count - timed.count
            if missing > 0 || timed.count > 240 {
                Text("\(missing) 项缺少起止时间" + (timed.count > 240 ? " · 绘制前 240 项；汇总保留完整活动" : ""))
                    .font(.mono(9)).foregroundStyle(.secondary)
            }
        }
    }

    private var laneRows: some View {
        VStack(spacing: 5) {
            ForEach(lanes) { lane in
                HStack(spacing: 10) {
                    Text(lane.label).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1).frame(width: 64, alignment: .leading)
                    laneTrack(lane).frame(height: 15)
                }
            }
        }
    }

    private func laneTrack(_ lane: ScoreLane) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.05)).frame(height: 1)
                ForEach(lane.activities) { activity in
                    activityBar(activity, width: geo.size.width)
                }
            }
        }
    }

    private func activityBar(_ activity: ExecutionActivity, width: CGFloat) -> some View {
        let duration = end.timeIntervalSince(start)
        let x = (activity.startedAt ?? activity.endedAt).timeIntervalSince(start) / duration * width
        let span = max(0, activity.endedAt.timeIntervalSince(activity.startedAt ?? activity.endedAt)) / duration * width
        let targetWidth = max(8, span)
        let selected = selectedID == activity.id
        return Button { selectedID = activity.id } label: {
            ZStack {
                Color.clear
                RoundedRectangle(cornerRadius: 2).fill(Palette.accent.opacity(selected ? 1 : 0.55))
                    .frame(width: max(0.7, span), height: selected ? 13 : 10)
            }.frame(width: targetWidth, height: 15).contentShape(Rectangle())
        }
        .buttonStyle(.plain).position(x: x + span / 2, y: 7.5)
        .help(activity.kind.label + " · " + ExecutionFormat.duration(activity.durationMs))
        .accessibilityLabel(activity.kind.label + "、" + ExecutionFormat.duration(activity.durationMs) + "、" + ExecutionFormat.status(activity.status))
    }
}

struct ExecutionHealthCard: View {
    let snapshot: ExecutionSnapshot
    var sessionID: String? = nil
    @Environment(UsageStore.self) private var store
    @ViewState private var selectedDate: Date?
    @ViewState private var detail: AnalysisRecord?
    private var threadID: String? { sessionID ?? snapshot.health.last?.threadID }
    private var points: [ExecutionHealthPoint] { snapshot.health.filter { $0.threadID == threadID } }
    private var marks: [ExecutionCompaction] { snapshot.compactions.filter { $0.threadID == threadID } }
    private var selected: ExecutionHealthPoint? {
        guard let selectedDate else { return points.last }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
    private var measured: [ExecutionHealthPoint] { points.filter { $0.occupancy != nil } }
    private var drawn: [ExecutionHealthPoint] {
        guard measured.count > 240 else { return measured }
        let strideSize = Int(ceil(Double(measured.count) / 80))
        var selected: [ExecutionHealthPoint] = []
        for start in stride(from: 0, to: measured.count, by: strideSize) {
            let bucket = Array(measured[start..<min(measured.count, start + strideSize)])
            let candidates = [bucket.first!, bucket.max { $0.promptTokens < $1.promptTokens }!, bucket.last!]
            var seen = Set<String>()
            selected += candidates.filter { seen.insert($0.id).inserted }.sorted { $0.date < $1.date }
        }
        return selected
    }

    var body: some View {
        GlassCard(padding: 12, spacing: 8) {
            CardHeader(title: "上下文健康", subtitle: "当前会话 · 已记录窗口占用与真实压缩", symbol: "waveform.path", tag: "context") {
                Text("\(marks.count) 次压缩").font(.mono(10)).foregroundStyle(.secondary)
            }
            if points.isEmpty {
                Text("当前范围没有可关联的 Codex 请求上下文").font(.mono(10)).foregroundStyle(.secondary)
            } else {
                healthSummary
                if !measured.isEmpty { healthChart.frame(height: 76) }
                else { Text("日志未返回上下文上限，不计算占用百分比。") .font(.mono(10)).foregroundStyle(.secondary) }
                Text("窗口上限覆盖 \(measured.count)/\(points.count) 请求 · 金色刻度仅来自真实压缩事件；不推断压缩率。")
                    .font(.mono(9)).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
        .sheet(item: $detail) { RecordDetailSheet(record: $0) }
        .onChange(of: threadID) { _, _ in selectedDate = nil }
    }

    private var healthSummary: some View {
        HStack(spacing: 12) {
            if let point = selected {
                Text("上下文 " + Fmt.tokens(point.promptTokens)).font(.mono(11, weight: .medium))
                Text("上限 " + (point.contextLimit.map(Fmt.tokens) ?? "—"))
                Text("缓存 " + Fmt.percent(point.cacheShare))
                Text(point.occupancy.map { Fmt.percent($0) + " 占用" } ?? "占用未知")
                Spacer(minLength: 0)
                Button("请求详情") { detail = store.exploration.records.first { $0.id == point.id } }
                    .controlSize(.small).disabled(!store.exploration.records.contains { $0.id == point.id })
            }
        }.font(.mono(10)).foregroundStyle(.secondary)
    }

    private var healthChart: some View {
        Chart {
            ForEach(drawn) { point in
                PointMark(x: .value("请求时间", point.date), y: .value("上下文占用", (point.occupancy ?? 0) * 100))
                    .foregroundStyle(Palette.accent.opacity(0.7)).symbolSize(8)
            }
            ForEach(marks) { mark in
                RuleMark(x: .value("真实压缩", mark.date)).foregroundStyle(Palette.warning.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let selectedDate {
                RuleMark(x: .value("选择", selectedDate)).foregroundStyle(Color.primary.opacity(0.4))
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartYScale(domain: 0...max(100, (measured.compactMap(\.occupancy).max() ?? 1) * 100))
        .chartYAxis { AxisMarks(position: .leading, values: [0, 50, 100]) { value in
            AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
            AxisValueLabel { if let n = value.as(Int.self) { Text("\(n)%").font(.mono(8)) } }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month(.defaultDigits).day().hour()).font(.mono(8)) } }
        .accessibilityLabel("本会话请求上下文占用散点；金色刻度为真实压缩事件")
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
            Text(Fmt.tokens(tokens) + " tok").font(.mono(10.5)).monospacedDigit()
            Text(cost == 0 && unpriced > 0 ? "价格缺失" : Fmt.money(cost) + (unpriced > 0 ? " · 部分定价" : ""))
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
            GlassCard(padding: 12, spacing: 8) {
                CardHeader(title: "工具活动谱", subtitle: "累计操作耗时允许重叠，不代表任务墙钟总时间", symbol: "wrench.and.screwdriver", tag: "tools")
                ForEach(snapshot.tools) { tool in toolRow(tool) }
                Text("命令非零退出 \(nonzeroExits) 次 · 文件操作 \(fileChanges) 次")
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
            Text("\(tool.count) 次").frame(width: 60, alignment: .trailing)
            Text(tool.timedCount == 0 ? "—" : ExecutionFormat.duration(tool.summedDurationMs)).frame(width: 90, alignment: .trailing)
            Text("\(tool.timedCount)/\(tool.count) 有耗时").foregroundStyle(.secondary).frame(width: 115, alignment: .trailing)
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
                    Text(ExecutionFormat.duration(activity.durationMs)).frame(width: 95, alignment: .trailing)
                    Image(systemName: selectedActivityID == activity.id ? "chevron.up" : "chevron.down").font(.system(size: 9))
                }.font(.mono(10.5)).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if selectedActivityID == activity.id {
                HStack(spacing: 14) {
                    Text("开始 " + (activity.startedAt.map(ExecutionFormat.time) ?? "未记录"))
                    Text("结束 " + ExecutionFormat.time(activity.endedAt))
                    if let code = activity.exitCode { Text("退出码 \(code)") }
                    if activity.fileChanges > 0 { Text("\(activity.fileChanges) 个文件操作") }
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
                Text("\(snapshot.coverage.unpriced) 条响应未定价；带 * 的金额仅含已定价记录。")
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
                    Text(title).font(.mono(12, weight: .medium)).lineLimit(1)
                    Text(samples)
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
            Text("总耗时中位数 " + ExecutionFormat.duration(cell.medianDurationMs) + "（n=\(cell.durationSamples)） · 首 Token "
                 + ExecutionFormat.duration(cell.medianFirstTokenMs) + "（n=\(cell.firstTokenSamples)）")
                .font(.mono(10)).foregroundStyle(.secondary)
            if cell.unpriced > 0 { Text("\(cell.unpriced) 条响应未定价").font(.mono(9.5)).foregroundStyle(Palette.warning) }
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
                Text("缺少总耗时 \(max(0, coverage.turns - coverage.timedTurns)) 轮；首 Token \(max(0, coverage.turns - coverage.firstTokenTurns)) 轮；未关联响应 \(max(0, coverage.responses - coverage.linkedResponses)) 条；未定价 \(max(0, coverage.unpriced)) 条。")
                    .font(.mono(9.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("计数来自结构化记录；没有数据与 0 不同。轮次跨出筛选区间时，不把完整耗时混入当前范围。")
                    .font(.mono(9.5)).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func coverageItem(_ label: String, _ numerator: Int, _ denominator: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1)
            Text(ExecutionFormat.share(numerator, denominator)).font(.mono(11, weight: .medium)).monospacedDigit()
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
                    ExecutionScoreCard(turn: turn, staticPreview: true)
                    ExecutionHealthCard(snapshot: snapshot, sessionID: turn.threadID)
                }
            } else { EmptyHint(text: "暂无合成轮次") }
        }
    }
}
