import SwiftUI
import Charts

struct RequestLogQuery: Equatable {
    var search = ""
    var client: Client?
    var sort = [KeyPathComparator(\FeedItem.date, order: .reverse)]
}

struct RequestLogResult {
    var query = RequestLogQuery()
    var generation = -1
    var rows: [FeedItem] = []
    var tokens = 0
    var amount = PricedAmount()
    static let pageSize = 100

    static func build(records: [AnalysisRecord], book: PriceBook, query: RequestLogQuery, generation: Int) -> Self {
        var result = Self(query: query, generation: generation)
        let term = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        for (index, record) in records.enumerated() {
            if Task.isCancelled { break }
            let e = record.event
            if let client = query.client, e.client != client { continue }
            if !term.isEmpty {
                let fields = [e.model, Pricing.displayName(e.model), e.project, e.branch ?? "", e.kind.label,
                              e.sessionId, record.title]
                guard fields.contains(where: { $0.localizedCaseInsensitiveContains(term) }) else { continue }
            }
            let row = UsageStore.feedItem(e, index: index, cost: record.cost, saved: book.savings(e))
            result.rows.append(row)
            result.tokens += row.total
            result.amount.add(row.cost)
        }
        if !Task.isCancelled { result.rows.sort(using: query.sort) }
        return result
    }

    func matches(_ query: RequestLogQuery, generation: Int) -> Bool {
        self.generation == generation && self.query == query
    }

    var pageCount: Int { max(1, (rows.count + Self.pageSize - 1) / Self.pageSize) }
    func page(_ number: Int) -> [FeedItem] {
        let start = min(max(0, number), pageCount - 1) * Self.pageSize
        return Array(rows[start..<min(start + Self.pageSize, rows.count)])
    }
}

struct RequestsPage: View {
    @Environment(UsageStore.self) private var store
    @Binding var query: RequestLogQuery
    @Binding var result: RequestLogResult
    @Binding var recentRequestID: String?
    @ViewState private var page = 0
    @ViewState private var selection: FeedItem.ID?
    @ViewState private var showInspector = false

