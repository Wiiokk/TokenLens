import Foundation

/// One editable price line. Amounts are per million tokens in `currency`.
struct PriceRule: Codable, Identifiable, Hashable, Sendable {
    enum Match: String, Codable, Sendable { case exact, contains }

    var id = UUID()
    /// Model id (lowercase). `.exact` also matches dated variants like `<id>-20260101`.
    var pattern: String
    var match: Match = .exact
    var vendor: Vendor
    var currency: Currency = .usd
    var input: Double
    var output: Double
    var cacheRead: Double
    /// nil: Anthropic-style 1.25x (5 min) / 2x (1 h) of input; others bill writes as input.
    var cacheWrite: Double? = nil
    /// Requests whose prompt exceeds this many tokens use the long-context prices (OpenAI).
    var longThreshold: Int? = nil
    var longInput: Double? = nil
    var longOutput: Double? = nil
    var longCacheRead: Double? = nil
    var longCacheWrite: Double? = nil
    /// A dash in the official table leaves this component unpriced. Optional for saved legacy rules.
    var cacheReadUnavailable: Bool? = nil
    var longCacheReadUnavailable: Bool? = nil
    /// Published 12-hour retention rates, shown for reference when logs omit retention.
    var cacheWrite12h: Double? = nil
    var longCacheWrite12h: Double? = nil
    /// Multiplier outside peak hours (DeepSeek: 0.5). Listed prices are peak prices.
    var offPeakFactor: Double? = nil
    /// Scheduled change in all token rates; the cutoff uses the timestamp of the request.
    var rateChangeAt: Date? = nil
    var rateChangeFactor: Double? = nil
    /// Optional for existing local rules and price history. Set only from
    /// complete, proportional Standard and Fast tables for the exact model.
    var publishedFastFactor: Double? = nil
    var note: String = ""

    var key: String { pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// UUIDs identify editor rows, not differences between two price schedules.
    func hasSameTerms(as other: PriceRule) -> Bool {
        var copy = other
        copy.id = id
        return self == copy
    }

    func cacheReadRate(long: Bool) -> Double? {
        if long {
            if longCacheReadUnavailable == true { return nil }
            if let longCacheRead { return longCacheRead }
        }
        return cacheReadUnavailable == true ? nil : cacheRead
    }

    /// OpenAI snapshot IDs use a dated suffix. A named suffix such as "-mini"
    /// identifies a different product and must have its own rate.
    static func snapshotBase(_ model: String) -> String? {
        for count in [10, 8] where model.utf8.count > count + 1 {
            let suffix = model.suffix(count)
            let prefix = model.dropLast(count)
            guard prefix.last == "-" || prefix.last == "@" else { continue }
            if count == 10 {
                guard suffix[suffix.index(suffix.startIndex, offsetBy: 4)] == "-",
                      suffix[suffix.index(suffix.startIndex, offsetBy: 7)] == "-" else { continue }
            }
            let digits = suffix.utf8.filter { (48...57).contains($0) }
            guard digits.count == 8 else { continue }
            let text = String(decoding: digits, as: UTF8.self)
            let year = Int(text.prefix(4)) ?? 0
            let month = Int(text.dropFirst(4).prefix(2)) ?? 0
            let day = Int(text.suffix(2)) ?? 0
            let leapYear = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
            let monthLengths = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            guard year >= 2000, (1...12).contains(month), (1...monthLengths[month - 1]).contains(day) else { continue }
            return String(prefix.dropLast())
        }
        return nil
    }

}

enum CostCategory: String, CaseIterable, Identifiable, Sendable {
    case input, cacheRead, cacheWrite, output, search
    var id: String { rawValue }
    var label: String {
        switch self {
        case .input: tr("新输入")
        case .cacheRead: tr("缓存读取")
        case .cacheWrite: tr("缓存写入")
        case .output: tr("输出（含思考）")
        case .search: tr("联网搜索")
        }
    }
    func tokens(_ e: UsageEvent) -> Int {
        switch self {
        case .input: e.input
        case .cacheRead: e.cacheRead
        case .cacheWrite: e.cacheWrite
        case .output: e.output
        case .search: 0
        }
    }
}

struct CostPart: Sendable {
    let category: CostCategory
    let amount: Double
}

/// Built once per price book. Normal model IDs need one dictionary lookup.
private struct PriceRuleIndex: Sendable {
    private var exact: [String: PriceRule] = [:]
    private var legacyPrefixes: [(key: String, rule: PriceRule)] = []
    private var containsRules: [(key: String, rule: PriceRule)] = []

