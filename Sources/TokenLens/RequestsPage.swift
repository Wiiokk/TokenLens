import SwiftUI
import Charts

/// Every API response in the range, newest first: a sortable, searchable log.
struct RequestsPage: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var sortOrder = [KeyPathComparator(\FeedItem.date, order: .reverse)]
    @ViewState private var query = ""
    @ViewState private var client: Client?
    @ViewState private var selection: FeedItem.ID?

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

            GlassCard(padding: 8) {
                RequestTable(rows: rows, selection: $selection, sortOrder: $sortOrder)
                .contextMenu(forSelectionType: FeedItem.ID.self) { ids in
                    if let id = ids.first, let r = rows.first(where: { $0.id == id }) {
                        Button("拷贝会话 ID") { copy(r.sessionId) }
                        if let file = store.filePath(for: r.sessionId) {
                            Button("在访达中显示记录文件") { NSWorkspace.shared.selectFile(file, inFileViewerRootedAtPath: "") }
                        }
                    }
                }
            }

            if let r = selected {
                RequestDetailBar(item: r, sessionTitle: store.sessionTitle(r.sessionId))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(14)
        .searchable(text: $query, placement: .toolbar, prompt: "搜索模型、项目、分支或类型")
        .animation(.smooth(duration: 0.2), value: selection)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    static func stamp(_ date: Date) -> String { stampFormatter.string(from: date) }

    static func money(_ cost: Double?) -> String {
        guard let cost else { return "未定价" }
        return Fmt.money(cost, digits: cost < 1 ? 4 : 2)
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

/// Selected request: token split and which session it belongs to.
struct RequestDetailBar: View {
    let item: FeedItem
    let sessionTitle: String

    var body: some View {
        GlassCard(padding: 12, spacing: 8) {
            HStack(spacing: 10) {
                Circle().fill(item.vendor.color).frame(width: 8, height: 8)
                Text(item.model).font(.mono(12, weight: .semibold))
                if item.kind.isHidden { KindTag(kind: item.kind) }
                TagLabel(text: item.client.rawValue)
                Text(sessionTitle).font(.mono(11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(item.date.formatted(.dateTime.year().month().day().hour().minute().second()))
                    .font(.mono(10.5)).foregroundStyle(.secondary)
            }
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
            HStack(spacing: 16) {
                ForEach(TokenKind.allCases) { k in
                    HStack(spacing: 5) {
                        Swatch(color: k.color, size: 7)
                        Text(k.label).foregroundStyle(.secondary)
                        Text(Fmt.exact(value(k))).monospacedDigit()
                    }
                }
                Spacer()
                if item.thinking > 0 { Text("思考 " + Fmt.exact(item.thinking)).foregroundStyle(.secondary) }
                if let l = item.latencyMs {
                    Text(String(format: "耗时 %.1fs · %d tok/s", Double(l) / 1000, Int(item.speed))).foregroundStyle(.secondary)
                }
                Text("费用 " + (item.cost.map { Fmt.money($0, digits: 4) } ?? "未定价"))
                Text("缓存节省 " + Fmt.money(item.saved, digits: 4)).foregroundStyle(.secondary)
            }
            .font(.mono(10.5))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func value(_ k: TokenKind) -> Int {
        switch k {
        case .cacheRead: item.cacheRead
        case .cacheWrite: item.cacheWrite
        case .output: item.output
        case .input: item.input
        }
    }
}
