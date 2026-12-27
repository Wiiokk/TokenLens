import SwiftUI

struct OfficialSchedule: Identifiable, Codable, Sendable {
    var id = UUID()
    let observed: Date
    let rules: [PriceRule]

    static func updating(_ history: [Self], with rules: [PriceRule], at date: Date) -> [Self] {
        if let last = history.last, QuoteChange.compare(last.rules, rules).isEmpty { return history }
        return history + [Self(observed: date, rules: rules)]
    }
}

struct QuoteChange: Identifiable, Sendable {
    enum Kind: String { case added = "新增", raised = "涨价", reduced = "降价", revised = "调整", removed = "撤下" }
    struct Field: Identifiable, Sendable {
        let name: String
        let old, new: Double?
        var id: String { name }
    }
    let model: String
    let kind: Kind
    let fields: [Field]
    var id: String { model }

    private static func fields(_ rule: PriceRule?) -> [(String, Double?)] {
        let long = rule?.longThreshold != nil
        return [(tr("输入"), rule?.input), (tr("缓存读取"), rule?.cacheReadRate(long: false)), (tr("输出"), rule?.output),
                (tr("缓存写入"), rule?.cacheWrite), (tr("12 小时写入"), rule?.cacheWrite12h),
                (tr("长上下文门槛（Token）"), rule?.longThreshold.map(Double.init)),
                (tr("长输入"), long ? rule?.longInput : nil), (tr("长缓存读取"), long ? rule?.cacheReadRate(long: true) : nil),
                (tr("长输出"), long ? rule?.longOutput : nil), (tr("长缓存写入"), long ? rule?.longCacheWrite : nil),
                (tr("长上下文 12 小时写入"), long ? rule?.longCacheWrite12h : nil),
                ("Fast ×", rule?.publishedFastFactor)]
    }

    static func compare(_ old: [PriceRule], _ new: [PriceRule]) -> [Self] {
        let a = Dictionary(uniqueKeysWithValues: old.map { ($0.key, $0) })
        let b = Dictionary(uniqueKeysWithValues: new.map { ($0.key, $0) })
        return Set(a.keys).union(b.keys).sorted().compactMap { key in
            let changed = zip(fields(a[key]), fields(b[key])).compactMap { before, after -> Field? in
                before.1 == after.1 ? nil : Field(name: before.0, old: before.1, new: after.1)
            }
            let kind: Kind
            if a[key] == nil { kind = .added }
            else if b[key] == nil { kind = .removed }
            else if changed.isEmpty { return nil }
            else if a[key]?.longThreshold != b[key]?.longThreshold || changed.contains(where: { $0.old == nil || $0.new == nil }) {
                kind = .revised
            } else {
                let rising = changed.contains { ($0.new ?? 0) > ($0.old ?? 0) }
                let falling = changed.contains { ($0.new ?? 0) < ($0.old ?? 0) }
                kind = rising && falling ? .revised : (rising ? .raised : .reduced)
            }
            return Self(model: key, kind: kind, fields: changed)
        }
    }
}

struct OfficialImpact: Sendable {
    var measured = 0
    var comparable = 0
    var previous = 0.0
    var current = 0.0
    var onlyPrevious = 0
    var onlyCurrent = 0
    var manual = 0
    var neither: Int { measured - comparable - onlyPrevious - onlyCurrent }

    static func interval(now: Date, calendar: Calendar = .current) -> DateInterval {
        let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now))!
        return DateInterval(start: start, end: now)
    }

    static func build(events: [UsageEvent], old: OfficialSchedule, new: OfficialSchedule, local: PriceBook, now: Date) -> Self {
        let a = PriceBook(officialRules: old.rules, usdToCny: local.usdToCny, display: local.display)
        let b = PriceBook(officialRules: new.rules, usdToCny: local.usdToCny, display: local.display)
        let span = interval(now: now)
        var result = Self()
        for e in events where e.vendor == .openai && e.kind == .request && e.client != .chat && e.date >= span.start && e.date < span.end {
            if Task.isCancelled { break }
            result.measured += 1
            let previous = a.cost(e), current = b.cost(e)
            if local.hasManualRule(for: e.model) { result.manual += 1 }
            switch (previous, current) {
            case let (x?, y?): result.comparable += 1; result.previous += x; result.current += y
            case (_?, nil): result.onlyPrevious += 1
            case (nil, _?): result.onlyCurrent += 1
            default: break
            }
        }
        return result
    }
}

