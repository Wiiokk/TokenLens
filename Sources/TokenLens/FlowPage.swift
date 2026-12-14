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
        let metric: FlowMetric
        let filter: FlowFilter?
    }
    @ViewState private var filtered: (query: RecordQuery, index: FlowRecordIndex)?
    private var query: RecordQuery { RecordQuery(generation: store.analysisGeneration, metric: metric, filter: store.flowSelection) }

    var body: some View {
        let request = query
        let snapshot = store.exploration
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GlassCard(padding: 14, spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            totals.fixedSize()
                            Spacer(minLength: 0)
                            controls
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            totals
                            controls
                        }
                    }
                    .pageArrival(.heading)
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
                                FlowSankey(graph: graph, metric: metric, generation: request.generation,
                                           selection: store.flowSelection) { select($0) }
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
                            Button("清除筛选") { select(nil) }.controlSize(.small).keyboardShortcut(.cancelAction)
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
            .pageArrival(.fixed)
        }
        .onChange(of: store.analysisGeneration) { _, _ in offset = 0 }
        .onChange(of: metric) { _, next in
            offset = 0
            if next == .tokens && store.flowSelection?.category == .search { select(nil) }
        }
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
            let index = request.filter.flatMap { FlowRecordIndex(records: records, matching: $0, metric: request.metric) }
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

    private var totals: some View {
        HStack(alignment: .lastTextBaseline, spacing: 7) {
            Text(metric == .tokens ? "Token 总量" : "API 等价金额")
                .font(.mono(11, weight: .medium)).foregroundStyle(.secondary)
            RollingNumber(metric == .tokens ? Fmt.tokens(Int(graph.total)) : FlowStyle.value(graph.total, metric: metric),
                          value: graph.total)
                .font(.mono(24, weight: .semibold))
            RollingNumber(graph.recordCount.formatted(), value: Double(graph.recordCount))
                .font(.mono(13, weight: .semibold)).padding(.leading, 7)
            Text("条记录").font(.mono(10)).foregroundStyle(.secondary)
        }.monospacedDigit()
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Picker("度量", selection: $metric) {
                ForEach(FlowMetric.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Toggle(isOn: $table) { Label("流向明细", systemImage: "tablecells").labelStyle(.iconOnly) }
                .toggleStyle(.button).help("切换可用键盘浏览的流向明细")
        }.fixedSize()
    }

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
    enum Target: Equatable {
        case node(String)
        case link(String)
    }

    struct Ribbon: Identifiable {
        let link: FlowLink
        let start: CGPoint
        let end: CGPoint
        let height: CGFloat
        var id: String { link.id }
        let path: Path

        init(link: FlowLink, start: CGPoint, end: CGPoint, height: CGFloat) {
            self.link = link
            self.start = start
            self.end = end
            self.height = height
            path = Self.makePath(start: start, end: end, height: height, fraction: 1)
        }

        // Subsets of a shared link take up exactly their portion of the original width.
        func path(fraction: Double) -> Path {
            fraction == 1 ? path : Self.makePath(start: start, end: end, height: height, fraction: fraction)
        }

        private static func makePath(start: CGPoint, end: CGPoint, height: CGFloat, fraction: Double) -> Path {
            let dx = (end.x - start.x) * 0.44
            let h = height * fraction
            let inset = (height - h) / 2
            let a = start.y + inset, b = end.y + inset
            var path = Path()
            path.move(to: CGPoint(x: start.x, y: a))
            path.addCurve(to: CGPoint(x: end.x, y: b), control1: CGPoint(x: start.x + dx, y: a),
                          control2: CGPoint(x: end.x - dx, y: b))
            path.addLine(to: CGPoint(x: end.x, y: b + h))
            path.addCurve(to: CGPoint(x: start.x, y: a + h), control1: CGPoint(x: end.x - dx, y: b + h),
                          control2: CGPoint(x: start.x + dx, y: a + h))
            path.closeSubpath()
            return path
        }

        // All ribbons in one field share the cubic's x control points. Solve its x once per pointer event.
        func verticalProgress(at x: CGFloat) -> CGFloat {
            let position = (x - start.x) / (end.x - start.x)
            var t = position
            for _ in 0..<4 {
                let x = t * (1.32 + t * (-0.96 + 0.64 * t))
                let slope = 1.32 + 1.92 * t * (t - 1)
                t -= (x - position) / slope
            }
            return t * t * (3 - 2 * t)
        }
    }
    private(set) var nodesByID: [String: FlowNode] = [:]
    private(set) var columnCounts = [0, 0, 0]
    var rects: [String: CGRect] = [:]
    var inlets: [String: CGRect] = [:]
    var labelRects: [String: CGRect] = [:]
    private var nodeTargets: [(id: String, bounds: CGRect)] = []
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
                nodesByID[node.id] = node
                columnCounts[column] += max(1, node.filter.projects?.count ?? node.filter.models?.count ?? 1)
                let h = node.value * scale
                let rowHeight = max(slot, h)
                let center = y + rowHeight / 2
                let rect = CGRect(x: x, y: center - h / 2, width: 4, height: h)
                let inlet = column == 1 ? CGRect(x: labelX - 10, y: rect.minY, width: 4, height: h) : rect
                let label = CGRect(x: labelX, y: center - slot / 2, width: labelWidth, height: slot)
                rects[node.id] = rect
                inlets[node.id] = inlet
                labelRects[node.id] = label
                let dy = -max(0, (8 - h) / 2)
                nodeTargets.append((node.id, label))
                nodeTargets.append((node.id, rect.insetBy(dx: 0, dy: dy)))
                if column == 1 { nodeTargets.append((node.id, inlet.insetBy(dx: 0, dy: dy))) }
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
            ribbons.append(Ribbon(link: link, start: CGPoint(x: source.maxX, y: a),
                                  end: CGPoint(x: target.minX, y: b), height: h))
        }
    }

    func target(at point: CGPoint) -> Target? {
        // Labels and bars take priority over a thin ribbon’s enlarged pointer target.
        if let hit = nodeTargets.first(where: { $0.bounds.contains(point) }) { return .node(hit.id) }
        return ribbon(at: point).map { .link($0.id) }
    }

    func ribbon(at point: CGPoint) -> Ribbon? {
        var progress: CGFloat?
        var nearest: Ribbon?
        var distance: CGFloat = 4
        // Last drawn wins at a crossing. Only expand a thin target if no actual fill contains the point.
        for ribbon in ribbons.reversed() where point.x >= ribbon.start.x && point.x <= ribbon.end.x {
            if progress == nil { progress = ribbon.verticalProgress(at: point.x) }
            let y = ribbon.start.y + (ribbon.end.y - ribbon.start.y) * (progress ?? 0)
            let d = abs(point.y - y - ribbon.height / 2)
            if d <= ribbon.height / 2 { return ribbon }
            if d < distance {
                nearest = ribbon
                distance = d
            }
        }
        return nearest
    }
}