    init(_ rules: [PriceRule]) {
        for rule in rules where !rule.key.isEmpty {
            let key = rule.key
            if rule.match == .contains {
                containsRules.append((key, rule))
            } else if exact[key] == nil {
                exact[key] = rule
                // A numeric suffix in a Claude ID can be a new, separately priced release.
                // Only validated dated snapshots may inherit a Claude base rule.
                if rule.vendor == .other && !key.hasPrefix("claude-") { legacyPrefixes.append((key, rule)) }
            }
        }
        legacyPrefixes.sort { $0.key.count > $1.key.count }
    }

    func lookup(_ id: String) -> PriceRule? {
        if !exact.isEmpty {
            if let rule = exact[id] { return rule }
            if id.hasPrefix("gemini") || id.hasPrefix("models/gemini") || id.hasPrefix("google/gemini") {
                if let rule = exact[GooglePricing.pricingID(id)] { return rule }
            } else if let base = PriceRule.snapshotBase(id), let rule = exact[base] {
                return rule
            }
        }
        for (key, rule) in legacyPrefixes where id.hasPrefix(key + "-") || id.hasPrefix(key + "@") { return rule }
        return containsRules.first { id.contains($0.key) }?.rule
    }
}

struct PriceBook: Sendable {
    var usdToCny: Double
    var display: Currency
    private let local: PriceRuleIndex
    private let manual: PriceRuleIndex
    private let official: PriceRuleIndex
    private let onlineIDs: Set<UUID>

    init(rules: [PriceRule], usdToCny: Double, display: Currency, online: [PriceRule] = []) {
        self.usdToCny = usdToCny
        self.display = display
        local = PriceRuleIndex(rules)
        let customized = rules.filter { rule in
            !Pricing.defaults.contains { rule.hasSameTerms(as: $0) }
        }
        manual = PriceRuleIndex(customized)
        let retained = Set(rules.filter { $0.match == .exact }.map(\.key))
        let removed = Set(Pricing.defaults.filter { $0.match == .exact }.map(\.key)).subtracting(retained)
        let accepted = online.filter { rule in
            !removed.contains(rule.key) && !removed.contains(PriceRule.snapshotBase(rule.key) ?? "")
        }
        official = PriceRuleIndex(accepted)
        onlineIDs = Set(accepted.map(\.id))
    }

    /// Historical official comparisons must also retain prices whose local rules were removed.
    init(officialRules: [PriceRule], usdToCny: Double, display: Currency) {
        self.usdToCny = usdToCny
        self.display = display
        local = PriceRuleIndex([])
        manual = PriceRuleIndex([])
        official = PriceRuleIndex(officialRules)
        onlineIDs = Set(officialRules.map(\.id))
    }

    func hasManualRule(for model: String) -> Bool {
        manual.lookup(model.lowercased()) != nil
    }

    func rule(for model: String) -> PriceRule? {
        let id = model.lowercased()
        guard !onlineIDs.isEmpty, let quote = official.lookup(id) else { return local.lookup(id) }
        return manual.lookup(id) ?? quote
    }

    func onlinePriceIsEffective(for model: String) -> Bool {
        rule(for: model).map { onlineIDs.contains($0.id) } ?? false
    }

    private func writeCharge(_ e: UsageEvent, rule: PriceRule, long: Bool, input: Double,
                             upperBound: Bool) -> Double? {
        guard e.cacheWrite > 0 else { return 0 }
        let short = long ? rule.longCacheWrite : rule.cacheWrite
        if rule.vendor == .openai {
            let retention = e.openAIWrites ?? CacheWriteRetention(total: e.cacheWrite)
            let extended = long ? rule.longCacheWrite12h : rule.cacheWrite12h
            guard retention.thirtyMinutes == 0 || short != nil,
                  retention.twelveHours == 0 || extended != nil else { return nil }
            var amount = Double(retention.thirtyMinutes) * (short ?? 0) + Double(retention.twelveHours) * (extended ?? 0)
            if retention.unknown > 0 {
                guard let short, let extended else { return nil }
                amount += Double(retention.unknown) * (upperBound ? max(short, extended) : min(short, extended))
            }
            return amount
        }
        if let rate = short ?? rule.cacheWrite { return Double(e.cacheWrite) * rate }
        if rule.vendor == .anthropic {
            // A 30m/12h OpenAI write has no corresponding Anthropic 5m/1h tier in simulations.
            guard e.openAIWrites == nil else { return nil }
            return Double(e.write5m) * input * 1.25 + Double(e.write1h) * input * 2
        }
        return Double(e.cacheWrite) * input
    }

