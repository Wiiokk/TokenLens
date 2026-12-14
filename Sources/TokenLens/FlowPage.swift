import SwiftUI

extension CostCategory {
    var color: Color {
        switch self {
        case .input: TokenKind.input.color
        case .output: TokenKind.output.color
        case .cacheRead: TokenKind.cacheRead.color
        case .cacheWrite: TokenKind.cacheWrite.color
        case .search: Palette.series(4)
        }
    }
}

enum FlowStyle {
    static func color(_ node: FlowNode) -> Color {
        if let category = node.category { return category.color }
        if node.column == 0 { return Color(light: 0x71859A, dark: 0x9BAFC2) }
        return Color(light: 0x6061C3, dark: 0xA398EC)
    }
    static func value(_ value: Double, metric: FlowMetric) -> String {
        metric == .tokens ? Fmt.tokens(Int(value)) + " tok" : Fmt.money(value, digits: value < 0.1 ? 4 : 2)
    }
}

struct FlowPage: View {
    @Environment(UsageStore.self) private var store
    @ViewState private var metric: FlowMetric = .tokens
    @ViewState private var table = false
    @ViewState private var offset = 0
    @ViewState private var selectedRecord: AnalysisRecord?
    private let pageSize = 100

    private var graph: FlowGraph { metric == .tokens ? store.exploration.tokenFlow : store.exploration.costFlow }
    private struct RecordQuery: Equatable {
        let generation: Int
        let filter: FlowFilter?
    }
    @ViewState private var filtered: (query: RecordQuery, index: FlowRecordIndex)?
    private var query: RecordQuery { RecordQuery(generation: store.analysisGeneration, filter: store.flowSelection) }