struct OfficialImpactSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var target: UUID?
    @ViewState private var impact: OfficialImpact?
    @ViewState private var displayed: Calculation?
    @ViewState private var expanded: String?
    @ViewState private var now = Date.now
    private struct Calculation: Equatable {
        let id: UUID?
        let ledger, pricing: Int
    }

    var body: some View {
        let history = settings.officialHistory
        let idx = history.firstIndex { $0.id == target } ?? max(0, history.count-1)
        let key = Calculation(id: history.indices.contains(idx) ? history[idx].id : nil,
                              ledger: store.analysisGeneration, pricing: settings.pricingRevision)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("官方调价影响")).font(.title3.bold())
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if history.count < 2 {
                ContentUnavailableView(history.isEmpty ? tr("尚未获取官方报价") : tr("已保存第一份报价"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(history.last.map { tr("基准观察时间 ") + stamp($0.observed) + tr("。下次观察到价格变化后，可用同一批请求比较。") } ?? tr("在价格页点击「在线查价」，建立本机比较基准。")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if idx > 0 {
                let old = history[idx-1], new = history[idx]
                Picker(tr("观察版本"), selection: Binding(get: { new.id }, set: { target = $0; expanded = nil })) {
                    ForEach(Array(history.dropFirst().reversed())) { item in Text(stamp(item.observed)).tag(item.id) }
                }.fixedSize()
                Text(tr("首次观察到新报价 ") + stamp(new.observed) + tr(" · 上一份 ") + stamp(old.observed))
                    .font(.caption).foregroundStyle(.secondary)
                if displayed == key, let impact { readout(impact) }
                else { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                Divider()
                HStack { Text(tr("型号与费用项")).font(.headline); Spacer(); Text(tr("USD / 百万 Token")).font(.caption).foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(QuoteChange.compare(old.rules, new.rules)) { change in
                            Button { expanded = expanded == change.model ? nil : change.model } label: {
                                HStack {
                                    Image(systemName: expanded == change.model ? "chevron.down" : "chevron.right").frame(width: 12)
                                    Text(change.model).font(.mono(12)).lineLimit(1)
                                    Spacer()
                                    Text(localizedLabel(change.kind.rawValue)).font(.caption.weight(.medium))
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).padding(.vertical, 3)
                            if expanded == change.model {
                                ForEach(change.fields) { field in
                                    HStack {
                                        Text(field.name); Spacer()
                                        Text(rate(field.old) + "   →   " + rate(field.new))
                                    }.font(.caption.monospacedDigit()).foregroundStyle(.secondary).padding(.horizontal, 17)
                                }
                            }
                            Divider()
                        }
                    }
                }
            }
        }.padding(18).frame(width: 654, height: 452, alignment: .topLeading)
            .interactionMotion(value: expanded)
            .task(id: key) {
                guard history.count >= 2, idx > 0 else { return }
                let fresh = await store.officialImpact(from: history[idx-1], to: history[idx], now: now)
                if !Task.isCancelled { impact = fresh; displayed = key }
            }
    }

    private func readout(_ r: OfficialImpact) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("最近 30 天 · OpenAI 实测请求 · ") + Fmt.span(OfficialImpact.interval(now: now))).font(.caption)
            if r.comparable > 0 {
                HStack(alignment: .firstTextBaseline) {
                    RollingNumber(CostWaterfallView.signedMoney(r.current-r.previous), value: r.current-r.previous).font(.mono(24, weight: .semibold))
                    RollingNumber(Fmt.money(r.previous) + " → " + Fmt.money(r.current)).font(.body.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else { Text(tr("没有共同可计价请求")).font(.headline) }
            Text(tr("共同可计价 ") + String(r.comparable) + " / " + String(r.measured) + tr(" 次   ·   仅旧价 ") + String(r.onlyPrevious)
                 + tr("   ·   仅新价 ") + String(r.onlyCurrent) + tr("   ·   双方缺价 ") + String(r.neither))
                .font(.caption.monospacedDigit())
            if r.manual > 0 {
                Text(tr("匹配自定义价格的请求 ") + String(r.manual) + tr(" 次 · 本次按官方价试算"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .lensSurface(in: RoundedRectangle(cornerRadius: 10))
    }
    private func stamp(_ date: Date) -> String { date.formatted(date: .numeric, time: .standard) }
    private func rate(_ rate: Double?) -> String { rate?.formatted(.number.precision(.significantDigits(1...8))) ?? "—" }
}