    // Only the served tier can affect the bill. Older receipts stored an explicit Fast flag.
    // Unknown premium tiers must not silently inherit a standard token price.
    private func servedFactor(_ rule: PriceRule, _ event: UsageEvent) -> Double? {
        guard rule.vendor == event.vendor else { return 1 }
        let speed = event.mode.speed ?? (event.fast ? "fast" : "standard")
        switch (event.vendor, speed) {
        case (.anthropic, "fast"): return 2
        case (.openai, "fast"), (.openai, "priority"):
            if let factor = rule.publishedFastFactor, factor.isFinite, factor >= 1 { return factor }
            switch rule.key {
            case "gpt-5.5": return 2.5
            case "gpt-4.1", "gpt-4.1-mini": return 1.75
            case "gpt-4o": return 1.7
            case "gpt-4o-mini": return 5.0 / 3
            case "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-terra", "gpt-6-luna",
                 "gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra",
                 "gpt-5.6-luna", "gpt-5.4", "gpt-5.4-mini", "gpt-5.2", "gpt-5.1": return 2
            default: return nil
            }
        case (.openai, "ultrafast"):
            if rule.key == "gpt-6-astra" || rule.key == "gpt-6.1-sol" { return 6 }
            guard ["gpt-6.2-astra", "gpt-6.2-sol"].contains(rule.key) else { return nil }
            // End of introductory pricing, 2027-03-01 00:00 Pacific.
            return event.date.timeIntervalSince1970 < 1_803_888_000 ? 3 : 6
        case (.openai, "batch") where rule.key.hasPrefix("gpt-6"): return 0.5
        case (.openai, "batch"), (.openai, "flex"), (.openai, "scale"): return nil
        default: return 1
        }
    }

    private func tokenMultiplier(_ rule: PriceRule, for event: UsageEvent) -> Double {
        var factor = servedFactor(rule, event) ?? 1
        if let discount = rule.offPeakFactor, !Self.isDeepSeekPeak(event.date) { factor *= discount }
        if let change = rule.rateChangeAt, event.date >= change { factor *= rule.rateChangeFactor ?? 1 }
        return factor
    }

    /// Both the ledger and the breakdown use the same rates. Keep token charges
    /// unscaled until summation to preserve rounding in historical totals.
    private struct Charges {
        let input, output, read, write, multiplier, search: Double
        let currency: Currency
    }

    private func charges(_ e: UsageEvent, upperBound: Bool = false) -> Charges? {
        guard let rule = rule(for: e.model), servedFactor(rule, e) != nil else { return nil }
        let long = rule.longThreshold.map { e.promptSize > $0 } ?? false
        let input = long ? rule.longInput ?? rule.input : rule.input
        let output = long ? rule.longOutput ?? rule.output : rule.output
        let read = rule.cacheReadRate(long: long)
        guard e.cacheRead == 0 || read != nil else { return nil }
        guard let write = writeCharge(e, rule: rule, long: long, input: input, upperBound: upperBound) else { return nil }
        let search = searchAmount(e, vendor: rule.vendor)
        return Charges(input: Double(e.input) * input, output: Double(e.output) * output,
                       read: Double(e.cacheRead) * (read ?? 0), write: write,
                       multiplier: tokenMultiplier(rule, for: e), search: search, currency: rule.currency)
    }

    private func searchAmount(_ e: UsageEvent, vendor: Vendor) -> Double {
        // A direct DeepSeek receipt is denominated in CNY, independently of the model price.
        let web = e.deepSeekWeb
        let direct = Double(web?.directCalls ?? 0) * Self.deepSeekSearchRate
        let modelFee = e.date < Self.deepSeekSearchChange ? Double(web?.modelCalls ?? 0) * Self.deepSeekSearchRate : 0
        var search = convert(direct + modelFee, from: .cny)
        if vendor == .anthropic { search += convert(Double(e.searches) * 0.01, from: .usd) }
        return search
    }

    static let deepSeekSearchChange = Date(timeIntervalSince1970: 1_794_974_400)
    static let deepSeekSearchRate = 0.005

    private func amount(_ c: Charges) -> Double {
        let tokens = (c.input + c.output + c.read + c.write) / 1_000_000 * c.multiplier
        return convert(tokens, from: c.currency) + c.search
    }

    func pendingSearchFee(_ e: UsageEvent) -> Bool {
        if let web = e.deepSeekWeb {
            return web.unverified > 0 || (e.date < Self.deepSeekSearchChange && web.modelAttempts > web.modelCalls)
        }
        return e.vendor == .deepseek && e.webCalls > 0
    }

    func costRange(_ e: UsageEvent) -> ClosedRange<Double>? {
        guard !pendingSearchFee(e), let low = charges(e) else { return nil }
        let lower = amount(low)
        if e.vendor == .openai && e.cacheWrite > 0 && (e.openAIWrites?.unknown ?? e.cacheWrite) > 0 {
            guard let high = charges(e, upperBound: true) else { return nil }
            return lower...amount(high)
        }
        return lower...lower
    }