    var body: some View {
        let ready = result.matches(query, generation: store.analysisGeneration)
        let currentPage = min(page, result.pageCount - 1)
        let rows = ready ? result.page(currentPage) : []
        let selected = selection.flatMap { id in rows.first { $0.id == id } }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("工具", selection: $query.client) {
                    Text("全部工具").tag(Client?.none)
                    ForEach(Client.allCases, id: \.self) { Text($0.short).tag(Client?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                RollingNumber(ready ? summary : "正在筛选…").font(.mono(10.5)).foregroundStyle(.secondary)
            }

            GlassCard(padding: 8) {
                // The table reports all its column widths as its minimum; cap that so the inspector fits (it scrolls sideways).
                RequestTable(rows: rows, selection: $selection, sortOrder: $query.sort)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                .contextMenu(forSelectionType: FeedItem.ID.self) { ids in
                    if let id = ids.first, let r = rows.first(where: { $0.id == id }) {
                        Button("拷贝会话 ID") { copy(r.sessionId) }
                        if let file = store.filePath(for: r.sessionId) {
                            Button("在访达中显示记录文件") { NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "") }
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Spacer()
                Button { page = currentPage - 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(!ready || currentPage == 0).accessibilityLabel("上一页")
                RollingNumber("\(currentPage + 1) / \(result.pageCount)", value: Double(currentPage + 1)).font(.mono(11)).monospacedDigit()
                Button { page = currentPage + 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(!ready || currentPage + 1 >= result.pageCount).accessibilityLabel("下一页")
            }.controlSize(.small)
        }
        .padding(14)
        .searchable(text: $query.search, placement: .toolbar, prompt: "搜索全部记录的模型、项目或会话")
        .onChange(of: query) { page = 0 }
        .onDisappear { recentRequestID = nil }
        .task(id: SearchKey(query: query, generation: store.analysisGeneration)) {
            // The shell owns the last result and the export uses the same rows.
            if result.matches(query, generation: store.analysisGeneration) {
                revealRecentRequest(in: result)
                return
            }
            let input = (store.exploration.records, store.settings.priceBook, query, store.analysisGeneration)
            let worker = Task.detached(priority: .userInitiated) {
                RequestLogResult.build(records: input.0, book: input.1, query: input.2, generation: input.3)
            }
            let output = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, output.query == query, output.generation == store.analysisGeneration else { return }
            result = output
            revealRecentRequest(in: output)
        }
        .onChange(of: recentRequestID) { _, target in
            if target != nil && ready { revealRecentRequest(in: result) }
        }
        .onChange(of: selection) { _, new in if new != nil { showInspector = true } }
        .inspector(isPresented: $showInspector) {
            Group {
                if let r = selected {
                    RequestInspector(item: r, sessionTitle: store.sessionTitle(r.sessionId), file: store.filePath(for: r.sessionId))
                } else {
                    ContentUnavailableView("选择一条请求", systemImage: "sidebar.right",
                                           description: Text("选中后可查看这次响应调用了哪些工具、为何停止、费用如何构成。"))
                }
            }
            .inspectorColumnWidth(min: 240, ideal: 290, max: 460)
        }
    }

    private func revealRecentRequest(in result: RequestLogResult) {
        guard let target = recentRequestID,
              let index = result.rows.firstIndex(where: { $0.id == target }) else { return }
        recentRequestID = nil
        page = index / RequestLogResult.pageSize
        selection = target
        showInspector = true
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    static func stamp(_ date: Date) -> String { stampFormatter.string(from: date) }

    static func money(_ cost: Double?) -> String {
        guard let cost else { return "未定价" }
        return Fmt.money(cost, digits: cost < 0.1 ? 4 : (cost < 10 ? 3 : 2))
    }

    private struct SearchKey: Equatable {
        let query: RequestLogQuery
        let generation: Int
    }

    private var summary: String {
        let missing = result.amount.unpriced > 0 ? " · \(result.amount.unpriced) 条缺价" : ""
        return "\(result.rows.count) 条 · \(Fmt.tokens(result.tokens)) tok · \(Fmt.coveredMoney(result.amount))" + missing
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

struct RequestTable: View {
    let rows: [FeedItem]
    @Binding var selection: FeedItem.ID?
    @Binding var sortOrder: [KeyPathComparator<FeedItem>]
    @ViewState private var columns = ColumnStore<FeedItem>(key: "requests.v2").load()

    var body: some View {
        Table(of: FeedItem.self, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
            Group {
                TableColumn("时间", value: \FeedItem.date) { (r: FeedItem) in
                    Text(RequestsPage.stamp(r.date)).foregroundStyle(.secondary)
                }
                .width(min: 88, ideal: 118).customizationID("time")
                TableColumn("类型", value: \FeedItem.kindName) { (r: FeedItem) in KindCell(kind: r.kind) }
                    .width(min: 40, ideal: 56).customizationID("kind")
                TableColumn("模型", value: \FeedItem.model) { (r: FeedItem) in ModelCell(item: r) }
                    .width(min: 90, ideal: 108).customizationID("model")
                TableColumn("工具", value: \FeedItem.clientName) { (r: FeedItem) in
                    Text(r.clientName).foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 96).customizationID("client").defaultVisibility(.hidden)
                TableColumn("项目", value: \FeedItem.project) { (r: FeedItem) in ProjectCell(item: r) }
                    .width(min: 80, ideal: 116).customizationID("project")
                TableColumn("上下文", value: \FeedItem.prompt) { (r: FeedItem) in NumberCell(value: r.prompt) }
                    .width(min: 44, ideal: 60).customizationID("ctx")
                TableColumn("新输入", value: \FeedItem.input) { (r: FeedItem) in NumberCell(value: r.input) }
                    .width(min: 40, ideal: 56).customizationID("input").defaultVisibility(.hidden)
            }
            Group {
                TableColumn("缓存读", value: \FeedItem.cacheRead) { (r: FeedItem) in NumberCell(value: r.cacheRead) }
                    .width(min: 44, ideal: 60).customizationID("read")
                TableColumn("缓存写", value: \FeedItem.cacheWrite) { (r: FeedItem) in NumberCell(value: r.cacheWrite) }
                    .width(min: 40, ideal: 56).customizationID("write").defaultVisibility(.hidden)
                TableColumn("输出", value: \FeedItem.output) { (r: FeedItem) in NumberCell(value: r.output) }
                    .width(min: 40, ideal: 54).customizationID("output")
                TableColumn("思考", value: \FeedItem.thinking) { (r: FeedItem) in NumberCell(value: r.thinking) }
                    .width(min: 40, ideal: 54).customizationID("thinking")
                TableColumn("命中", value: \FeedItem.hitRate) { (r: FeedItem) in
                    RollingNumber(Fmt.percent(r.hitRate, digits: 0), value: r.hitRate).foregroundStyle(.secondary)
                }
                .width(min: 36, ideal: 44).customizationID("hit")
                TableColumn("耗时", value: \FeedItem.latency) { (r: FeedItem) in
                    RollingNumber(r.latencyMs.map { String(format: "%.1fs", Double($0) / 1000) } ?? "—", value: r.latencyMs.map(Double.init)).foregroundStyle(.secondary)
                }
                .width(min: 40, ideal: 52).customizationID("latency")
                TableColumn("速度", value: \FeedItem.speed) { (r: FeedItem) in
                    RollingNumber(r.speed > 0 ? "\(Int(r.speed))/s" : "—", value: r.speed > 0 ? r.speed : nil).foregroundStyle(.secondary)
                }
                .width(min: 40, ideal: 52).customizationID("speed")
                TableColumn("费用", value: \FeedItem.costValue) { (r: FeedItem) in RollingNumber(RequestsPage.money(r.cost), value: r.cost) }
                    .width(min: 50, ideal: 70).customizationID("cost")
            }
        } rows: {
            ForEach(rows) { TableRow($0) }
        }
        .font(.mono(11))
        .monospacedDigit()
        .scrollContentBackground(.hidden)
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .onChange(of: columns) { _, c in ColumnStore<FeedItem>(key: "requests.v2").save(c) }
    }
}

private struct KindCell: View {
    let kind: EventKind
    var body: some View {
        if kind.isHidden { KindTag(kind: kind) } else { Text("—").foregroundStyle(.tertiary) }
    }
}

private struct ModelCell: View {
    let item: FeedItem
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(item.vendor.color).frame(width: 6, height: 6)
            Text(item.model)
        }
    }
}

private struct ProjectCell: View {
    let item: FeedItem
    var body: some View {
        HStack(spacing: 4) {
            Text(item.project).lineLimit(1)
            if let b = item.branch { TagLabel(text: b) }
        }
    }
}

private struct NumberCell: View {
    let value: Int
    var body: some View { RollingNumber(Fmt.tokens(value), value: Double(value)).monospacedDigit() }
}

/// The selected response: token and cost split, then a terminal-style log of what it did.
struct RequestInspector: View {
    let item: FeedItem
    let sessionTitle: String
    let file: String?
    @Environment(AppSettings.self) private var settings

    @ViewState private var original: EventDetail?
    @ViewState private var detailNote: String?
    @ViewState private var loadedID: String?

    var body: some View {
        let book = settings.priceBook
        let e = item.event
        let detailKey = item.id + "|" + String(describing: e?.indexedDetailIdentity)
        let d = (loadedID == detailKey ? original : nil) ?? e?.detail
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(item.vendor.color).frame(width: 8, height: 8)
                        Text(item.model).font(.mono(14, weight: .semibold))
                        if item.kind.isHidden { KindTag(kind: item.kind) }
                        TagLabel(text: item.client.short)
                        if item.client == .chat { TagLabel(text: "估算") }
                    }
                    Text(sessionTitle).font(.mono(11.5)).foregroundStyle(.secondary).lineLimit(2)
                    Text(item.date.formatted(.dateTime.year().month().day().hour().minute().second()) + " · " + item.project)
                        .font(.mono(10.5)).foregroundStyle(.tertiary)
                }

                section("Token") {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(TokenKind.allCases) { k in
                                let v = value(k)
                                if v > 0 {
                                    RoundedRectangle(cornerRadius: 2).fill(k.color)
                                        .frame(width: max(2, (geo.size.width - 6) * Double(v) / Double(max(1, item.total))))
                                }
                            }
                        }
                    }
                    .frame(height: 8)
                    ForEach(TokenKind.allCases) { k in
                        row(k.label, Fmt.exact(value(k)), numeric: Double(value(k)), color: k.color)
                    }
                    if item.thinking > 0 { row("其中思考", Fmt.exact(item.thinking), numeric: Double(item.thinking)) }
                    if let l = item.latencyMs {
                        row("耗时", String(format: "%.1fs · %d tok/s", Double(l) / 1000, Int(item.speed)))
                    }
                }

                section("费用") {
                    if let e, let parts = book.breakdown(e) {
                        ForEach(parts.filter { $0.amount > 0 }, id: \.label) { p in row(p.label, Fmt.money(p.amount, digits: 4), numeric: p.amount) }
                        Divider().opacity(0.4)
                        row("合计", item.cost.map { Fmt.money($0, digits: 4) } ?? "未定价", numeric: item.cost)
                        row("缓存节省", Fmt.money(item.saved, digits: 4), numeric: item.saved)
                        let notes = book.conditions(e)
                        if !notes.isEmpty { Text(notes.joined(separator: " · ")).font(.mono(10.5)).foregroundStyle(.tertiary) }
                    } else {
                        Text("这个模型没有单价，未计入费用").font(.mono(11)).foregroundStyle(.secondary)
                    }
                }

                section("日志") {
                    VStack(alignment: .leading, spacing: 3) {
                        logLine("stop", d?.stopReason.map(Self.stopLabel) ?? "—")
                        if let id = d?.requestId { logLine("id", id) }
                        if let tier = d?.serviceTier { logLine("tier", tier) }
                        if let e, e.webCalls > 0 { logLine("web", "\(e.searches) 次搜索 · \(e.webCalls - e.searches) 次抓取", numeric: Double(e.webCalls)) }
                        if let chars = d?.reasoningChars, chars > 0 { logLine("reasoning", "\(chars) 字", numeric: Double(chars)) }
                        if let tools = d?.tools, !tools.isEmpty {
                            RollingNumber("tools (\(tools.count))", value: Double(tools.count)).foregroundStyle(.tertiary).padding(.top, 4)
                            ForEach(Array(tools.enumerated()), id: \.offset) { _, t in
                                Text("→ " + t).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let text = d?.text {
                            Text("reply").foregroundStyle(.tertiary).padding(.top, 4)
                            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if e?.indexedDetailFile != nil && (loadedID != detailKey || original == nil) {
                            Text(loadedID == detailKey ? (detailNote ?? "正在读取原始记录…") : "正在读取原始记录…").foregroundStyle(.secondary)
                        } else if d == nil || (d?.tools.isEmpty == true && d?.text == nil) {
                            Text(item.kind.isHidden ? "由 Claude Code 的累计用量推算，没有单独的响应记录" : "记录里没有可显示的内容")
                                .foregroundStyle(.tertiary).padding(.top, 4)
                        }
                    }
                    .font(.mono(10.5))
                    .textSelection(.enabled)
                }

                HStack {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.sessionId, forType: .string)
                    } label: { Label("拷贝会话 ID", systemImage: "doc.on.doc") }
                    if let file {
                        Button {
                            NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "")
                        } label: { Label("显示记录", systemImage: "folder") }
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(16)
        }
        .task(id: detailKey) {
            original = nil; detailNote = nil; loadedID = detailKey
            guard let event = item.event, event.indexedDetailFile != nil else { return }
            let result = await Task.detached(priority: .userInitiated) { UsageLoader.originalDetail(for: event) }.value
            guard !Task.isCancelled else { return }
            original = result
            if result == nil { detailNote = "原始记录已变化或不可读，请刷新后重试。" }
        }
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.mono(12, weight: .semibold))
            content()
        }
    }

    private func row(_ label: String, _ value: String, numeric: Double? = nil, color: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 7) }
            Text(label).foregroundStyle(.secondary)
            Spacer()
            RollingNumber(value, value: numeric).monospacedDigit()
        }
        .font(.mono(11))
    }

    private func logLine(_ key: String, _ value: String, numeric: Double? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(key + "=").foregroundStyle(.tertiary)
            Group {
                if let numeric { RollingNumber(value, value: numeric) }
                else { Text(value) }
            }.fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        }
    }

    private func value(_ k: TokenKind) -> Int {
        switch k {
        case .cacheRead: item.cacheRead
        case .cacheWrite: item.cacheWrite
        case .output: item.output
        case .input: item.input
        }
    }

    static func stopLabel(_ s: String) -> String {
        switch s {
        case "end_turn": "end_turn（完成）"
        case "tool_use": "tool_use（调用工具）"
        case "max_tokens": "max_tokens（达到上限）"
        case "pause_turn": "pause_turn（暂停）"
        case "refusal": "refusal（拒绝）"
        default: s
        }
    }
}
