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
        return node.column == 0 ? Color(hex: 0x81909F) : Color(hex: 0x788ADD)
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
    private var matches: [AnalysisRecord] {
        store.exploration.records.filter { store.flowSelection?.matches($0) ?? true }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("用量流向").font(.mono(19, weight: .semibold))
                        Text("项目 → 模型 → 构成 · " + store.snapshot.range.longLabel)
                            .font(.mono(11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("度量", selection: $metric) {
                        ForEach(FlowMetric.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                    Toggle(isOn: $table) { Image(systemName: "tablecells") }
                        .toggleStyle(.button).help("切换可用键盘浏览的流向明细")
                }
                GlassCard(padding: 16) {
                    HStack {
                        Text(FlowStyle.value(graph.total, metric: metric)).font(.mono(28, weight: .semibold))
                        Spacer()
                        Text("\(graph.recordCount) 条记录").font(.mono(11)).foregroundStyle(.secondary)
                    }
                    if metric == .cost && graph.unpriced > 0 {
                        Label("\(graph.unpriced) 条未定价记录未计入金额流向", systemImage: "info.circle")
                            .font(.mono(11)).foregroundStyle(Palette.warning)
                    }
                    if graph.total <= 0 {
                        ContentUnavailableView(metric == .cost && graph.unpriced > 0 ? "缺少可计价用量" : "当前范围暂无流量",
                                               systemImage: "arrow.triangle.branch")
                            .frame(height: 260)
                    } else if table {
                        flowTable
                    } else {
                        FlowSankey(graph: graph, metric: metric) { select($0) }
                            .frame(height: 320)
                        Text("流带宽度代表真实占比 · 悬停聚焦，点击筛选 · “其他”可展开查看成员")
                            .font(.mono(10)).foregroundStyle(.secondary)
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
                recordsSection
            }.padding(16)
        }
        .onChange(of: store.analysisGeneration) { _, _ in offset = 0
            if let old = selectedRecord { selectedRecord = store.exploration.records.first { $0.id == old.id } }
        }
        .sheet(item: $selectedRecord) { row in
            RecordDetailSheet(record: row)
        }
    }

    private func select(_ filter: FlowFilter?) { store.flowSelection = filter; offset = 0 }

    private var flowTable: some View {
        VStack(spacing: 0) {
            ForEach(graph.links) { link in
                let source = graph.nodes.first { $0.id == link.source }
                let target = graph.nodes.first { $0.id == link.target }
                Button { select(link.filter) } label: {
                    HStack {
                        Text((source?.label ?? "") + " → " + (target?.label ?? "")).lineLimit(1)
                        Spacer()
                        Text(FlowStyle.value(link.value, metric: metric)).monospacedDigit()
                        Text(Fmt.percent(link.value / graph.total)).frame(width: 55, alignment: .trailing).foregroundStyle(.secondary)
                    }.font(.mono(11)).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Divider()
            }
        }
    }

    private var recordsSection: some View {
        let rows = matches
        let page = Array(rows.reversed().dropFirst(offset).prefix(pageSize))
        return GlassCard(padding: 14) {
            HStack {
                Text("关联记录").font(.mono(13, weight: .semibold))
                Text("\(rows.count) 条 · " + Fmt.tokens(rows.reduce(0) { $0 + $1.event.total }) + " tok")
                    .font(.mono(10)).foregroundStyle(.secondary)
                Spacer()
                Button { offset = max(0, offset - pageSize) } label: { Image(systemName: "chevron.left") }
                    .disabled(offset == 0).help("上一页")
                Text(rows.isEmpty ? "0 / 0" : "\(offset / pageSize + 1) / \((rows.count + pageSize - 1) / pageSize)")
                    .font(.mono(10)).monospacedDigit()
                Button { offset += pageSize } label: { Image(systemName: "chevron.right") }
                    .disabled(offset + pageSize >= rows.count).help("下一页")
            }
            Text("下列数值为整条记录的用量；流带数值仅表示所选构成的贡献。")
                .font(.mono(10)).foregroundStyle(.secondary)
            if rows.isEmpty { Text("没有符合条件的记录").font(.mono(12)).foregroundStyle(.secondary).padding(.vertical, 16) }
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
                            Text(Fmt.tokens(row.event.total)).monospacedDigit()
                            Text(RequestsPage.money(row.cost)).frame(width: 90, alignment: .trailing).foregroundStyle(.secondary)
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
        let color: Color
        var id: String { link.id }
    }
    var rects: [String: CGRect] = [:]
    var inlets: [String: CGRect] = [:]
    var labelRects: [String: CGRect] = [:]
    var ribbons: [Ribbon] = []
    var labelWidth: CGFloat = 0

    init(graph: FlowGraph, size: CGSize) {
        guard graph.total > 0 else { return }
        labelWidth = min(172, max(110, size.width * 0.21))
        let top: CGFloat = 34, bottom: CGFloat = 20, gap: CGFloat = 12
        let maxCount = (0...2).map { c in graph.nodes.filter { $0.column == c }.count }.max() ?? 1
        let height = max(1, size.height - top - bottom - CGFloat(max(0, maxCount - 1)) * gap)
        let scale = height / graph.total
        for column in 0...2 {
            let nodes = graph.nodes.filter { $0.column == column }
            let occupied = height + CGFloat(max(0, nodes.count - 1)) * gap
            var y = top + (size.height - top - bottom - occupied) / 2
            let labelX = column == 0 ? CGFloat(0) : column == 1 ? (size.width - labelWidth) / 2 : size.width - labelWidth
            let x = column == 0 ? labelWidth + 10 : column == 1 ? labelX + labelWidth + 10 : labelX - 16
            for node in nodes {
                let rect = CGRect(x: x, y: y, width: 6, height: node.value * scale)
                rects[node.id] = rect
                inlets[node.id] = column == 1 ? CGRect(x: labelX - 16, y: y, width: 6, height: rect.height) : rect
                y += rect.height + gap
            }
            // Allow labels to move independently of very thin flows, without changing data geometry.
            var last = top - 22
            for (index, node) in nodes.enumerated() {
                let cap = size.height - bottom - CGFloat(nodes.count - index - 1) * 38
                let center = min(cap, max(last + 38, rects[node.id]!.midY))
                labelRects[node.id] = CGRect(x: labelX, y: center - 16, width: labelWidth, height: 32)
                last = center
            }
        }
        var out: [String: CGFloat] = [:], input: [String: CGFloat] = [:]
        let ordered = graph.links.sorted {
            let a = (rects[$0.source]?.minY ?? 0, inlets[$0.target]?.minY ?? 0)
            let b = (rects[$1.source]?.minY ?? 0, inlets[$1.target]?.minY ?? 0)
            return a.0 == b.0 ? a.1 < b.1 : a.0 < b.0
        }
        for link in ordered {
            guard let source = rects[link.source], let target = inlets[link.target],
                  let node = graph.nodes.first(where: { $0.id == link.target }) else { continue }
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
            ribbons.append(Ribbon(link: link, path: path, color: FlowStyle.color(node)))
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
    var onSelect: (FlowFilter) -> Void
    @ViewState private var hover: String?
    @ViewState private var hoveredNode: String?
    @ViewState private var hoverText: String?
    @Environment(\.colorScheme) private var scheme

    private func highlighted(_ link: FlowLink) -> Bool {
        hover == link.id || hoveredNode == link.source || hoveredNode == link.target
    }
    private var hasFocus: Bool { hover != nil || hoveredNode != nil }

    var body: some View {
        GeometryReader { geo in
            let layout = FlowGeometry(graph: graph, size: geo.size)
            ZStack(alignment: .topLeading) {
                flowCanvas(layout)
                columnHeaders(layout, width: geo.size.width)
                nodeLabels(layout)
                hoverTooltip
            }
        }
    }

    private func flowCanvas(_ layout: FlowGeometry) -> some View {
        Canvas { context, _ in drawFlows(&context, layout: layout) }
            .onContinuousHover { phase in updateRibbonHover(phase, layout: layout) }
            .gesture(SpatialTapGesture().onEnded { event in selectRibbon(at: event.location, layout: layout) })
            .accessibilityHidden(true)
    }

    private func drawFlows(_ context: inout GraphicsContext, layout: FlowGeometry) {
        for ribbon in layout.ribbons {
            let active = highlighted(ribbon.link)
            let opacity: Double
            if active { opacity = 0.43 }
            else if hasFocus { opacity = 0.075 }
            else { opacity = scheme == .dark ? 0.14 : 0.11 }
            context.fill(ribbon.path, with: .color(ribbon.color.opacity(opacity)))
            // A subtle outline makes small flows discoverable without widening their area.
            let outlineOpacity: Double = hasFocus && !active ? 0.04 : 0.24
            context.stroke(ribbon.path, with: .color(ribbon.color.opacity(outlineOpacity)), lineWidth: 0.5)
        }
        for node in graph.nodes {
            guard let rect = layout.rects[node.id], let inlet = layout.inlets[node.id],
                  let label = layout.labelRects[node.id] else { continue }
            let color = FlowStyle.color(node)
            context.fill(Path(rect), with: .color(color.opacity(0.85)))
            if node.column == 1 { context.fill(Path(inlet), with: .color(color.opacity(0.85))) }
            var leader = Path()
            if node.column < 2 {
                leader.move(to: CGPoint(x: label.maxX + 2, y: label.midY))
                leader.addLine(to: CGPoint(x: rect.minX - 2, y: rect.midY))
            }
            if node.column > 0 {
                leader.move(to: CGPoint(x: inlet.maxX + 2, y: inlet.midY))
                leader.addLine(to: CGPoint(x: label.minX - 2, y: label.midY))
            }
            context.stroke(leader, with: .color(color.opacity(0.35)), lineWidth: 0.7)
        }
    }

    private func updateRibbonHover(_ phase: HoverPhase, layout: FlowGeometry) {
        switch phase {
        case .active(let point):
            hoveredNode = nil
            guard let ribbon = layout.ribbon(at: point) else { hover = nil; hoverText = nil; return }
            hoveredNode = nil
            hover = ribbon.id
            let from = graph.nodes.first { $0.id == ribbon.link.source }?.label ?? ""
            let to = graph.nodes.first { $0.id == ribbon.link.target }?.label ?? ""
            let value = FlowStyle.value(ribbon.link.value, metric: metric)
            let percent = Fmt.percent(ribbon.link.value / graph.total)
            hoverText = "\(from) → \(to) · \(value) · \(percent)"
        case .ended:
            hover = nil
            hoverText = nil
        }
    }

    private func selectRibbon(at point: CGPoint, layout: FlowGeometry) {
        if let ribbon = layout.ribbon(at: point) { onSelect(ribbon.link.filter) }
    }

    private func updateNodeHover(_ inside: Bool, nodeID: String) {
        if inside { hoveredNode = nodeID } else { hoveredNode = nil }
        hover = nil
        hoverText = nil
    }

    private func columnHeaders(_ layout: FlowGeometry, width: CGFloat) -> some View {
        ForEach(0..<3) { column in
            columnHeader(column, labelWidth: layout.labelWidth, width: width)
        }
    }

    private func columnHeader(_ column: Int, labelWidth: CGFloat, width: CGFloat) -> some View {
        let title = ["项目", "模型", "用量构成"][column]
        let x: CGFloat = column == 0 ? labelWidth / 2 : column == 1 ? width / 2 : width - labelWidth / 2
        return HStack(spacing: 6) {
            Text(String(format: "%02d", column + 1)).foregroundStyle(.tertiary)
            Text(title)
        }
        .font(.mono(10, weight: .medium)).foregroundStyle(.secondary)
        .frame(width: labelWidth, alignment: .leading)
        .position(x: x, y: 8)
    }

    private func nodeLabels(_ layout: FlowGeometry) -> some View {
        ForEach(graph.nodes) { node in
            if let label = layout.labelRects[node.id] { nodeButton(node, label: label) }
        }
    }

    private func nodeButton(_ node: FlowNode, label: CGRect) -> some View {
        let value = FlowStyle.value(node.value, metric: metric)
        let percent = Fmt.percent(node.value / graph.total)
        let description = "\(node.label) · \(value) · \(percent)"
        return Button { onSelect(node.filter) } label: {
            FlowNodeLabel(node: node, metric: metric, total: graph.total,
                          highlighted: hoveredNode == node.id, size: label.size)
        }
        .buttonStyle(.plain)
        .position(x: label.midX, y: label.midY)
        .onHover { inside in updateNodeHover(inside, nodeID: node.id) }
        .help(description)
        .accessibilityLabel(description)
    }

    @ViewBuilder private var hoverTooltip: some View {
        if let hoverText {
            Text(hoverText).font(.mono(10)).lineLimit(2).padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
        }
    }
}

private struct FlowNodeLabel: View {
    let node: FlowNode
    let metric: FlowMetric
    let total: Double
    let highlighted: Bool
    let size: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(node.label)
                .font(.mono(10.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 4) {
                Text(FlowStyle.value(node.value, metric: metric)).lineLimit(1)
                Spacer(minLength: 1)
                Text(Fmt.percent(node.value / total, digits: 1)).foregroundStyle(.tertiary)
            }.font(.mono(9)).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(width: size.width, height: size.height, alignment: .leading)
        .contentShape(Rectangle())
        .background(FlowStyle.color(node).opacity(highlighted ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 4))
    }
}