    func cost(_ e: UsageEvent) -> Double? {
        guard let range = costRange(e), range.lowerBound == range.upperBound else { return nil }
        return range.lowerBound
    }

    /// Preserve the exact-only contract of cost() for simulations and price comparisons.
    /// In the ledger, independently priced components remain visible while the rest is pending.
    func charge(_ event: UsageEvent) -> LedgerCharge {
        if let exact = cost(event) { return .complete(exact) }
        let parts = partialComponents(event)
        return parts.isEmpty ? .unknown : .partial(parts.reduce(0) { $0 + $1.amount })
    }

    func knownComponents(_ event: UsageEvent, charge: LedgerCharge) -> [CostPart] {
        switch charge {
        case .unknown: []
        case .complete: components(event) ?? []
        case .partial: partialComponents(event)
        }
    }

    private func partialComponents(_ e: UsageEvent) -> [CostPart] {
        var parts: [CostPart] = []
        let rule = rule(for: e.model)
        if let rule, servedFactor(rule, e) != nil {
            let long = rule.longThreshold.map { e.promptSize > $0 } ?? false
            let multiplier = tokenMultiplier(rule, for: e) / 1_000_000
            let input = long ? rule.longInput ?? rule.input : rule.input
            let output = long ? rule.longOutput ?? rule.output : rule.output
            func append(_ category: CostCategory, tokens: Int, rate: Double?) {
                if tokens > 0, let rate {
                    parts.append(CostPart(category: category,
                        amount: convert(Double(tokens) * rate * multiplier, from: rule.currency)))
                }
            }
            append(.input, tokens: e.input, rate: input)
            append(.output, tokens: e.output, rate: output)
            append(.cacheRead, tokens: e.cacheRead, rate: rule.cacheReadRate(long: long))
            if e.cacheWrite > 0 {
                if rule.vendor == .openai {
                    let retention = e.openAIWrites ?? CacheWriteRetention(total: e.cacheWrite)
                    let short = long ? rule.longCacheWrite : rule.cacheWrite
                    let extended = long ? rule.longCacheWrite12h : rule.cacheWrite12h
                    var knownWrites: Double?
                    for (count, rate) in [(retention.thirtyMinutes, short), (retention.twelveHours, extended),
                                          (retention.unknown, short == extended ? short : nil)] {
                        if count > 0, let rate { knownWrites = (knownWrites ?? 0) + Double(count) * rate }
                    }
                    if let knownWrites {
                        parts.append(CostPart(category: .cacheWrite,
                            amount: convert(knownWrites * multiplier, from: rule.currency)))
                    }
                } else if let raw = writeCharge(e, rule: rule, long: long, input: input, upperBound: false) {
                    parts.append(CostPart(category: .cacheWrite, amount: convert(raw * multiplier, from: rule.currency)))
                }
            }
        }
        let vendor = rule?.vendor ?? e.vendor
        if (e.deepSeekWeb?.directCalls ?? 0) > 0 || (e.deepSeekWeb?.modelCalls ?? 0) > 0 ||
            (vendor == .anthropic && e.searches > 0) {
            parts.append(CostPart(category: .search, amount: searchAmount(e, vendor: vendor)))
        }
        return parts
    }

    /// Cost split by token kind plus web searches, in the display currency (sums to `cost`).
    func breakdown(_ e: UsageEvent) -> [(label: String, amount: Double)]? {
        components(e)?.map { (label: $0.category.label, amount: $0.amount) }
    }

    func components(_ e: UsageEvent) -> [CostPart]? {
        guard !pendingSearchFee(e), let c = charges(e) else { return nil }
        if e.vendor == .openai && e.cacheWrite > 0 && (e.openAIWrites?.unknown ?? e.cacheWrite) > 0,
           charges(e, upperBound: true)?.write != c.write { return nil }
        func part(_ category: CostCategory, _ amount: Double) -> CostPart {
            CostPart(category: category, amount: convert(amount / 1_000_000 * c.multiplier, from: c.currency))
        }
        var parts = [part(.cacheRead, c.read), part(.cacheWrite, c.write), part(.output, c.output), part(.input, c.input)]
        if e.searches > 0 || e.deepSeekWeb?.hasEvidence == true { parts.append(CostPart(category: .search, amount: c.search)) }
        return parts
    }

