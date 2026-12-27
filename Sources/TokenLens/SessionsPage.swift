import SwiftUI
import Charts

struct SessionLogFilter: Equatable {
    static let defaultSort = [KeyPathComparator(\SessionRow.end, order: .reverse)]
    var query = ""
    var client: Client?
    var sort = Self.defaultSort

    /// Snapshot.sessions already comes newest first. Filtering preserves that order.
    func apply(to rows: [SessionRow]) -> [SessionRow] {
        let matches: [SessionRow]
        if client == nil && query.isEmpty { matches = rows }
        else {
            matches = rows.filter { s in
                !Task.isCancelled && (client == nil || s.client == client)
                    && (query.isEmpty || s.title.localizedCaseInsensitiveContains(query)
                        || s.project.localizedCaseInsensitiveContains(query)
                        || (s.branch?.localizedCaseInsensitiveContains(query) ?? false)
                        || s.models.contains { $0.localizedCaseInsensitiveContains(query) })
            }
        }
        return sort == Self.defaultSort || Task.isCancelled ? matches : matches.sorted(using: sort)
    }
}

struct SessionListResult: Sendable {
    let rows: [SessionRow]
    var indices: [String: Int] = [:]
    var perClient: [Client: Int] = [:]
    var requests = 0
    var cost = 0.0
    var unpriced = false
    var longest: SessionRow?
    var biggest: SessionRow?

    init(rows: [SessionRow]) {
        self.rows = rows
        for (index, row) in rows.enumerated() {
            if Task.isCancelled { return }
            indices[row.id] = index
            perClient[row.client, default: 0] += 1
            requests += row.requests
            cost += row.cost
            unpriced = unpriced || row.totals.unpriced > 0
            if longest == nil || row.duration > longest!.duration { longest = row }
            if biggest == nil || row.tokens > biggest!.tokens { biggest = row }
        }
    }
}

struct SessionListQuery: Equatable {
    let filter: SessionLogFilter
    let interval: DateInterval
    let vendor: Vendor?
    var client: Client? = nil
    let currency: Currency
    let generation: Int

    func sharesScope(with other: Self) -> Bool {
        filter == other.filter && interval == other.interval && vendor == other.vendor
            && client == other.client && currency == other.currency
    }
}

@Observable
final class SessionBrowserState {
    var selection: SessionRow.ID?
    var showInspector = false
    var applied: SessionListQuery?
    var result = SessionListResult(rows: [])
}

struct SessionsPage: View {
    @Environment(UsageStore.self) private var store
    @Binding var filter: SessionLogFilter
    @Bindable var browser: SessionBrowserState

    var body: some View {
        history.padding(14)
    }

