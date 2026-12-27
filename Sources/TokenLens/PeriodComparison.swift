import SwiftUI

/// The user chooses two inclusive local dates. Ledger operations use an exclusive end.
struct DayRange: Hashable, Sendable {
    var first: Date
    var last: Date

    init(first: Date, last: Date, calendar: Calendar = .current) {
        self.first = calendar.startOfDay(for: min(first, last))
        self.last = calendar.startOfDay(for: max(first, last))
    }

    init(_ interval: DateInterval, calendar: Calendar = .current) {
        self.init(first: interval.start, last: max(interval.start, interval.end.addingTimeInterval(-1)), calendar: calendar)
    }

    func interval(calendar: Calendar = .current) -> DateInterval {
        DateInterval(start: calendar.startOfDay(for: first), end: calendar.dateInterval(of: .day, for: last)!.end)
    }

    var previous: DayRange {
        let cal = Calendar.current
        let length = (cal.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        return DayRange(first: cal.date(byAdding: .day, value: -length, to: first)!,
                        last: cal.date(byAdding: .day, value: -1, to: first)!)
    }
}

enum CustomPeriod: Equatable, Sendable {
    case recent(Int)
    case dates(DayRange)

    var label: String {
        switch self {
        case .recent(let days): return tr("近 \(days) 天")
        case .dates(let days): return Fmt.span(days.interval())
        }
    }

    func interval(now: Date, calendar: Calendar) -> DateInterval {
        switch self {
        case .recent(let count):
            let today = calendar.startOfDay(for: now)
            let first = calendar.date(byAdding: .day, value: 1 - min(max(1, count), 3650), to: today)!
            return DayRange(first: first, last: today, calendar: calendar).interval(calendar: calendar)
        case .dates(let range):
            return range.interval(calendar: calendar)
        }
    }

    static func load(from defaults: UserDefaults) -> Self {
        if let first = defaults.object(forKey: "customStartDate") as? Date,
           let last = defaults.object(forKey: "customEndDate") as? Date, first <= last {
            return .dates(DayRange(first: first, last: last))
        }
        let days = defaults.integer(forKey: "customDays")
        return .recent((1...3650).contains(days) ? days : 14)
    }

    func save(to defaults: UserDefaults) {
        switch self {
        case .dates(let range):
            defaults.set(range.first, forKey: "customStartDate")
            defaults.set(range.last, forKey: "customEndDate")
        case .recent(let days):
            defaults.removeObject(forKey: "customStartDate")
            defaults.removeObject(forKey: "customEndDate")
            defaults.set(days, forKey: "customDays")
        }
    }
}

private struct DayRangeFields: View {
    @Binding var days: DayRange
    var body: some View {
        HStack(spacing: 7) {
            DatePicker(tr("开始日期"), selection: Binding(get: { days.first }, set: {
                days = DayRange(first: $0, last: max(days.last, $0))
            }), in: ...Date.now, displayedComponents: .date).labelsHidden()
            Text(tr("至")).foregroundStyle(.secondary)
            DatePicker(tr("结束日期"), selection: Binding(get: { days.last }, set: {
                days = DayRange(first: min(days.first, $0), last: $0)
            }), in: ...Date.now, displayedComponents: .date).labelsHidden()
        }.fixedSize()
    }
}

struct CustomPeriodEditor: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var fixed: Bool
    @ViewState private var count: Int
    @ViewState private var days: DayRange