    /// Which pricing conditions applied, e.g. "闲时 5 折", "快速模式 ×2", "长上下文价".
    func conditions(_ e: UsageEvent) -> [String] {
        guard let r = rule(for: e.model) else { return pendingSearchFee(e) ? [tr("模型未定价"), tr("搜索费用待确认")] : [tr("模型未定价")] }
        var out: [String] = []
        let long = r.longThreshold.map { e.promptSize > $0 } ?? false
        if e.cacheRead > 0 && r.cacheReadRate(long: long) == nil { out.append(tr("未定价：官方未列出此档缓存读取单价")) }
        if r.vendor == .openai && e.cacheWrite > 0 {
            let retention = e.openAIWrites ?? CacheWriteRetention(total: e.cacheWrite)
            if retention.unknown > 0 { out.append(tr("缓存写入时长未知")) }
            let input = long ? r.longInput ?? r.input : r.input
            if writeCharge(e, rule: r, long: long, input: input, upperBound: false) == nil {
                out.append(tr("缓存写入单价不完整"))
            }
        }
        if pendingSearchFee(e) { out.append(tr("搜索费用待确认")) }
        if r.offPeakFactor != nil { out.append(Self.isDeepSeekPeak(e.date) ? tr("高峰价") : tr("闲时 5 折")) }
        if let change = r.rateChangeAt, e.date >= change { out.append(tr("促销结束后标准价")) }
        if let factor = servedFactor(r, e) {
            if factor != 1 { out.append(RequestMode.speedLabel(e.mode.speed ?? "fast") + " ×" + factor.formatted()) }
        } else { out.append(tr("该档位未定价")) }
        if let t = r.longThreshold, e.promptSize > t { out.append(tr("长上下文价（>\(t / 1000)K）")) }
        if e.write1h > 0 && r.vendor == .anthropic && (long ? r.longCacheWrite ?? r.cacheWrite : r.cacheWrite) == nil {
            out.append(tr("1 小时缓存写 ×2"))
        }
        return out
    }

    /// Money the cache saved on this request: cache reads billed at the cache price instead of the input price.
    func savings(_ e: UsageEvent) -> Double {
        guard e.cacheRead > 0, let r = rule(for: e.model), servedFactor(r, e) != nil else { return 0 }
        let long = r.longThreshold.map { e.promptSize > $0 } ?? false
        let pin = long ? (r.longInput ?? r.input) : r.input
        guard let pread = r.cacheReadRate(long: long) else { return 0 }
        var amount = Double(e.cacheRead) * max(0, pin - pread) / 1_000_000
        amount *= tokenMultiplier(r, for: e)
        return convert(amount, from: r.currency)
    }

    func convert(_ amount: Double, from currency: Currency) -> Double {
        if currency == display { return amount }
        return currency == .usd ? amount * usdToCny : amount / max(usdToCny, 0.0001)
    }

    /// DeepSeek peak hours: Mon–Fri 09:00–12:00 and 14:00–18:00 Beijing time. Weekends and China's
    /// statutory holidays are off-peak all day (make-up working weekends stay off-peak).
    static func isDeepSeekPeak(_ date: Date) -> Bool {
        let c = beijing.dateComponents([.year, .month, .day, .weekday, .hour], from: date)
        guard let weekday = c.weekday, (2...6).contains(weekday), let hour = c.hour else { return false }
        if let y = c.year, let m = c.month, let d = c.day, holidays.contains(y * 10_000 + m * 100 + d) { return false }
        return (9..<12).contains(hour) || (14..<18).contains(hour)
    }

    private static let beijing: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }()

    /// Days off published by the State Council (2026 and 2027 schedules), as yyyymmdd.
    /// Later years fall back to the weekday rule until their schedule is added.
    static let holidays: Set<Int> = {
        let ranges: [(Int, Int)] = [
            (20260101, 20260103), (20260215, 20260223), (20260404, 20260406), (20260501, 20260505),
            (20260619, 20260621), (20260925, 20260927), (20261001, 20261007),
            (20270101, 20270103), (20270205, 20270213), (20270403, 20270405), (20270501, 20270505),
            (20270609, 20270609), (20270915, 20270915), (20271001, 20271007),
        ]
        var out = Set<Int>()
        for (a, b) in ranges { for d in a...b where d % 100 >= 1 && d % 100 <= 31 { out.insert(d) } }
        return out
    }()
}

enum Pricing {
    // https://platform.claude.com/docs/en/about-claude/pricing — checked 2026-12-12.
    static let claude52 = ["claude-fable-5-2", "claude-mythos-5-2"].map {
        PriceRule(pattern: $0, vendor: .anthropic, input: 8, output: 40, cacheRead: 0.20)
    }
    static let sonnet55 = PriceRule(pattern: "claude-sonnet-5-5", vendor: .anthropic, input: 2, output: 10, cacheRead: 0.10)

