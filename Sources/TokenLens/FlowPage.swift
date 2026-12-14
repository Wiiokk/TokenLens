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
        let hash = node.id.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
        return Palette.series(Int(hash % 8))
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
                        Text("每一份用量，都有去向").font(.mono(19, weight: .semibold))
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
                        HStack {
                            Text("项目"); Spacer(); Text("模型"); Spacer(); Text("构成")
                        }.font(.mono(10, weight: .semibold)).foregroundStyle(.secondary)
                        FlowSankey(graph: graph, metric: metric) { select($0) }
                            .frame(height: 380)
                        Text("悬停查看占比，点击节点或流带筛选记录。“其他”保留完整成员。")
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

struct FlowGeometry {
    struct Ribbon: Identifiable {
        let link: FlowLink
        let path: Path
        let color: Color
        var id: String { link.id }
    }
    var rects: [String: CGRect] = [:]
    var labels: [String: CGFloat] = [:]
    var ribbons: [Ribbon] = []

    init(graph: FlowGraph, size: CGSize) {
        guard graph.total > 0 else { return }
        let gap: CGFloat = 16
        let maxCount = (0...2).map { c in graph.nodes.filter { $0.column == c }.count }.max() ?? 1
        let height = max(1, size.height - 24 - CGFloat(max(0, maxCount - 1)) * gap)
        let scale = height / graph.total
        for column in 0...2 {
            let nodes = graph.nodes.filter { $0.column == column }
            let occupied = height + CGFloat(max(0, nodes.count - 1)) * gap
            var y = (size.height - occupied) / 2
            let x = column == 0 ? CGFloat(4) : column == 1 ? size.width / 2 - 5 : size.width - 14
            for node in nodes {
                let h = node.value * scale
                rects[node.id] = CGRect(x: x, y: y, width: 10, height: h)
                y += h + gap
            }
            var last: CGFloat = -20
            for (index, node) in nodes.enumerated() {
                let cap = size.height - 16 - CGFloat(nodes.count - index - 1) * 38
                let labelY = min(cap, max(last + 38, rects[node.id]!.midY))
                labels[node.id] = labelY
                last = labelY
            }
        }
        var out: [String: CGFloat] = [:], input: [String: CGFloat] = [:]
        let ordered = graph.links.sorted {
            let a = (rects[$0.source]?.minY ?? 0, rects[$0.target]?.minY ?? 0)
            let b = (rects[$1.source]?.minY ?? 0, rects[$1.target]?.minY ?? 0)
            return a.0 == b.0 ? a.1 < b.1 : a.0 < b.0
        }
        for link in ordered {
            guard let source = rects[link.source], let target = rects[link.target],
                  let node = graph.nodes.first(where: { $0.id == link.target }) else { continue }
            let h = link.value * scale
            let a = source.minY + out[link.source, default: 0], b = target.minY + input[link.target, default: 0]
            out[link.source, default: 0] += h; input[link.target, default: 0] += h
            let x1 = source.maxX, x2 = target.minX, dx = (x2 - x1) * 0.46
            var path = Path()
            path.move(to: CGPoint(x: x1, y: a))
            path.addCurve(to: CGPoint(x: x2, y: b), control1: CGPoint(x: x1 + dx, y: a), control2: CGPoint(x: x2 - dx, y: b))
            path.addLine(to: CGPoint(x: x2, y: b + h))
            path.addCurve(to: CGPoint(x: x1, y: a + h), control1: CGPoint(x: x2 - dx, y: b + h), control2: CGPoint(x: x1 + dx, y: a + h))
            path.closeSubpath()
            ribbons.append(Ribbon(link: link, path: path, color: FlowStyle.color(node)))
        }
    }
}

struct FlowSankey: View {
    let graph: FlowGraph
    let metric: FlowMetric
    var onSelect: (FlowFilter) -> Void
    @ViewState private var hover: String?
    @ViewState private var hoverText: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let layout = FlowGeometry(graph: graph, size: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for ribbon in layout.ribbons {
                        context.fill(ribbon.path, with: .color(ribbon.color.opacity(hover == ribbon.id ? 0.62 : 0.22)))
                    }
                    for node in graph.nodes {
                        if let rect = layout.rects[node.id] {
                            context.fill(Path(rect), with: .color(FlowStyle.color(node)))
                        }
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        if let ribbon = layout.ribbons.first(where: { $0.path.contains(point) || $0.path.strokedPath(.init(lineWidth: 7)).contains(point) }) {
                            hover = ribbon.id
                            let from = graph.nodes.first { $0.id == ribbon.link.source }?.label ?? ""
                            let to = graph.nodes.first { $0.id == ribbon.link.target }?.label ?? ""
                            hoverText = from + " → " + to + " · " + FlowStyle.value(ribbon.link.value, metric: metric)
                                + " · " + Fmt.percent(ribbon.link.value / graph.total)
                        } else { hover = nil; hoverText = nil }
                    case .ended: hover = nil; hoverText = nil
                    }
                }
                .onTapGesture { if let ribbon = layout.ribbons.first(where: { $0.id == hover }) { onSelect(ribbon.link.filter) } }
                .accessibilityHidden(true)
                ForEach(graph.nodes) { node in
                    if let rect = layout.rects[node.id] {
                        Button { onSelect(node.filter) } label: {
                            VStack(alignment: node.column == 2 ? .trailing : .leading, spacing: 2) {
                                Text(node.label).font(.mono(10.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                                Text(FlowStyle.value(node.value, metric: metric)).font(.mono(9)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.horizontal, 5).padding(.vertical, 3)
                            .frame(width: min(156, geo.size.width * 0.25), alignment: node.column == 2 ? .trailing : .leading)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.91), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .position(x: node.column == 2 ? rect.minX - min(78, geo.size.width * 0.125) - 4
                                  : rect.maxX + min(78, geo.size.width * 0.125) + 4,
                                  y: layout.labels[node.id] ?? rect.midY)
                        .help(node.label + " · " + FlowStyle.value(node.value, metric: metric)
                              + " · " + Fmt.percent(node.value / graph.total))
                    }
                }
                if let hoverText {
                    Text(hoverText).font(.mono(10)).padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}