struct FlowSankey: View {
    let graph: FlowGraph
    let metric: FlowMetric
    var generation: Int = 0
    var selection: FlowFilter? = nil
    var onSelect: (FlowFilter) -> Void

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: max(1, geo.size.height - 28))
            FlowPlot(graph: graph, metric: metric, generation: generation, selection: selection, onSelect: onSelect,
                     layout: FlowGeometry(graph: graph, size: size), size: size)
                .id(metric)
        }
    }
}

/// A gap between marks is still inside the plot. Only leaving the plot starts a grace period.
/// An exit ticket keeps an older delayed reset from clearing a newer preview.
struct FlowHoverState: Equatable {
    private(set) var target: FlowGeometry.Target?
    private(set) var pendingExit: UUID?

    func moving(over hit: FlowGeometry.Target?) -> Self {
        Self(target: hit ?? target, pendingExit: nil)
    }

    func leaving() -> Self {
        guard target != nil, pendingExit == nil else { return self }
        return Self(target: target, pendingExit: UUID())
    }

    func expiring(_ ticket: UUID) -> Self {
        ticket == pendingExit ? Self() : self
    }
}

/// Keep pointer state here so a movement between paths never rebuilds the chart geometry or record list.
private struct FlowPlot: View {
    let graph: FlowGraph
    let metric: FlowMetric
    let generation: Int
    let selection: FlowFilter?
    let onSelect: (FlowFilter) -> Void
    let layout: FlowGeometry
    let size: CGSize
    @ViewState private var hover = FlowHoverState()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.motionDisabled) private var motionDisabled

    private func filter(for target: FlowGeometry.Target) -> FlowFilter? {
        switch target {
        case .node(let id): layout.nodesByID[id]?.filter
        case .link(let id): graph.links.first { $0.id == id }?.filter
        }
    }

    private func name(for filter: FlowFilter) -> String {
        let labels = graph.nodes.compactMap { node -> String? in
            switch node.column {
            case 0 where filter.projects == node.filter.projects: return node.label
            case 1 where filter.models == node.filter.models: return node.label
            case 2 where filter.category == node.category: return node.label
            default: return nil
            }
        }
        return labels.isEmpty ? filter.label : labels.joined(separator: " → ")
    }

    var body: some View {
        let preview = hover.target.flatMap(filter(for:))
        let active = preview ?? selection
        let focus = active.map { graph.focus(for: $0) }
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in drawFlows(&context, focus: focus) }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { event in
                        if let hit = layout.target(at: event.location), let filter = filter(for: hit) { onSelect(filter) }
                    })
                    .accessibilityHidden(true)
                columnHeaders(layout, width: size.width).allowsHitTesting(false)
                nodeLabels(focus: focus, active: active)
                    .environment(\.motionDisabled, motionDisabled || preview != nil)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                let next: FlowHoverState
                switch phase {
                case .active(let point): next = hover.moving(over: layout.target(at: point))
                case .ended: next = hover.leaving()
                }
                if hover != next { hover = next }
            }
            .task(id: hover.pendingExit) { [ticket = hover.pendingExit] in
                guard let ticket else { return }
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                guard !Task.isCancelled else { return }
                hover = hover.expiring(ticket)
            }
            .onChange(of: size) { _, _ in hover = FlowHoverState() }
            .onChange(of: generation) { _, _ in hover = FlowHoverState() }
            .onChange(of: selection) { _, _ in hover = FlowHoverState() }
            Divider()
            HStack(spacing: 6) {
                if let active, let focus {
                    Image(systemName: active == selection ? "pin.fill" : "cursorarrow")
                    Text(name(for: active)).fontWeight(.semibold).truncationMode(.middle)
                    Text(FlowStyle.value(focus.total, metric: metric) + " · 占总量 " + Fmt.percent(focus.total / graph.total))
                        .monospacedDigit().fixedSize()
                    Spacer(minLength: 0)
                    Text("各列占比按所选用量计算").foregroundStyle(.secondary).fixedSize()
                } else {
                    Image(systemName: "cursorarrow")
                    Text("悬停查看完整流向，点击节点或流带锁定筛选。")
                    Spacer(minLength: 0)
                }
            }.font(.mono(10)).lineLimit(1).frame(height: 15)
        }
    }

    private func drawFlows(_ context: inout GraphicsContext, focus: FlowFocus?) {
        let nodes = layout.nodesByID
        func draw(_ ribbon: FlowGeometry.Ribbon, fraction: Double, opacity: Double) {
            guard let from = nodes[ribbon.link.source], let to = nodes[ribbon.link.target] else { return }
            let gradient = Gradient(colors: [FlowStyle.color(from).opacity(opacity * 0.72), FlowStyle.color(to).opacity(opacity)])
            context.fill(ribbon.path(fraction: fraction), with: .linearGradient(gradient,
                         startPoint: CGPoint(x: ribbon.start.x, y: 0), endPoint: CGPoint(x: ribbon.end.x, y: 0)))
        }
        for ribbon in layout.ribbons {
            draw(ribbon, fraction: 1, opacity: focus != nil ? 0.095 : scheme == .dark ? 0.55 : 0.48)
        }
        for node in graph.nodes {
            guard let rect = layout.rects[node.id], let inlet = layout.inlets[node.id] else { continue }
            let color = FlowStyle.color(node).opacity(focus == nil ? 0.95 : 0.25)
            context.fill(Path(rect), with: .color(color))
            if node.column == 1 { context.fill(Path(inlet), with: .color(color)) }
        }
        guard let focus else { return }
        for ribbon in layout.ribbons {
            let link = ribbon.link
            guard let value = focus.links[ribbon.id], let from = nodes[link.source], let to = nodes[link.target],
                  let source = layout.rects[link.source], let target = layout.inlets[link.target] else { continue }
            let fraction = min(1, value / link.value)
            draw(ribbon, fraction: fraction, opacity: 0.9)
            let height = ribbon.height * fraction
            let inset = (ribbon.height - height) / 2
            context.fill(Path(CGRect(x: source.minX, y: ribbon.start.y + inset, width: source.width, height: height)),
                         with: .color(FlowStyle.color(from)))
            context.fill(Path(CGRect(x: target.minX, y: ribbon.end.y + inset, width: target.width, height: height)),
                         with: .color(FlowStyle.color(to)))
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
        let count = layout.columnCounts[column]
        return HStack(spacing: 5) {
            Image(systemName: ["folder", "cpu", "chart.bar.xaxis"][column]).foregroundStyle(.secondary)
            Text(title).foregroundStyle(.primary)
            RollingNumber(String(count), value: Double(count)).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.mono(11, weight: .semibold))
        .frame(width: labelWidth, alignment: .leading)
        .position(x: x, y: 8)
    }

    private func nodeLabels(focus: FlowFocus?, active: FlowFilter?) -> some View {
        ForEach(graph.nodes) { node in
            if let label = layout.labelRects[node.id] {
                nodeButton(node, in: label, focus: focus, active: active)
            }
        }
    }

    private func nodeButton(_ node: FlowNode, in label: CGRect, focus: FlowFocus?, active: FlowFilter?) -> some View {
        let value: Double = focus.map { $0.nodes[node.id] ?? 0 } ?? node.value
        let ratio = value / max(focus?.total ?? graph.total, Double.leastNormalMagnitude)
        let formatted = FlowStyle.value(value, metric: metric)
        let percent = Fmt.percent(ratio)
        let description = "\(node.label) · \(formatted) · \(percent)"
        return Button { onSelect(node.filter) } label: {
            FlowNodeLabel(node: node, formatted: formatted, percent: percent, value: value, ratio: ratio,
                          highlighted: focus != nil && value > 0, primary: node.filter == active, size: label.size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(description)
        .help(description)
        .position(x: label.midX, y: label.midY)
    }
}

private struct FlowNodeLabel: View {
    let node: FlowNode
    let formatted: String
    let percent: String
    let value: Double
    let ratio: Double
    let highlighted: Bool
    let primary: Bool
    let size: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if node.column == 1 {
                    FittingModelName(name: node.label)
                } else {
                    Text(node.label).minimumScaleFactor(0.9)
                }
            }.font(.mono(11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 3) {
                RollingNumber(formatted, value: value).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                RollingNumber(percent, value: ratio).foregroundStyle(FlowStyle.color(node))
                    .lineLimit(1).fixedSize()
            }.font(.mono(9)).monospacedDigit()
        }
        .padding(.horizontal, 5)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background(FlowStyle.color(node).opacity(highlighted ? 0.17 : node.column == 1 ? 0.055 : 0),
                    in: RoundedRectangle(cornerRadius: 5))
        .overlay { if primary { RoundedRectangle(cornerRadius: 5).strokeBorder(FlowStyle.color(node), lineWidth: 1) } }
        .opacity(value > 0 ? 1 : 0.46)
        .contentShape(Rectangle())
    }
}