    static func migrateClaude52(_ saved: [PriceRule]) -> [PriceRule] {
        var previous = sonnet55
        previous.cacheRead = 0.20
        var result = saved.map { rule in
            guard rule.hasSameTerms(as: previous) else { return rule }
            var updated = sonnet55
            updated.id = rule.id
            return updated
        }
        let existing = PriceRuleIndex(saved)
        result.insert(contentsOf: claude52.filter { existing.lookup($0.key) == nil },
                      at: saved.firstIndex { $0.vendor == .anthropic } ?? saved.endIndex)
        return result
    }

    /// Haiku 5.5 bills prompts over 100K tokens at $0.50 / $2.50 (cache reads assumed at the same 10%).
    static let haiku55 = PriceRule(pattern: "claude-haiku-5-5", vendor: .anthropic, input: 0.1, output: 0.5, cacheRead: 0.01,
                                   longThreshold: 100_000, longInput: 0.5, longOutput: 2.5, longCacheRead: 0.05,
                                   note: "超过 100K 输入按 $0.50 / $2.50")

    /// Standard text rates, verified 2026-12-12 at developers.openai.com/api/docs/models/gpt-6.3-astra.
    static let astra63 = PriceRule(pattern: "gpt-6.3-astra", vendor: .openai, input: 8, output: 40, cacheRead: 0.40,
                                   cacheWrite: 10, longThreshold: 272_000, longInput: 16, longOutput: 60,
                                   longCacheRead: 0.80, longCacheWrite: 20, cacheWrite12h: 20, longCacheWrite12h: 40,
                                   note: "标准 API 等价，输入超过 272K 时整条请求按长上下文计价")

    // Only migrate untouched factory rows. Identities are stable and explicit
    // wildcard overrides continue to own any new model they already cover.
    static func migrateOpenAIDecember(_ saved: [PriceRule]) -> [PriceRule] {
        var updated = saved.map { old -> PriceRule in
            guard let latest = defaults.first(where: { $0.key == old.key }),
                  latest.vendor == .openai, latest.cacheWrite != nil,
                  latest.key != terra61.key, latest.key != astra63.key else { return old }
            var previous = latest
            previous.cacheWrite = nil
            previous.cacheWrite12h = nil
            previous.longCacheWrite = nil
            previous.longCacheWrite12h = nil
            if old.key == "gpt-5.6-sol" {
                previous.input = 4; previous.output = 20; previous.cacheRead = 0.40
                previous.longInput = 8; previous.longOutput = 30; previous.longCacheRead = 0.80
                previous.note = "官网标注为促销价，至少到 2026-11-21"
            }
            guard previous.hasSameTerms(as: old) else { return old }
            var replacement = latest
            replacement.id = old.id
            return replacement
        }
        let existing = PriceRuleIndex(saved)
        let additions = defaults.filter { ["gpt-6.2-astra", "gpt-6.2-sol"].contains($0.key) && existing.lookup($0.key) == nil }
        let position = updated.firstIndex { $0.key == astra63.key }.map { $0 + 1 }
            ?? updated.firstIndex { $0.vendor == .openai } ?? updated.endIndex
        updated.insert(contentsOf: additions, at: position)
        return updated
    }

    /// Verified 2026-11-14: developers.openai.com/api/docs/models/gpt-6.1-terra.
    static let terra61 = PriceRule(pattern: "gpt-6.1-terra", vendor: .openai, input: 1, output: 5, cacheRead: 0.05,
                                   cacheWrite: 1.25, longThreshold: 272_000, longInput: 2, longOutput: 7.5,
                                   longCacheRead: 0.10, longCacheWrite: 2.5, cacheWrite12h: 2.50, longCacheWrite12h: 5,
                                   note: "标准 API 等价，缓存写入按留存时长计价")

    /// Brings saved price tables up to date with fixes to the defaults the user never changed.
    static func migrate(_ saved: [PriceRule], addMissingTerra: Bool = true) -> [PriceRule] {
        let legacyHaiku = PriceRule(pattern: haiku55.pattern, vendor: .anthropic,
                                    input: 0.1, output: 0.5, cacheRead: 0.01)
        var updated = saved.map { r in
            guard r.hasSameTerms(as: legacyHaiku) else { return r }
            var fixed = haiku55
            fixed.id = r.id
            return fixed
        }
        if addMissingTerra && !updated.contains(where: { $0.pattern == terra61.pattern }) { updated.append(terra61) }
        return updated
    }

    static func migrateRetention(_ saved: [PriceRule]) -> [PriceRule] {
        var previous = terra61
        previous.cacheWrite12h = nil
        previous.longCacheWrite12h = nil
        previous.note = "标准 API 等价；缓存写入按 30 分钟留存估算，未含区域溢价"
        return saved.map { rule in
            guard rule.hasSameTerms(as: previous) else { return rule }
            var updated = terra61
            updated.id = rule.id
            return updated
        }
    }

