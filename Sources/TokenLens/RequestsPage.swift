import SwiftUI
import Charts

/// Every API response in the range, newest first: a sortable, searchable log.
struct RequestsPage: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var sortOrder = [KeyPathComparator(\FeedItem.date, order: .reverse)]
    @ViewState private var query = ""
    @ViewState private var client: Client?
    @ViewState private var selection: FeedItem.ID?
    @ViewState private var showInspector = false

    var body: some View {
        let rows = filtered.sorted(using: sortOrder)
        let selected = selection.flatMap { id in rows.first { $0.id == id } }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("工具", selection: $client) {
                    Text("全部工具").tag(Client?.none)
                    ForEach(Client.allCases, id: \.self) { Text($0.short).tag(Client?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Text(summary(rows)).font(.mono(10.5)).foregroundStyle(.secondary)
            }

            if store.snapshot.feed.count == 3000 {
                Text("界面显示最近 3,000 条；工具栏 CSV 导出包含当前时间与来源范围的全部请求。")
                    .font(.mono(10)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }

            GlassCard(padding: 8) {
                // The table reports all its column widths as its minimum; cap that so the inspector fits (it scrolls sideways).
                RequestTable(rows: rows, selection: $selection, sortOrder: $sortOrder)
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

        }
        .padding(14)
        .searchable(text: $query, placement: .toolbar, prompt: "搜索模型、项目、分支或类型")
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

    private var filtered: [FeedItem] {
        store.snapshot.feed.filter { r in
            (client == nil || r.client == client)
                && (query.isEmpty || r.model.localizedCaseInsensitiveContains(query)
                    || r.project.localizedCaseInsensitiveContains(query)
                    || r.kindName.localizedCaseInsensitiveContains(query)
                    || (r.branch?.localizedCaseInsensitiveContains(query) ?? false))
        }
    }

    private func summary(_ rows: [FeedItem]) -> String {
        let tokens = rows.reduce(0) { $0 + $1.total }
        let cost = rows.reduce(0) { $0 + $1.costValue }
        let capped = store.snapshot.feed.count >= 3000 ? "（最近 3000 条）" : ""
        return "\(rows.count) 条\(capped) · \(Fmt.tokens(tokens)) tok · \(Fmt.money(cost))"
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
                    Text(Fmt.percent(r.hitRate, digits: 0)).foregroundStyle(.secondary)
                }
                .width(min: 36, ideal: 44).customizationID("hit")
                TableColumn("耗时", value: \FeedItem.latency) { (r: FeedItem) in
                    Text(r.latencyMs.map { String(format: "%.1fs", Double($0) / 1000) } ?? "—").foregroundStyle(.secondary)
                }
                .width(min: 40, ideal: 52).customizationID("latency")
                TableColumn("速度", value: \FeedItem.speed) { (r: FeedItem) in
                    Text(r.speed > 0 ? "\(Int(r.speed))/s" : "—").foregroundStyle(.secondary)
                }
                .width(min: 40, ideal: 52).customizationID("speed")
                TableColumn("费用", value: \FeedItem.costValue) { (r: FeedItem) in Text(RequestsPage.money(r.cost)) }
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
    var body: some View { Text(Fmt.tokens(value)).monospacedDigit() }
}

/// The selected response: token and cost split, then a terminal-style log of what it did.
struct RequestInspector: View {
    let item: FeedItem
    let sessionTitle: String
    let file: String?
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let book = settings.priceBook
        let e = item.event
        let d = e?.detail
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
                        row(k.label, Fmt.exact(value(k)), color: k.color)
                    }
                    if item.thinking > 0 { row("其中思考", Fmt.exact(item.thinking)) }
                    if let l = item.latencyMs {
                        row("耗时", String(format: "%.1fs · %d tok/s", Double(l) / 1000, Int(item.speed)))
                    }
                }

                section("费用") {
                    if let e, let parts = book.breakdown(e) {
                        ForEach(parts.filter { $0.amount > 0 }, id: \.label) { p in row(p.label, Fmt.money(p.amount, digits: 4)) }
                        Divider().opacity(0.4)
                        row("合计", item.cost.map { Fmt.money($0, digits: 4) } ?? "未定价")
                        row("缓存节省", Fmt.money(item.saved, digits: 4))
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
                        if let e, e.webCalls > 0 { logLine("web", "\(e.searches) 次搜索 · \(e.webCalls - e.searches) 次抓取") }
                        if let chars = d?.reasoningChars, chars > 0 { logLine("reasoning", "\(chars) 字") }
                        if let tools = d?.tools, !tools.isEmpty {
                            Text("tools (\(tools.count))").foregroundStyle(.tertiary).padding(.top, 4)
                            ForEach(Array(tools.enumerated()), id: \.offset) { _, t in
                                Text("→ " + t).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let text = d?.text {
                            Text("reply").foregroundStyle(.tertiary).padding(.top, 4)
                            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if d == nil || (d?.tools.isEmpty == true && d?.text == nil) {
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
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.mono(12, weight: .semibold))
            content()
        }
    }

    private func row(_ label: String, _ value: String, color: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 7) }
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.mono(11))
    }

    private func logLine(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(key + "=").foregroundStyle(.tertiary)
            Text(value).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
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
