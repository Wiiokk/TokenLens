import SwiftUI

struct ProjectCharges: Sendable {
    var coverage = PricedAmount()
    var parts: [CostCategory: Double] = [:]

    mutating func add(cost: LedgerCharge, parts: [CostPart]) {
        coverage.add(cost)
        for part in parts { self.parts[part.category, default: 0] += part.amount }
    }
}

struct ComparisonRecord: Identifiable, Sendable {
    let record: AnalysisRecord
    let inA: Bool
    let inB: Bool
    var id: String { record.id }
}

struct WaterfallStep: Identifiable {
    enum ID: Hashable { case a, b, individual(String), others }
    let id: ID
    let name: String
    let from: Double
    let to: Double
    let projects: Set<String>
    var delta: Double { to - from }
    var isTotal: Bool { id == .a || id == .b }

    static func make(_ result: PeriodComparison, expanded: Bool) -> [Self] {
        let a = result.first, b = result.second
        func delta(_ key: String) -> Double { (b.charges[key]?.coverage.value ?? 0) - (a.charges[key]?.coverage.value ?? 0) }
        let keys = Set(a.charges.keys).union(b.charges.keys).sorted {
            let x = abs(delta($0)), y = abs(delta($1))
            return x == y ? $0 < $1 : x > y
        }
        var cursor = a.totals.cost
        var steps = [Self(id: .a, name: tr("A 期"), from: 0, to: cursor, projects: [])]
        for key in keys.prefix(expanded ? keys.count : 6) {
            let end = cursor + delta(key)
            steps.append(Self(id: .individual(key), name: key.isEmpty ? tr("未归属项目") : key, from: cursor, to: end, projects: [key]))
            cursor = end
        }
        if !expanded, keys.count > 6 {
            let rest = keys.dropFirst(6)
            steps.append(Self(id: .others, name: tr("其他 ") + String(rest.count), from: cursor,
                              to: cursor + rest.reduce(0) { $0 + delta($1) }, projects: Set(rest)))
        }
        steps.append(Self(id: .b, name: tr("B 期"), from: 0, to: b.totals.cost, projects: []))
        return steps
    }
}

struct CostWaterfallView: View {
    @Environment(\.pixelLength) private var pixel
    let comparison: PeriodComparison
    @ViewState private var expanded = false
    @ViewState private var selected: WaterfallStep?