    /// Preserve explicit and wildcard overrides. Match the factory order for an unedited table.
    static func migrateAstra63(_ saved: [PriceRule]) -> [PriceRule] {
        guard PriceRuleIndex(saved).lookup(astra63.key) == nil else { return saved }
        var updated = saved
        updated.insert(astra63, at: saved.firstIndex { $0.vendor == .openai } ?? saved.endIndex)
        return updated
    }

    private static let legacyDeepSeekFallback = PriceRule(pattern: "deepseek", match: .contains, vendor: .deepseek, currency: .cny,
        input: 2, output: 8, cacheRead: 0.04, cacheWrite: 2, offPeakFactor: 0.5, note: "未列出的 DeepSeek 模型，按 Flash 估算")

    /// Once per upgrade, retain custom schedules and add newly introduced provider/model IDs.
    static func migrateProviders(_ saved: [PriceRule]) -> [PriceRule] {
        var result = saved.filter { !$0.hasSameTerms(as: legacyDeepSeekFallback) }
        let existing = Set(result.map(\.key))
        let additions = defaults.filter { $0.vendor == .google || deepSeekAliasIDs.contains($0.key) }
        result += additions.filter { !existing.contains($0.key) }
        return result
    }

    private static let deepSeekAliasIDs: Set<String> = ["deepseek-v4.1-flash-1017", "deepseek-v4-pro-0813", "deepseek-v4-flash-vision-exp"]

    /// Official list prices (Anthropic, OpenAI developers pricing page, DeepSeek zh-cn pricing page), checked 2026-10-30.
    static let defaults: [PriceRule] = {
        func a(_ id: String, _ i: Double, _ o: Double, _ r: Double) -> PriceRule {
            PriceRule(pattern: id, vendor: .anthropic, input: i, output: o, cacheRead: r)
        }
        func g(_ id: String, _ i: Double, _ r: Double, _ o: Double,
               long: (Double, Double, Double)? = nil, note: String = "") -> PriceRule {
            let retention = id.hasPrefix("gpt-6") || id.hasPrefix("gpt-5.6-")
            return PriceRule(pattern: id, vendor: .openai, input: i, output: o, cacheRead: r,
                      cacheWrite: retention ? i * 1.25 : nil, longThreshold: long == nil ? nil : 272_000,
                      longInput: long?.0, longOutput: long?.2, longCacheRead: long?.1,
                      longCacheWrite: retention ? long.map { $0.0 * 1.25 } : nil,
                      cacheWrite12h: retention ? i * 2.5 : nil,
                      longCacheWrite12h: retention ? long.map { $0.0 * 2.5 } : nil, note: note)
        }
        func d(_ id: String, hit: Double, miss: Double, out: Double, note: String) -> PriceRule {
            PriceRule(pattern: id, vendor: .deepseek, currency: .cny, input: miss, output: out, cacheRead: hit,
                      cacheWrite: miss, offPeakFactor: 0.5, note: note)
        }
        return claude52 + [
            // Anthropic (USD)
            a("claude-fable-5-1", 10, 50, 0.25), a("claude-mythos-5-1", 10, 50, 0.25),
            a("claude-fable-5", 10, 50, 1.0), a("claude-mythos-5", 10, 50, 1.0),
            a("claude-opus-5-5", 4, 20, 0.20), a("claude-opus-5", 5, 25, 0.5),
            a("claude-opus-4-8", 5, 25, 0.5), a("claude-opus-4-7", 5, 25, 0.5), a("claude-opus-4-6", 5, 25, 0.5),
            sonnet55, a("claude-sonnet-5", 2, 10, 0.20), a("claude-sonnet-4-6", 3, 15, 0.3),
            haiku55, a("claude-haiku-4-5", 1, 5, 0.1),
            // OpenAI (USD, Standard tier; >272K prompt uses long-context prices)
            astra63,
            g("gpt-6.2-astra", 8, 0.40, 40, long: (16, 0.80, 60)),
            g("gpt-6.2-sol", 2, 0.10, 10, long: (4, 0.20, 15)),
            g("gpt-6-astra", 10, 1, 50, long: (20, 2, 75)),
            terra61,
            g("gpt-6.1-sol", 2, 0.10, 10, long: (4, 0.20, 15)),
            g("gpt-6-sol", 2, 0.20, 10, long: (4, 0.40, 15)),
            g("gpt-6-luna", 0.10, 0.01, 0.50, long: (0.20, 0.02, 0.75)),
            g("gpt-5.6-sol", 5, 0.50, 30, long: (10, 1, 45)),
            g("gpt-5.6-terra", 2, 0.20, 12, long: (4, 0.40, 18)),
            g("gpt-5.6-luna", 0.20, 0.02, 1.20, long: (0.40, 0.04, 1.80)),
            g("gpt-5.5", 5, 0.50, 30, long: (10, 1, 45)),
            g("gpt-5.4", 2.50, 0.25, 15, long: (5, 0.50, 22.50)),
            g("gpt-5.4-mini", 0.75, 0.075, 4.50), g("gpt-5.4-nano", 0.20, 0.02, 1.25),
            g("gpt-5.3-codex", 1.75, 0.175, 14), g("gpt-5.2", 1.75, 0.175, 14),
            g("gpt-5.1", 1.25, 0.125, 10), g("gpt-5", 1.25, 0.125, 10),
            g("gpt-5-mini", 0.25, 0.025, 2), g("gpt-5-nano", 0.05, 0.005, 0.40),
            g("gpt-4.1", 2, 0.50, 8), g("gpt-4.1-mini", 0.40, 0.10, 1.60),
            g("gpt-4o", 2.50, 1.25, 10), g("gpt-4o-mini", 0.15, 0.075, 0.60),
            g("o3", 2, 0.50, 8), g("o4-mini", 1.10, 0.275, 4.40),
            // DeepSeek (CNY peak prices; off-peak half price)
            d("deepseek-v4-pro", hit: 0.30, miss: 9, out: 27, note: "高峰价；闲时（含周末、法定节假日）5 折"),
            d("deepseek-flash", hit: 0.04, miss: 2, out: 8, note: "高峰价；闲时（含周末、法定节假日）5 折"),
            d("deepseek-v4-flash", hit: 0.04, miss: 2, out: 8, note: "旧别名，按 Flash 计费"),
            d("deepseek-v4.1-flash-1017", hit: 0.04, miss: 2, out: 8, note: "官方列出的 Flash 模型版本"),
            d("deepseek-v4-pro-0813", hit: 0.30, miss: 9, out: 27, note: "官方列出的 Pro 模型版本"),
            d("deepseek-v4-flash-vision-exp", hit: 0.04, miss: 2, out: 8, note: "官方兼容别名，按 Flash 计费"),
            // Family fallbacks for ids not listed above (estimates)
            PriceRule(pattern: "opus", match: .contains, vendor: .anthropic, input: 5, output: 25, cacheRead: 0.5,
                      note: "未列出的 Opus 版本，按同系列估算"),
            PriceRule(pattern: "sonnet", match: .contains, vendor: .anthropic, input: 3, output: 15, cacheRead: 0.3,
                      note: "未列出的 Sonnet 版本，按同系列估算"),
            PriceRule(pattern: "haiku", match: .contains, vendor: .anthropic, input: 1, output: 5, cacheRead: 0.1,
                      note: "未列出的 Haiku 版本，按同系列估算"),
        ] + GooglePricing.rules
    }()