    init(period: CustomPeriod) {
        if case .recent(let value) = period {
            _fixed = ViewState(initialValue: false)
            _count = ViewState(initialValue: value)
        } else {
            _fixed = ViewState(initialValue: true)
            _count = ViewState(initialValue: 14)
        }
        _days = ViewState(initialValue: DayRange(period.interval(now: .now, calendar: .current)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSegments(tr("范围类型"), selection: $fixed, values: [false, true]) { $0 ? tr("指定日期") : tr("最近天数") }
                .interactionMotion(value: fixed)
            if fixed {
                DayRangeFields(days: $days)
            } else {
                HStack {
                    ForEach([3, 14, 60, 90, 180, 365], id: \.self) { n in
                        Button("\(n)") { store.setCustomPeriod(.recent(n)); dismiss() }.controlSize(.small)
                    }
                }
                HStack {
                    Text(tr("最近"))
                    TextField(tr("天数"), value: $count, format: .number).frame(width: 65)
                    Stepper(tr("天"), value: $count, in: 1...3650)
                }
            }
            HStack {
                Spacer()
                Button(tr("应用")) {
                    store.setCustomPeriod(fixed ? .dates(days) : .recent(min(max(1, count), 3650)))
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(14).frame(width: 340)
            .interactionMotion(value: fixed)
    }
}

struct ComparisonSide: Sendable {
    var totals = Totals()
    var projects: [String: Int] = [:]
    var models: [String: Int] = [:]
    var charges: [String: ProjectCharges] = [:]

    mutating func add(_ event: UsageEvent, cost: LedgerCharge, parts: [CostPart]) {
        totals.add(event, cost: cost)
        charges[event.project, default: ProjectCharges()].add(cost: cost, parts: parts)
        projects[event.project, default: 0] += event.total
        models[event.model, default: 0] += event.total
    }
}

struct PeriodComparison: Sendable {
    let id = UUID()
    var first = ComparisonSide()
    var second = ComparisonSide()
    var records: [ComparisonRecord] = []

    static func build(events: [UsageEvent], vendor: Vendor?,
                      first: DateInterval, second: DateInterval, book: PriceBook,
                      metas: [String: SessionMeta] = [:]) -> Self {
        var result = Self()
        for (i, event) in events.enumerated() where vendor == nil || event.vendor == vendor {
            if Task.isCancelled { break }
            let inA = event.date >= first.start && event.date < first.end
            let inB = event.date >= second.start && event.date < second.end
            guard inA || inB else { continue }
            let cost = book.charge(event)
            let record = ExplorationSnapshot.record(event, index: i, cost: cost, metas: metas, book: book)
            result.records.append(ComparisonRecord(record: record, inA: inA, inB: inB))
            if inA { result.first.add(event, cost: cost, parts: record.parts) }
            if inB { result.second.add(event, cost: cost, parts: record.parts) }
        }
        return result
    }
}

struct PeriodComparisonSheet: View {
    @Environment(UsageStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @ViewState private var a: DayRange
    @ViewState private var b: DayRange
    @ViewState private var result: PeriodComparison?
    @ViewState private var byModel = false
    @ViewState private var money = false

    init(current: DateInterval) {
        let recent = DayRange(current.duration > 0 ? current : TimeRange.week.interval(now: .now, earliest: nil))
        _b = ViewState(initialValue: recent)
        _a = ViewState(initialValue: recent.previous)
    }

    private struct Query: Hashable {
        let a, b: DayRange
        let generation, pricing: Int
        let vendor: Vendor?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(tr("时段对比"), systemImage: "rectangle.split.2x1").font(.title3.weight(.semibold))
                Text(store.scope.label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Text("A").foregroundStyle(.secondary)
                DayRangeFields(days: $a)
                Spacer()
                Text("B").foregroundStyle(.secondary)
                DayRangeFields(days: $b)
            }
            GlassSegments(tr("比较内容"), selection: $money, values: [false, true]) { $0 ? tr("费用瀑布图") : tr("用量变化") }
                .frame(width: 215)
                .interactionMotion(value: money)
            if let result, money {
                CostWaterfallView(comparison: result)
            } else if let result {
                let x = result.first.totals, y = result.second.totals
                Grid(alignment: .trailing, horizontalSpacing: 22, verticalSpacing: 8) {
                    GridRow {
                        Text(tr("指标")).gridColumnAlignment(.leading)
                        Text("A"); Text("B"); Text(tr("变化 B − A"))
                    }.font(.caption).foregroundStyle(.secondary)
                    entry("Token", Fmt.tokens(x.total), Fmt.tokens(y.total), signed(y.total - x.total))
                    entry(tr("请求"), Fmt.exact(x.requests), Fmt.exact(y.requests), signed(y.requests - x.requests))
                    entry(tr("缓存命中率"), hitRate(x), hitRate(y),
                          hasInput(x) && hasInput(y) ? String(format: tr("%+.1f 个百分点"), locale: AppLanguage.displayLocale, (y.hitRate - x.hitRate) * 100) : "—")
                    entry(tr("API 等价"), Fmt.coveredMoney(x), Fmt.coveredMoney(y),
                          x.unpriced + y.unpriced > 0 ? tr("价格不全") : (y.cost >= x.cost ? "+" : "−") + Fmt.money(abs(y.cost - x.cost)))
                }.font(.body.monospacedDigit())
                Divider()
                HStack {
                    Text(tr("Token 变化")).font(.headline)
                    Spacer()
                    GlassSegments(tr("分组"), selection: $byModel, values: [false, true]) { $0 ? tr("模型") : tr("项目") }
                        .frame(width: 140)
                        .interactionMotion(value: byModel)
                }
                let left = byModel ? result.first.models : result.first.projects
                let right = byModel ? result.second.models : result.second.projects
                let rows = Set(left.keys).union(right.keys).sorted {
                    let l = abs(right[$0, default: 0] - left[$0, default: 0])
                    let r = abs(right[$1, default: 0] - left[$1, default: 0])
                    return l == r ? $0 < $1 : l > r
                }
                let largest = rows.first.map { abs(right[$0, default: 0] - left[$0, default: 0]) } ?? 0
                if rows.isEmpty { ContentUnavailableView(tr("两个时段均无记录"), systemImage: "calendar") }
                else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(rows, id: \.self) { key in
                                let delta = right[key, default: 0] - left[key, default: 0]
                                HStack {
                                    Text(byModel ? Pricing.displayName(key) : (key.isEmpty ? tr("未归属项目") : key))
                                        .lineLimit(1).help(key)
                                    Spacer()
                                    RollingNumber(Fmt.tokens(left[key, default: 0]) + " → " + Fmt.tokens(right[key, default: 0]))
                                        .foregroundStyle(.secondary)
                                    deltaBar(delta, maximum: largest)
                                    RollingNumber(signed(delta), value: Double(delta)).monospacedDigit().frame(width: 78, alignment: .trailing)
                                }.font(.mono(12)).padding(.vertical, 3)
                                Divider()
                            }
                        }
                    }
                }
            } else { LensLoadingStatus(tr("时段对比")).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .padding(20).frame(width: 716, height: 476)
        .interactionMotion(value: byModel)
        .interactionMotion(value: money)
        .task(id: Query(a: a, b: b, generation: store.analysisGeneration, pricing: settings.pricingRevision, vendor: store.vendorFilter)) {
            result = nil
            let loadStarted = LensWorkClock()
            defer { LensLoadClock.finish(tr("时段对比"), since: loadStarted) }
            let fresh = await store.comparePeriods(a.interval(), b.interval())
            if !Task.isCancelled { result = fresh }
        }
    }

    private func deltaBar(_ delta: Int, maximum: Int) -> some View {
        Canvas { context, size in
            let center = size.width / 2
            let half = size.height / 2
            let extent = center * Double(abs(delta)) / Double(max(1, maximum))
            let rail = CGRect(x: 0, y: half - 0.5, width: size.width, height: 1)
            context.fill(Path(rail), with: .color(.secondary.opacity(0.24)))
            let zero = CGRect(x: center - 0.5, y: 0, width: 1, height: size.height)
            context.fill(Path(zero), with: .color(.secondary.opacity(0.55)))
            let bar = CGRect(x: delta < 0 ? center - extent : center, y: half - 2.5, width: extent, height: 5)
            context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(delta < 0 ? Palette.series(6) : Palette.accent))
        }.frame(width: 104, height: 12).accessibilityHidden(true)
    }

    private func entry(_ title: String, _ first: String, _ second: String, _ delta: String) -> some View {
        GridRow {
            Text(title)
            RollingNumber(first)
            RollingNumber(second)
            RollingNumber(delta)
        }
    }

    private func hasInput(_ totals: Totals) -> Bool { totals.input + totals.cacheRead + totals.cacheWrite > 0 }
    private func hitRate(_ totals: Totals) -> String { hasInput(totals) ? Fmt.percent(totals.hitRate) : "—" }
    private func signed(_ count: Int) -> String { (count > 0 ? "+" : count < 0 ? "−" : "") + Fmt.tokens(abs(count)) }
}
