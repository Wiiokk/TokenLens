import SwiftUI

struct ModelSimulationSheet: View {
    let title: String
    let timeline: SessionTimeline
    let revision: String
    let isCurrent: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var baseline = ""
    @ViewState private var alternative = ""
    @ViewState private var result: ModelSimulation?
    @ViewState private var calculated: Selection?

    private struct Selection: Equatable {
        let baseline: String
        let alternative: String
        let scope: String
        let prices: Int
        let isCurrent: Bool
    }

    var body: some View {
        let book = settings.priceBook
        let models = Set((settings.rules + settings.onlinePrices).filter { $0.match == .exact }.map(\.key))
            .filter { !$0.isEmpty && book.rule(for: $0) != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        let observed = timeline.records.last(where: { $0.event.kind == .request && $0.event.client != .chat })?.event.model.lowercased()
        let left = models.contains(baseline) ? baseline : (observed.flatMap { models.contains($0) ? $0 : nil } ?? models.first ?? "")
        let right = models.contains(alternative) && alternative != left ? alternative : defaultAlternative(to: left, models: models, book: book)
        let choice = Selection(baseline: left, alternative: right, scope: revision, prices: settings.pricingRevision, isCurrent: isCurrent)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("换模型试算")).font(.mono(18, weight: .semibold))
                    Text(title).font(.mono(11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(Fmt.span(timeline.interval) + " · " + (store.scope.label))
                .font(.mono(11)).foregroundStyle(.secondary)
            if models.count < 2 {
                ContentUnavailableView(tr("需要两个有价格的模型"), systemImage: "tag",
                                       description: Text(tr("在价格设置中添加模型或获取官方报价。")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 14) {
                    modelPicker(tr("基准模型"), chosen: left, options: models, book: book) { next in
                        if next == right { alternative = left }
                        baseline = next
                    }
                    modelPicker(tr("对比模型"), chosen: right, options: models, book: book) { next in
                        if next == left { baseline = right }
                        alternative = next
                    }
                }
                if isCurrent, calculated == choice, let result {
                    comparison(result, currency: book.display)
                } else {
                    LensLoadingStatus(tr("正在试算…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(20).frame(width: 650, height: 450)
        .task(id: choice) {
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("正在试算…"), since: loadStarted) }
            guard choice.isCurrent, models.count > 1 else { return }
            let records = timeline.records
            let worker = Task.detached(priority: .userInitiated) {
                ModelSimulation.compare(records: records, first: left, second: right, book: book)
            }
            let value = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            result = value
            calculated = choice
        }
    }

    private func defaultAlternative(to first: String, models: [String], book: PriceBook) -> String {
        let others = models.filter { $0 != first }
        if first.hasSuffix("-astra"), let sibling = others.first(where: { $0 == first.dropLast(5) + "sol" }) {
            return sibling
        }
        return others.first { book.rule(for: $0)?.vendor == book.rule(for: first)?.vendor } ?? others.first ?? ""
    }

    private func modelPicker(_ label: String, chosen: String, options: [String], book: PriceBook,
                             select: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.mono(10, weight: .medium)).foregroundStyle(.secondary)
            Picker(label, selection: Binding(get: { chosen }, set: select)) {
                ForEach(Vendor.allCases) { vendor in
                    let group = options.filter { book.rule(for: $0)?.vendor == vendor }
                    if !group.isEmpty {
                        Section(vendor.company) {
                            ForEach(group, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
            }.labelsHidden()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func comparison(_ r: ModelSimulation, currency: Currency) -> some View {
        if r.comparable > 0 {
            let delta = r.second.total - r.first.total
            let largest = max(r.first.total, r.second.total)
            HStack(spacing: 14) {
                costBar(r.first, maximum: largest)
                costBar(r.second, maximum: largest)
            }
            VStack(alignment: .leading, spacing: 3) {
                let difference = amount(abs(delta), currency)
                Text(delta == 0 ? tr("两种模型报价相同")
                     : (delta < 0 ? tr("对比模型少 \(difference)") : tr("对比模型多 \(difference)")))
                    .font(.mono(18, weight: .semibold))
                RollingNumber(tr("共同可计价 ") + String(r.comparable) + " / " + String(r.measured) + tr(" 次真实请求"), value: Double(r.comparable))
                    .font(.mono(10)).foregroundStyle(.secondary)
            }.padding(.vertical, 3)
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 5) {
                GridRow {
                    Text(tr("用量构成")).gridColumnAlignment(.leading)
                    Text("Token")
                    Text(tr("基准金额"))
                    Text(tr("对比金额"))
                }.foregroundStyle(.secondary)
                Divider()
                ForEach(ModelSimulation.categories) { c in
                    GridRow {
                        HStack(spacing: 6) {
                            Circle().fill(c.color).frame(width: 6, height: 6)
                            Text(c.label)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        RollingNumber(Fmt.exact(r.tokens[c] ?? 0), value: Double(r.tokens[c] ?? 0))
                        RollingNumber(amount(r.first.amounts[c] ?? 0, currency), value: r.first.amounts[c])
                        RollingNumber(amount(r.second.amounts[c] ?? 0, currency), value: r.second.amounts[c])
                    }
                }
                Divider()
                GridRow {
                    Text(tr("合计"))
                    RollingNumber(Fmt.exact(r.tokens.values.reduce(0, +)))
                    RollingNumber(amount(r.first.total, currency), value: r.first.total)
                    RollingNumber(amount(r.second.total, currency), value: r.second.total)
                }.fontWeight(.bold)
            }.font(.mono(11)).monospacedDigit()
            if r.first.longRequests + r.second.longRequests > 0 {
                Text(tr("长上下文档位 · 基准 ") + String(r.first.longRequests) + tr(" 次 · 对比 ") + String(r.second.longRequests) + tr(" 次"))
                    .font(.mono(10)).foregroundStyle(.secondary)
            }
        } else {
            ContentUnavailableView(r.measured == 0 ? tr("当前范围没有实测请求") : tr("没有两种模型均可计价的请求"), systemImage: "equal.circle")
                .frame(maxWidth: .infinity)
        }
        if r.first.missing + r.second.missing > 0 {
            Text(tr("缺价请求 · 基准 ") + String(r.first.missing) + tr(" 次 · 对比 ") + String(r.second.missing) + tr(" 次"))
                .font(.mono(10)).foregroundStyle(Palette.warning)
        }
        if r.estimatedOrHidden > 0 {
            Text(tr("另有 ") + String(r.estimatedOrHidden) + tr(" 条估算或后台记录")).font(.mono(10)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
    }

    private func costBar(_ column: ModelSimulation.Column, maximum: Double) -> some View {
        Canvas { context, size in
            guard maximum > 0 else { return }
            var x: CGFloat = 0
            for category in ModelSimulation.categories {
                let width = size.width * CGFloat((column.amounts[category] ?? 0) / maximum)
                context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(category.color))
                x += width
            }
        }.frame(height: 6).background(.quaternary).clipShape(Capsule()).accessibilityHidden(true)
    }

    private func amount(_ value: Double, _ currency: Currency) -> String {
        let precision: FloatingPointFormatStyle<Double>.Configuration.Precision =
            value > 0 && value < 0.01 ? .significantDigits(1...3) : .fractionLength(2)
        return currency.symbol + value.formatted(.number.precision(precision))
    }
}