    private var history: some View {
        let key = SessionListQuery(filter: filter, interval: store.snapshot.interval, vendor: store.snapshot.vendor, client: store.snapshot.client,
                                   currency: store.settings.displayBook.display, generation: store.analysisGeneration)
        let loaded = browser.applied?.sharesScope(with: key) == true
        let result = browser.result
        let rows = loaded ? result.rows : []
        return VStack(spacing: 10) {
            SummaryStrip(items: summary(loaded ? result : nil))
            HStack(spacing: 10) {
                ClientFilterPicker(client: $filter.client)
                if filter.client != nil || !filter.query.isEmpty {
                    Button(tr("清除筛选")) { filter.client = nil; filter.query = "" }.buttonStyle(.link)
                }
                Spacer(minLength: 4)
                RangePicker()
            }
            GlassCard(padding: 8) {
                // Do not insert an empty NSTableView and replace all rows while
                // AppKit is still asking its delegate to measure the first batch.
                if browser.applied == nil {
                    LensLoadingStatus(tr("正在整理会话…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SessionTable(rows: rows, selection: $browser.selection, sortOrder: $filter.sort)
                    .contextMenu(forSelectionType: SessionRow.ID.self) { ids in
                        if let id = ids.first {
                            Button(tr("查看详情")) { browser.selection = id; browser.showInspector = true }
                            if let file = store.filePath(for: id) {
                                Button(tr("在访达中显示记录文件")) { NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "") }
                            }
                            Button(tr("拷贝会话 ID")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(id, forType: .string)
                            }
                        }
                    } primaryAction: { ids in
                        if let id = ids.first { browser.selection = id; browser.showInspector = true }
                    }
                }
            }
            HStack {
                PageSearchField(text: $filter.query, prompt: tr("搜索会话、项目、分支或模型"))
                    .frame(minWidth: 100, idealWidth: 205, maxWidth: 240)
                Spacer()
            }
        }
        .task(id: key) {
            guard browser.applied != key else { return }
            if !filter.query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
            }
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在整理会话…"), since: loadStarted) }
            let input = store.snapshot.sessions
            let worker = Task.detached(priority: .userInitiated) {
                SessionListResult(rows: key.filter.apply(to: input))
            }
            let fresh = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, filter == key.filter, store.analysisGeneration == key.generation else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                browser.result = fresh
                browser.applied = key
                if let id = browser.selection, fresh.indices[id] == nil {
                    browser.selection = nil
                    browser.showInspector = false
                }
            }
        }
        .onChange(of: browser.selection) { _, new in if new != nil { browser.showInspector = true } }

    }

    private func summary(_ result: SessionListResult?) -> [SummaryStrip.Item] {
        guard let result else {
            return [tr("会话"), tr("平均请求"), tr("平均费用"), tr("最长会话"), tr("最大会话")].map { .init(label: $0, value: "…") }
        }
        let n = max(1, result.rows.count)
        return [
            .init(label: tr("会话"), value: "\(result.rows.count)",
                  note: Client.allCases.compactMap { c in result.perClient[c].map { "\(c.short) \($0)" } }.joined(separator: " · ")),
            .init(label: tr("平均请求"), value: "\(result.requests / n)", note: tr("次/会话")),
            .init(label: tr("平均费用"), value: result.rows.isEmpty || result.unpriced ? "—" : Fmt.money(result.cost / Double(n)), note: tr("/会话")),
            .init(label: tr("最长会话"), value: result.longest.map { Fmt.shortDuration($0.duration) } ?? "—"),
            .init(label: tr("最大会话"), value: result.biggest.map { Fmt.tokens($0.tokens) } ?? "—", note: result.biggest.map { Fmt.coveredMoney($0.totals) }),
        ]
    }
}

struct SessionTable: View {
    let rows: [SessionRow]
    @Binding var selection: SessionRow.ID?
    @Binding var sortOrder: [KeyPathComparator<SessionRow>]
    @ViewState private var columns = ColumnStore<SessionRow>(key: "sessions").load()

    var body: some View {
        Table(of: SessionRow.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
            Group {
                TableColumn(tr("会话"), value: \SessionRow.title) { (s: SessionRow) in SessionTitleCell(row: s) }
                    .width(min: 160, ideal: 260).customizationID("title")
                TableColumn(tr("项目"), value: \SessionRow.project) { (s: SessionRow) in
                    HStack(spacing: 4) {
                        Text(s.project).lineLimit(1)
                        if let b = s.branch { TagLabel(text: b) }
                    }
                    .help(s.branch.map { s.project + " · " + $0 } ?? s.project)
                }
                .width(min: 70, ideal: 140).customizationID("project")
                TableColumn(tr("最近活跃"), value: \SessionRow.end) { (s: SessionRow) in Text(Fmt.stamp(s.end)) }
                    .width(min: 76, ideal: 92).customizationID("end")
            }
            Group {
                TableColumn(tr("活跃"), value: \SessionRow.duration) { (s: SessionRow) in
                    Text(Fmt.shortDuration(s.duration)).foregroundStyle(.secondary)
                        .help(tr("实际工作时间（超过 30 分钟的间隔不计）；从首次到最后一次响应共 ") + Fmt.shortDuration(s.span))
                }
                .width(min: 40, ideal: 54).customizationID("duration")
                TableColumn(tr("请求"), value: \SessionRow.requests) { (s: SessionRow) in RollingNumber("\(s.requests)", value: Double(s.requests)) }
                    .width(min: 36, ideal: 44).customizationID("req")
                TableColumn(tr("平均上下文"), value: \SessionRow.avgPrompt) { (s: SessionRow) in RollingNumber(Fmt.tokens(s.avgPrompt), value: Double(s.avgPrompt)) }
                    .width(min: 50, ideal: 64).customizationID("ctx")
                TableColumn("Token", value: \SessionRow.tokens) { (s: SessionRow) in RollingNumber(Fmt.tokens(s.tokens), value: Double(s.tokens)).fontWeight(.semibold) }
                    .width(min: 50, ideal: 64).customizationID("tokens")
                TableColumn(tr("费用"), value: \SessionRow.cost) { (s: SessionRow) in RollingNumber(Fmt.coveredMoney(s.totals), value: s.cost) }
                    .width(min: 50, ideal: 72).customizationID("cost")
            }
        } rows: {
            ForEach(rows) { TableRow($0) }
        }
        .font(.mono(11))
        .monospacedDigit()
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .onChange(of: columns) { _, c in ColumnStore<SessionRow>(key: "sessions").save(c) }
    }
}