    var body: some View {
        let request = query
        let snapshot = store.exploration
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("用量流向").font(.mono(19, weight: .semibold))
                        Text((store.vendorFilter?.label ?? "全部来源") + " · " + store.snapshot.rangeTitle)
                            .font(.mono(11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("度量", selection: $metric) {
                        ForEach(FlowMetric.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                    Toggle(isOn: $table) { Image(systemName: "tablecells") }
                        .toggleStyle(.button).help("切换可用键盘浏览的流向明细")
                }
                GlassCard(padding: 16, spacing: 12) {
                    HStack(alignment: .lastTextBaseline, spacing: 9) {
                        Text(metric == .tokens ? "Token 总量" : "API 等价金额").font(.mono(11, weight: .medium)).foregroundStyle(.secondary)
                        RollingNumber(metric == .tokens ? Fmt.tokens(Int(graph.total)) : FlowStyle.value(graph.total, metric: metric), value: graph.total)
                            .font(.mono(26, weight: .semibold)).monospacedDigit()
                        Spacer()
                        RollingNumber(graph.recordCount.formatted(), value: Double(graph.recordCount)).font(.mono(14, weight: .semibold)).monospacedDigit()
                        Text("条记录").font(.mono(10)).foregroundStyle(.secondary)
                    }
                    Divider()
                    if metric == .cost && graph.unpriced > 0 {
                        Label("\(graph.unpriced) 条未定价记录未计入金额流向", systemImage: "info.circle")
                            .font(.mono(11)).foregroundStyle(Palette.warning)
                    }
                    if graph.total <= 0 {
                        ContentUnavailableView(metric == .cost && graph.unpriced > 0 ? "缺少可计价用量" : "当前范围暂无流量",
                                               systemImage: "arrow.triangle.branch")
                            .frame(maxWidth: .infinity)
                            .frame(height: 260)
                    } else {
                        NavigationSurface(selection: table) {
                            if table { flowTable }
                            else {
                                FlowSankey(graph: graph, metric: metric, selection: store.flowSelection) { select($0) }
                                    .frame(height: 338)
                            }
                        }
                    }
                }
                if let filter = store.flowSelection {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(filter.label, systemImage: "line.3.horizontal.decrease.circle.fill")
                                .font(.mono(12, weight: .semibold))
                            Spacer()
                            Button("清除筛选") { select(nil) }.controlSize(.small)
                        }
                        if let projects = filter.projects {
                            Text("项目：" + projects.sorted().map { $0.isEmpty ? "未归属项目" : $0 }.joined(separator: "、"))
                                .font(.mono(10)).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        if let models = filter.models {
                            Text("模型：" + models.sorted().map { String($0.split(separator: "|").last ?? "") }.joined(separator: "、"))
                                .font(.mono(10)).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }.padding(12).background(Palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                if request.filter == nil {
                    recordsSection(snapshot.allFlowRecords)
                } else if let filtered, filtered.query == request {
                    recordsSection(filtered.index)
                } else {
                    ProgressView("正在筛选关联记录…").controlSize(.small).padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(16)
        }
        .onChange(of: store.analysisGeneration) { _, _ in offset = 0 }
        .task(id: request) { await updateRecords(for: request, records: snapshot.records) }
        .sheet(item: $selectedRecord) { row in
            RecordDetailSheet(record: row)
        }
    }

    private func updateRecords(for request: RecordQuery, records: [AnalysisRecord]) async {
        let selectedID = selectedRecord?.id
        filtered = nil
        guard request.filter != nil || selectedID != nil else { return }
        let work = Task.detached(priority: .userInitiated) {
            let index = request.filter.flatMap { FlowRecordIndex(records: records, matching: $0) }
            let detail = !Task.isCancelled ? selectedID.flatMap { id in records.first { $0.id == id } } : nil
            return (index, detail)
        }
        let (index, detail) = await withTaskCancellationHandler {
            await work.value
        } onCancel: { work.cancel() }
        guard !Task.isCancelled, query == request else { return }
        if let index { filtered = (request, index) }
        if selectedRecord?.id == selectedID { selectedRecord = detail }
    }

    private func select(_ filter: FlowFilter?) { store.flowSelection = filter; offset = 0 }

    private var flowTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("流向路径")
                Spacer()
                Text(metric.label)
                Text("占总量").frame(width: 55, alignment: .trailing)
            }.font(.mono(10, weight: .semibold)).foregroundStyle(.secondary).padding(.vertical, 5)
            Divider()
            ForEach(graph.links) { link in
                let source = graph.nodes.first { $0.id == link.source }
                let target = graph.nodes.first { $0.id == link.target }
                Button { select(link.filter) } label: {
                    HStack {
                        Text((source?.label ?? "") + " → " + (target?.label ?? "")).lineLimit(1)
                        Spacer()
                        RollingNumber(FlowStyle.value(link.value, metric: metric), value: link.value).monospacedDigit()
                        RollingNumber(Fmt.percent(link.value / graph.total), value: link.value / graph.total).frame(width: 55, alignment: .trailing).foregroundStyle(.secondary)
                    }.font(.mono(11)).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .background(store.flowSelection == link.filter ? Palette.accent.opacity(0.1) : .clear)
                Divider()
            }
        }
    }

    private func recordsSection(_ rows: FlowRecordIndex) -> some View {
        let page = rows.page(offset: offset, limit: pageSize)
        return GlassCard(padding: 14) {
            HStack {
                Text("关联记录").font(.mono(13, weight: .semibold))
                RollingNumber("\(rows.count) 条 · " + Fmt.tokens(rows.totalTokens) + " tok", value: Double(rows.totalTokens))
                    .font(.mono(10)).foregroundStyle(.secondary)
                Spacer()
                Button { offset = max(0, offset - pageSize) } label: { Image(systemName: "chevron.left") }
                    .disabled(offset == 0).help("上一页")
                RollingNumber(rows.count == 0 ? "0 / 0" : "\(offset / pageSize + 1) / \((rows.count + pageSize - 1) / pageSize)", value: Double(offset))
                    .font(.mono(10)).monospacedDigit()
                Button { offset += pageSize } label: { Image(systemName: "chevron.right") }
                    .disabled(offset + pageSize >= rows.count).help("下一页")
            }
            Text("下列数值为整条记录的用量；流带数值仅表示所选构成的贡献。")
                .font(.mono(10)).foregroundStyle(.secondary)
            if rows.count == 0 { Text("没有符合条件的记录").font(.mono(12)).foregroundStyle(.secondary).padding(.vertical, 16) }
            LazyVStack(spacing: 0) {
                ForEach(page) { row in
                    Button { selectedRecord = row } label: {
                        HStack(spacing: 12) {
                            Text(row.event.date.formatted(.dateTime.month().day().hour().minute())).frame(width: 110, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.event.project.isEmpty ? "未归属项目" : row.event.project).lineLimit(1)
                                Text(Pricing.displayName(row.event.model) + " · " + row.event.kind.label)
                                    .font(.mono(10)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            RollingNumber(Fmt.tokens(row.event.total), value: Double(row.event.total)).monospacedDigit()
                            RollingNumber(RequestsPage.money(row.cost), value: row.cost).frame(width: 90, alignment: .trailing).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                        }.font(.mono(11)).padding(.vertical, 9).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }
}

struct RecordDetailSheet: View {
    let record: AnalysisRecord
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("请求详情").font(.mono(14, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            RequestInspector(item: record.feed, sessionTitle: record.title, file: store.filePath(for: record.event.sessionId))
        }.frame(width: 520, height: 600)
    }
}

/// Labels occupy dedicated lanes; the two ribbon fields never pass behind text.
struct FlowGeometry {
    struct Ribbon: Identifiable {
        let link: FlowLink
        let path: Path
        var id: String { link.id }
    }
    var rects: [String: CGRect] = [:]
    var inlets: [String: CGRect] = [:]
    var labelRects: [String: CGRect] = [:]
    var ribbons: [Ribbon] = []
    var labelWidth: CGFloat = 0

    init(graph: FlowGraph, size: CGSize) {
        guard graph.total > 0 else { return }
        labelWidth = min(172, max(98, size.width * 0.205))
        let top: CGFloat = 32, bottom: CGFloat = 4, gap: CGFloat = 5
        let columns = (0...2).map { col in graph.nodes.filter { $0.column == col } }
        let available = max(1, size.height - top - bottom)
        let count = columns.map(\.count).max() ?? 1
        let slot = min(32, (available + gap) / CGFloat(max(count, 1)) - gap)
        func occupied(_ nodes: [FlowNode], scale: CGFloat) -> CGFloat {
            nodes.reduce(CGFloat(max(0, nodes.count - 1)) * gap) { $0 + max(slot, $1.value * scale) }
        }
        // All columns share one data scale. Reserve label space outside the measured ribbon.
        var low: CGFloat = 0, high = available / graph.total
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if columns.allSatisfy({ occupied($0, scale: mid) <= available }) { low = mid } else { high = mid }
        }
        let scale = low
        for (column, nodes) in columns.enumerated() {
            var y = top + (available - occupied(nodes, scale: scale)) / 2
            let labelX = column == 0 ? CGFloat(0) : column == 1 ? (size.width - labelWidth) / 2 : size.width - labelWidth
            let x = column == 2 ? labelX - 10 : labelX + labelWidth + 6
            for node in nodes {
                let h = node.value * scale
                let rowHeight = max(slot, h)
                let center = y + rowHeight / 2
                let rect = CGRect(x: x, y: center - h / 2, width: 4, height: h)
                rects[node.id] = rect
                inlets[node.id] = column == 1 ? CGRect(x: labelX - 10, y: rect.minY, width: 4, height: h) : rect
                labelRects[node.id] = CGRect(x: labelX, y: center - slot / 2, width: labelWidth, height: slot)
                y += rowHeight + gap
            }
        }
        var out: [String: CGFloat] = [:], input: [String: CGFloat] = [:]
        let ordered = graph.links.sorted {
            let a = (rects[$0.source]?.minY ?? 0, inlets[$0.target]?.minY ?? 0)
            let b = (rects[$1.source]?.minY ?? 0, inlets[$1.target]?.minY ?? 0)
            return a.0 == b.0 ? a.1 < b.1 : a.0 < b.0
        }
        for link in ordered {
            guard let source = rects[link.source], let target = inlets[link.target] else { continue }
            let h = link.value * scale
            let a = source.minY + out[link.source, default: 0], b = target.minY + input[link.target, default: 0]
            out[link.source, default: 0] += h; input[link.target, default: 0] += h
            let x1 = source.maxX, x2 = target.minX, dx = (x2 - x1) * 0.44
            var path = Path()
            path.move(to: CGPoint(x: x1, y: a))
            path.addCurve(to: CGPoint(x: x2, y: b), control1: CGPoint(x: x1 + dx, y: a), control2: CGPoint(x: x2 - dx, y: b))
            path.addLine(to: CGPoint(x: x2, y: b + h))
            path.addCurve(to: CGPoint(x: x1, y: a + h), control1: CGPoint(x: x2 - dx, y: b + h), control2: CGPoint(x: x1 + dx, y: a + h))
            path.closeSubpath()
            ribbons.append(Ribbon(link: link, path: path))
        }
    }

    func ribbon(at point: CGPoint) -> Ribbon? {
        ribbons.first { $0.path.contains(point) }
            ?? ribbons.first { $0.path.strokedPath(.init(lineWidth: 8)).contains(point) }
    }
}

struct FlowSankey: View {
    let graph: FlowGraph
    let metric: FlowMetric
    var selection: FlowFilter? = nil
    var onSelect: (FlowFilter) -> Void
    @ViewState private var hover: String?
    @ViewState private var hoveredNode: String?
    @ViewState private var hoverText: String?
    @Environment(\.colorScheme) private var scheme

    private var activeNode: String? {
        if hover != nil || hoveredNode != nil { return hoveredNode }
        return selection.flatMap { selected in graph.nodes.first { $0.filter == selected }?.id }
    }
    private var activeLink: String? {
        if hover != nil || hoveredNode != nil { return hover }
        return selection.flatMap { selected in graph.links.first { $0.filter == selected }?.id }
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let layout = FlowGeometry(graph: graph, size: geo.size)
                ZStack(alignment: .topLeading) {
                    flowCanvas(layout)
                    columnHeaders(layout, width: geo.size.width).allowsHitTesting(false)
                    nodeLabels(layout)
                }
            }
            Divider()
            HStack(spacing: 6) {
                Image(systemName: hoverText == nil ? "cursorarrow" : "arrow.triangle.branch").foregroundStyle(.secondary)
                Text(hoverText ?? "悬停查看数值与占比，点击流带或节点筛选关联记录。")
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.font(.mono(10)).foregroundStyle(.secondary).frame(height: 15)
        }
    }

    private func flowCanvas(_ layout: FlowGeometry) -> some View {
        Canvas { context, _ in drawFlows(&context, layout: layout) }
            .onContinuousHover { phase in updateRibbonHover(phase, layout: layout) }
            .gesture(SpatialTapGesture().onEnded { event in selectRibbon(at: event.location, layout: layout) })
            .accessibilityHidden(true)
    }

    private func drawFlows(_ context: inout GraphicsContext, layout: FlowGeometry) {
        let nodeID = activeNode, linkID = activeLink
        let focus = nodeID != nil || linkID != nil
        let edges = layout.ribbons.sorted { left, right in
            // Paint the focused path last where branches cross.
            func matched(_ edge: FlowLink) -> Bool {
                linkID == edge.id || nodeID == edge.source || nodeID == edge.target
            }
            return !matched(left.link) && matched(right.link)
        }
        let nodes = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        for ribbon in edges {
            let link = ribbon.link
            guard let from = nodes[link.source], let to = nodes[link.target],
                  let source = layout.rects[link.source], let target = layout.inlets[link.target] else { continue }
            let active = linkID == link.id || nodeID == link.source || nodeID == link.target
            let opacity = active ? 0.83 : focus ? 0.10 : scheme == .dark ? 0.55 : 0.48
            let gradient = Gradient(colors: [FlowStyle.color(from).opacity(opacity * 0.72), FlowStyle.color(to).opacity(opacity)])
            context.fill(ribbon.path, with: .linearGradient(gradient, startPoint: CGPoint(x: source.maxX, y: 0),
                                                            endPoint: CGPoint(x: target.minX, y: 0)))
        }
        let selectedEdge = graph.links.first { $0.id == linkID }
        for node in graph.nodes {
            guard let rect = layout.rects[node.id], let inlet = layout.inlets[node.id] else { continue }
            let active = nodeID == node.id || selectedEdge?.source == node.id || selectedEdge?.target == node.id
            let color = FlowStyle.color(node).opacity(focus && !active ? 0.55 : 0.95)
            context.fill(Path(rect), with: .color(color))
            if node.column == 1 { context.fill(Path(inlet), with: .color(color)) }
        }
    }

    private func updateRibbonHover(_ phase: HoverPhase, layout: FlowGeometry) {
        switch phase {
        case .active(let point):
            hoveredNode = nil
            guard let ribbon = layout.ribbon(at: point) else { hover = nil; hoverText = nil; return }
            hover = ribbon.id
            let from = graph.nodes.first { $0.id == ribbon.link.source }?.label ?? ""
            let to = graph.nodes.first { $0.id == ribbon.link.target }?.label ?? ""
            let value = FlowStyle.value(ribbon.link.value, metric: metric)
            let percent = Fmt.percent(ribbon.link.value / graph.total)
            hoverText = "\(from) → \(to) · \(value) · \(percent)"
        case .ended:
            hover = nil
            if hoveredNode == nil { hoverText = nil }
        }
    }

    private func selectRibbon(at point: CGPoint, layout: FlowGeometry) {
        if let ribbon = layout.ribbon(at: point) { onSelect(ribbon.link.filter) }
    }

    private func updateNodeHover(_ inside: Bool, nodeID: String) {
        if inside, let node = graph.nodes.first(where: { $0.id == nodeID }) {
            hoveredNode = nodeID
            hover = nil
            hoverText = node.label + " · " + FlowStyle.value(node.value, metric: metric) + " · " + Fmt.percent(node.value / graph.total)
        } else if hoveredNode == nodeID {
            hoveredNode = nil
            hoverText = nil
        }
    }

    private func columnHeaders(_ layout: FlowGeometry, width: CGFloat) -> some View {
        ForEach(0..<3) { column in
            columnHeader(column, labelWidth: layout.labelWidth, width: width)
        }
    }

    private func columnHeader(_ column: Int, labelWidth: CGFloat, width: CGFloat) -> some View {
        let title = ["项目", "模型", "用量构成"][column]
        let x: CGFloat = column == 0 ? labelWidth / 2 : column == 1 ? width / 2 : width - labelWidth / 2
        let nodes = graph.nodes.filter { $0.column == column }
        let count = nodes.reduce(0) { $0 + max(1, $1.members.count) }
        return HStack(spacing: 5) {
            Image(systemName: ["folder", "cpu", "chart.bar.xaxis"][column]).foregroundStyle(.secondary)
            Text(title).foregroundStyle(.primary)
            RollingNumber(String(count), value: Double(count)).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.mono(11, weight: .semibold))
        .frame(width: labelWidth, alignment: .leading)
        .position(x: x, y: 8)
    }

    private func nodeLabels(_ layout: FlowGeometry) -> some View {
        let nodeID = activeNode, linkID = activeLink
        let link = graph.links.first { $0.id == linkID }
        return ForEach(graph.nodes) { node in
            if let label = layout.labelRects[node.id] {
                nodeButton(node, label: label, highlighted: nodeID == node.id || link?.source == node.id || link?.target == node.id)
            }
        }
    }

    private func nodeButton(_ node: FlowNode, label: CGRect, highlighted: Bool) -> some View {
        let value = FlowStyle.value(node.value, metric: metric)
        let percent = Fmt.percent(node.value / graph.total)
        let description = "\(node.label) · \(value) · \(percent)"
        return Button { onSelect(node.filter) } label: {
            FlowNodeLabel(node: node, metric: metric, total: graph.total,
                          highlighted: highlighted, size: label.size)
        }
        .buttonStyle(.plain)
        .position(x: label.midX, y: label.midY)
        .onHover { inside in updateNodeHover(inside, nodeID: node.id) }
        .help(description)
        .accessibilityLabel(description)
    }


}

private struct FlowNodeLabel: View {
    let node: FlowNode
    let metric: FlowMetric
    let total: Double
    let highlighted: Bool
    let size: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(node.label).font(.mono(11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 3) {
                RollingNumber(FlowStyle.value(node.value, metric: metric), value: node.value).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                RollingNumber(Fmt.percent(node.value / total, digits: 1), value: node.value / total).foregroundStyle(FlowStyle.color(node))
                    .lineLimit(1).fixedSize()
            }.font(.mono(9)).monospacedDigit()
        }
        .padding(.horizontal, 5)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background(FlowStyle.color(node).opacity(highlighted ? 0.17 : node.column == 1 ? 0.055 : 0),
                    in: RoundedRectangle(cornerRadius: 5))
        .overlay { if highlighted { RoundedRectangle(cornerRadius: 5).strokeBorder(FlowStyle.color(node).opacity(0.5), lineWidth: 1) } }
        .contentShape(Rectangle())
    }
}