    /// "claude-opus-5-5" -> "Opus 5.5", "gpt-6.1-sol" -> "GPT-6.1 Sol", "deepseek-v4-pro" -> "DeepSeek V4 Pro".
    static func displayName(_ model: String) -> String {
        let m = model.lowercased()
        if m == "unknown" { return tr("未记录模型") }
        if m == "antigravity-unknown" { return tr("未记录模型（Antigravity）") }
        if m == "deepseek-unknown" { return tr("未记录模型（DeepSeek）") }
        if m.contains("gemini") { return GooglePricing.displayName(model) ?? model }
        if m == "codex-auto-review" { return tr("Codex 自动审查") }
        if m.hasPrefix("gpt-") {
            var parts = m.dropFirst(4).split(separator: "-").map(String.init)
            guard !parts.isEmpty else { return model }
            let version = parts.removeFirst()
            return (["GPT-" + version] + parts.filter { Int($0) == nil || $0.count < 6 }.map(\.capitalized)).joined(separator: " ")
        }
        if m.hasPrefix("deepseek") {
            let rest = m.dropFirst("deepseek".count).split(separator: "-").map { $0.count <= 3 ? $0.uppercased() : $0.capitalized }
            return (["DeepSeek"] + rest).joined(separator: " ")
        }
        var parts = m.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        guard let familyIndex = parts.firstIndex(where: { Int($0) == nil }) else { return model }
        let family = parts[familyIndex].prefix(1).uppercased() + parts[familyIndex].dropFirst()
        let version = parts.enumerated()
            .filter { $0.offset != familyIndex && Int($0.element) != nil && $0.element.count <= 2 }
            .map(\.element)
        return version.isEmpty ? family : family + " " + version.joined(separator: ".")
    }
}