private struct SessionTitleCell: View {
    let row: SessionRow

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: row.vendor.symbol)
                .font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(row.vendor.color))
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title).fontWeight(.medium).lineLimit(1)
                Text(([row.clientName] + row.models).joined(separator: " · ")).font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .help(row.title)
    }
}

struct SessionInspector: View {
    let row: SessionRow
    @Environment(UsageStore.self) private var store
    @ViewState private var hovered: Date?
    @ViewState private var showTimeline = false
    @ViewState private var showExecution = false
    @ViewState private var showModelComparison = false
    @ViewState private var loadedScope = ""
    private var scope: String { "\(row.id)|\(store.analysisGeneration)" }
    @ViewState private var timeline = SessionTimeline()
    @ViewState private var preview: [AnalysisRecord] = []

    var body: some View {
        let requests = preview
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(row.vendor.label + " · " + localizedLabel(row.client.rawValue), systemImage: row.vendor.symbol)
                        .font(.mono(11, weight: .medium)).foregroundStyle(.secondary)
                    Text(row.title).font(.mono(15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(tr("\(row.project) · \(row.start.formatted(.dateTime.locale(AppLanguage.displayLocale).month().day().hour().minute())) 起 · 活跃 \(Fmt.shortDuration(row.duration))")
                         + (row.span > row.duration * 1.5 && row.span > 3600 ? tr("（跨 \(Fmt.shortDuration(row.span))）") : ""))
                        .font(.mono(11)).foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    inspectorStat("Token", Fmt.tokens(timeline.totals.total))
                    inspectorStat(tr("API 等价"), Fmt.coveredMoney(timeline.totals))
                    if timeline.estimatedReplies > 0 && timeline.measuredRequests == 0 {
                        inspectorStat(tr("估算回复"), "\(timeline.estimatedReplies)")
                    } else {
                        inspectorStat(tr("实测请求"), "\(timeline.measuredRequests)")
                    }
                    inspectorStat(tr("命中率"), Fmt.percent(timeline.totals.hitRate))
                }

                ViewThatFits(in: .horizontal) {
                    HStack { sessionActions }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { sessionActions }
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Token 构成")).font(.mono(12, weight: .semibold))
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(TokenKind.allCases) { k in
                                let share = timeline.totals.share(k)
                                if share > 0 {
                                    RoundedRectangle(cornerRadius: 3).fill(k.color)
                                        .frame(width: max(3, (geo.size.width - 6) * share))
                                }
                            }
                        }
                    }
                    .frame(height: 10)
                    ForEach(TokenKind.allCases) { k in
                        HStack {
                            Swatch(color: k.color, size: 8)
                            Text(k.label).font(.mono(11))
                            Spacer()
                            RollingNumber(Fmt.tokens(timeline.totals.value(k)), value: Double(timeline.totals.value(k))).font(.mono(11, weight: .medium).monospacedDigit())
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("细节")).font(.mono(12, weight: .semibold))
                    let t = timeline.totals
                    detail(tr("思考"), t.thinking > 0 ? Fmt.tokens(t.thinking) + tr(" · 占输出 ") + Fmt.percent(t.thinkingShare) : "—")
                    detail(tr("平均耗时"), t.latencyCount > 0 ? String(format: "%.1fs · %d tok/s", t.avgLatency, Int(t.outputSpeed)) : "—")
                    detail(tr("联网调用"), t.webCalls > 0 ? tr("\(t.webCalls) 次") : "—")
                    detail(tr("压缩与后台"), t.hiddenTokens > 0 ? Fmt.tokens(t.hiddenTokens) + " · " + Fmt.money(t.hiddenCost) : "—")
                }

                let compactions = store.snapshot.compactions.filter { $0.sessionId == row.id }
                if !compactions.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("会话压缩")).font(.mono(12, weight: .semibold))
                        ForEach(compactions, id: \.id) { c in
                            HStack(spacing: 6) {
                                Text(Fmt.stamp(c.date)).foregroundStyle(.secondary)
                                Text(c.trigger == "manual" ? tr("手动") : tr("自动"))
                                Spacer()
                                RollingNumber(Fmt.tokens(c.preTokens) + "→" + Fmt.tokens(c.postTokens)).foregroundStyle(.secondary)
                                RollingNumber(Fmt.coveredMoney(c.amount), value: c.amount.entirelyUnpriced ? nil : c.amount.value)
                                if c.estimated { TagLabel(text: tr("估算")) }
                            }
                            .font(.mono(11).monospacedDigit())
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(tr("请求上下文")).font(.mono(12, weight: .semibold))
                        Spacer()
                        Button(tr("展开时间轴")) { showTimeline = true }.controlSize(.small)
                    }
                    if timeline.estimatedReplies > 0 {
                        Text(tr("Claude 对话估算 \(timeline.estimatedReplies) 条 · ") + Fmt.tokens(timeline.estimatedReplyTokens) + " tok")
                            .font(.mono(10)).foregroundStyle(.secondary)
                    }
                    if !requests.isEmpty {
                        Chart(requests.indices, id: \.self) { i in
                            let e = requests[i].event
                            if !e.kind.isHidden {
                                BarMark(x: .value(tr("时间"), e.date), y: .value(tr("上下文"), e.promptSize), width: .fixed(3))
                                    .foregroundStyle(e.vendor.color)
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                                AxisValueLabel(format: .dateTime.hour().minute())
                            }
                        }
                        .chartYAxis {
                            AxisMarks(values: .automatic(desiredCount: 3)) { v in
                                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.compact(d)) } }
                            }
                        }
                        .frame(height: 120)
                    } else if loadedScope == scope && timeline.estimatedReplies == 0 {
                        Text(tr("当前范围没有实测请求")).font(.mono(10)).foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("模型")).font(.mono(12, weight: .semibold))
                    ForEach(row.models, id: \.self) { m in
                        Text(m).font(.mono(11)).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let file = row.file {
                        Button {
                            NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "")
                        } label: { Label(tr("在访达中显示记录文件"), systemImage: "folder") }
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(row.id, forType: .string)
                    } label: { Label(tr("拷贝会话 ID"), systemImage: "doc.on.doc") }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(16)
        }
        .task(id: scope) {
            let requestedScope = scope
            let result = await store.timeline(for: row.id, fullSession: false)
            guard !Task.isCancelled else { return }
            let sample = await Task.detached(priority: .userInitiated) { SessionTimeline.sampled(result.requests, limit: 120) }.value
            guard !Task.isCancelled, scope == requestedScope else { return }
            timeline = result; preview = sample
            loadedScope = requestedScope
        }
        .lensSheet(isPresented: $showModelComparison) {
            ModelSimulationSheet(title: row.title, timeline: timeline, revision: loadedScope,
                                 isCurrent: loadedScope == scope)
        }
        .lensSheet(isPresented: $showTimeline) { SessionTimelineView(sessionID: row.id, title: row.title) }
        .lensSheet(isPresented: $showExecution) { ExecutionSessionView(sessionID: row.id) }
    }

    @ViewBuilder private var sessionActions: some View {
        Button { showModelComparison = true } label: {
            Label(tr("换模型试算"), systemImage: "arrow.left.arrow.right")
        }
        if row.client != .chat {
            Button { showExecution = true } label: {
                Label(tr("执行分析"), systemImage: "chart.bar.doc.horizontal")
            }
            .help(tr("执行乐谱与协作"))
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.mono(11)).foregroundStyle(.secondary)
            Spacer()
            RollingNumber(value).font(.mono(11, weight: .medium).monospacedDigit())
        }
    }

    private func inspectorStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.mono(10)).foregroundStyle(.secondary)
            RollingNumber(value).font(.mono(13, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