    var body: some View {
        let a = comparison.first.totals, b = comparison.second.totals
        let steps = WaterfallStep.make(comparison, expanded: expanded)
        let maxHeight = max(steps.map { max($0.from, $0.to) }.max() ?? 0, 0.000001)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("已计金额变化")).font(.headline)
                    Text(tr("A 期 ") + Fmt.coveredMoney(a) + tr("   →   B 期 ") + Fmt.coveredMoney(b))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if a.pricedRecords + b.pricedRecords > 0 {
                    RollingNumber(Self.signedMoney(b.cost - a.cost), value: b.cost - a.cost).font(.mono(21, weight: .semibold))
                }
            }
            if comparison.records.isEmpty {
                ContentUnavailableView(tr("两个时段均无记录"), systemImage: "calendar")
            } else if a.pricedRecords + b.pricedRecords == 0 {
                ContentUnavailableView(tr("两个时段的记录均未定价"), systemImage: "tag")
            } else {
                GeometryReader { geometry in
                    let width = max(65, geometry.size.width / CGFloat(steps.count))
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(steps) { step in
                                if step.isTotal {
                                    column(step, maxHeight: maxHeight).frame(width: width)
                                        .accessibilityElement(children: .combine)
                                } else {
                                    Button { selected = step } label: {
                                        column(step, maxHeight: maxHeight).frame(width: width)
                                    }.buttonStyle(.plain)
                                        .accessibilityLabel(step.name + "，" + label(step))
                                        .help(step.name + " · " + label(step) + tr(" · 点击查看费用分项"))
                                }
                            }
                        }
                    }
                }.frame(height: 155)
                if Set(comparison.first.charges.keys).union(comparison.second.charges.keys).count > 6 {
                    Button(expanded ? tr("合并其他项目") : tr("展开其他项目")) { expanded.toggle() }.controlSize(.small)
                        .interactionMotion(value: expanded)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            Divider()
            Text(tr("金额待核   A 期 ") + String(a.unpriced) + tr(" 条   ·   B 期 ") + String(b.unpriced) + tr(" 条"))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }.padding(14)
            .lensSurface(in: RoundedRectangle(cornerRadius: 11))
            .interactionMotion(value: expanded)
            .lensSheet(item: $selected) { CostProjectDetail(comparison: comparison, step: $0) }
    }

    static func signedMoney(_ value: Double) -> String {
        (value > 0 ? "+" : value < 0 ? "−" : "") + Fmt.money(abs(value))
    }

    private func label(_ step: WaterfallStep) -> String {
        switch step.id {
        case .a: Fmt.coveredMoney(comparison.first.totals)
        case .b: Fmt.coveredMoney(comparison.second.totals)
        default: Self.signedMoney(step.delta)
        }
    }

    private func column(_ step: WaterfallStep, maxHeight: Double) -> some View {
        let tint = step.isTotal ? Palette.accent : step.delta < 0 ? Palette.series(6) : Palette.series(2)
        return VStack(spacing: 6) {
            Text(label(step))
                .font(.mono(10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Canvas { context, size in
                // Connectors at zero and at the peak both fit inside the plot.
                let plotHeight = max(0, size.height - pixel)
                let y0 = pixel / 2 + plotHeight * (1 - max(0, step.from) / maxHeight)
                let y1 = pixel / 2 + plotHeight * (1 - max(0, step.to) / maxHeight)
                let left = size.width * 0.22, right = size.width - left
                let baseline = CGRect(x: 0, y: size.height - pixel, width: size.width, height: pixel)
                context.fill(Path(baseline), with: .color(.secondary))
                var line = Path()
                if step.id != .a {
                    let y = step.id == .b ? y1 : y0
                    line.move(to: .init(x: 0, y: y)); line.addLine(to: .init(x: left, y: y))
                }
                if step.id != .b { line.move(to: .init(x: right, y: y1)); line.addLine(to: .init(x: size.width, y: y1)) }
                context.stroke(line, with: .color(.secondary), style: StrokeStyle(lineWidth: pixel, dash: [2, 2]))
                let rect = CGRect(x: left, y: min(y0, y1), width: right-left, height: abs(y1-y0))
                if rect.height > 0 {
                    context.fill(Path(roundedRect: rect, cornerRadius: min(3, rect.height / 2)), with: .color(tint))
                }
            }.frame(height: 94).accessibilityHidden(true)
            Text(step.name).font(.caption).lineLimit(1).truncationMode(.middle).padding(.horizontal, 2)
        }.contentShape(Rectangle())
    }
}

private struct CostProjectDetail: View {
    let comparison: PeriodComparison
    let step: WaterfallStep
    @Environment(\.dismiss) private var dismiss
    @ViewState private var category: CostCategory?
    @ViewState private var selected: AnalysisRecord?
    @ViewState private var page = 0
    @ViewState private var showA = false
    @ViewState private var matches: [ComparisonRecord] = []
    @ViewState private var ready: Filter?
    private struct Filter: Equatable {
        let comparisonID: UUID
        let projects: Set<String>
        let showA: Bool
        let category: CostCategory?
    }

    var body: some View {
        let side = showA ? comparison.first : comparison.second
        let filter = Filter(comparisonID: comparison.id, projects: step.projects, showA: showA, category: category)
        let rows = ready == filter ? matches : []
        let pages = max(1, (rows.count + 49) / 50)
        let current = min(page, pages - 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(step.name).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 4) {
                GridRow { Text(tr("费用分项")).gridColumnAlignment(.leading); Text(tr("A 期已计")); Text(tr("B 期已计")); Text(tr("变化")) }
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(CostCategory.allCases) { c in
                    let a = amount(c, comparison.first), b = amount(c, comparison.second)
                    GridRow {
                        Button { category = c; page = 0 } label: { Label(c.label, systemImage: category == c ? "checkmark.circle.fill" : "circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(c.color)
                        RollingNumber(Fmt.coveredMoney(coverage(comparison.first), value: a), value: a)
                        RollingNumber(Fmt.coveredMoney(coverage(comparison.second), value: b), value: b)
                        RollingNumber(CostWaterfallView.signedMoney(b-a), value: b-a)
                    }
                }
            }.font(.body.monospacedDigit())
            Divider()
            HStack {
                GlassSegments(tr("记录来源"), selection: $showA, values: [true, false]) { $0 ? tr("A 期") : tr("B 期") }
                    .fixedSize()
                    .interactionMotion(value: showA)
                Text((category?.label ?? tr("全部分项")) + " · " + String(rows.count) + tr(" 条")).font(.caption)
                if category != nil { Button(tr("清除筛选")) { category = nil; page = 0 }.controlSize(.small) }
                Spacer()
                Button { page = current-1 } label: { Image(systemName: "chevron.left") }.disabled(current == 0).accessibilityLabel(tr("上一页"))
                Text("\(current+1)/\(pages)").font(.caption.monospacedDigit())
                Button { page = current+1 } label: { Image(systemName: "chevron.right") }.disabled(current+1 >= pages).accessibilityLabel(tr("下一页"))
            }
            List(Array(rows.dropFirst(current*50).prefix(50))) { row in
                Button { selected = row.record } label: {
                    HStack {
                        Text(Fmt.stamp(row.record.event.date)).font(.mono(10))
                        Text(Pricing.displayName(row.record.event.model)).lineLimit(1)
                        Text(row.record.event.kind.label).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(charge(row.record)).monospacedDigit()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .overlay {
                if ready != filter { ProgressView().controlSize(.small) }
            }
            let missing = step.projects.reduce(0) { $0 + (side.charges[$1]?.coverage.unpriced ?? 0) }
            Text(tr("所选项目本期金额待核 ") + String(missing) + tr(" 条")).font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(width: 650, height: 420)
            .onChange(of: showA) { _, _ in page = 0 }
            .task(id: filter) {
                let records = comparison.records
                let worker = Task.detached(priority: .userInitiated) {
                    records.reversed().filter { row in
                        guard !Task.isCancelled, filter.showA ? row.inA : row.inB,
                              filter.projects.contains(row.record.event.project) else { return false }
                        guard let category = filter.category else { return true }
                        return category.tokens(row.record.event) > 0 || row.record.parts.contains { $0.category == category && $0.amount > 0 }
                    }
                }
                let fresh = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { return }
                matches = fresh
                ready = filter
            }
            .lensSheet(item: $selected) { RecordDetailSheet(record: $0) }
    }

    private func coverage(_ side: ComparisonSide) -> PricedAmount {
        step.projects.reduce(into: PricedAmount()) { sum, key in
            if let project = side.charges[key] { sum.merge(project.coverage) }
        }
    }

    private func amount(_ c: CostCategory, _ side: ComparisonSide) -> Double {
        step.projects.reduce(0) { $0 + (side.charges[$1]?.parts[c] ?? 0) }
    }

    private func charge(_ record: AnalysisRecord) -> String {
        guard let category else { return RequestsPage.money(record.charge) }
        if let part = record.parts.first(where: { $0.category == category }) { return Fmt.money(part.amount) }
        return record.charge.incomplete ? tr("待核") : Fmt.money(0)
    }
}
