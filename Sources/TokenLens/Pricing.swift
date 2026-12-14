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
    /// Multiplier outside peak hours (DeepSeek: 0.5). Listed prices are peak prices.
    var offPeakFactor: Double? = nil
    var note: String = ""

    func matches(_ model: String) -> Bool {
        switch match {
        case .exact: model == pattern || model.hasPrefix(pattern + "-") || model.hasPrefix(pattern + "@")
        case .contains: model.contains(pattern)
        }
    }
}

struct PriceBook: Sendable {
    var rules: [PriceRule]
    var usdToCny: Double
    var display: Currency

    func rule(for model: String) -> PriceRule? {
        let id = model.lowercased()
        let exact = rules.filter { $0.match == .exact && $0.matches(id) }
            .max { $0.pattern.count < $1.pattern.count }
        return exact ?? rules.first { $0.match == .contains && $0.matches(id) }
    }

    /// Cost in the display currency, or nil when no rule covers the model.
    func cost(_ e: UsageEvent) -> Double? {
        guard let r = rule(for: e.model) else { return nil }
        let long = r.longThreshold.map { e.promptSize > $0 } ?? false
        let pin = long ? (r.longInput ?? r.input) : r.input
        let pout = long ? (r.longOutput ?? r.output) : r.output
        let pread = long ? (r.longCacheRead ?? r.cacheRead) : r.cacheRead

        var amount = Double(e.input) * pin + Double(e.output) * pout + Double(e.cacheRead) * pread
        if let w = r.cacheWrite {
            amount += Double(e.cacheWrite) * w
        } else if r.vendor == .anthropic {
            amount += Double(e.write5m) * pin * 1.25 + Double(e.write1h) * pin * 2
        } else {
            amount += Double(e.cacheWrite) * pin
        }
        amount /= 1_000_000
        if e.fast { amount *= 2 }
        if let f = r.offPeakFactor, !Self.isDeepSeekPeak(e.date) { amount *= f }
        return convert(amount, from: r.currency)
    }

    /// Money the cache saved on this request: cache reads billed at the cache price instead of the input price.
    func savings(_ e: UsageEvent) -> Double {
        guard e.cacheRead > 0, let r = rule(for: e.model) else { return 0 }
        let long = r.longThreshold.map { e.promptSize > $0 } ?? false
        let pin = long ? (r.longInput ?? r.input) : r.input
        let pread = long ? (r.longCacheRead ?? r.cacheRead) : r.cacheRead
        var amount = Double(e.cacheRead) * max(0, pin - pread) / 1_000_000
        if e.fast { amount *= 2 }
        if let f = r.offPeakFactor, !Self.isDeepSeekPeak(e.date) { amount *= f }
        return convert(amount, from: r.currency)
    }

    func convert(_ amount: Double, from currency: Currency) -> Double {
        if currency == display { return amount }
        return currency == .usd ? amount * usdToCny : amount / max(usdToCny, 0.0001)
    }

    /// DeepSeek peak hours: Mon–Fri 09:00–12:00 and 14:00–18:00 Beijing time (holidays not modelled).
    static func isDeepSeekPeak(_ date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let weekday = cal.component(.weekday, from: date)
        guard (2...6).contains(weekday) else { return false }
        let hour = cal.component(.hour, from: date)
        return (9..<12).contains(hour) || (14..<18).contains(hour)
    }
}

enum Pricing {
    /// Official list prices (Anthropic, OpenAI developers pricing page, DeepSeek zh-cn pricing page), checked 2026-10-26.
    static let defaults: [PriceRule] = {
        func a(_ id: String, _ i: Double, _ o: Double, _ r: Double) -> PriceRule {
            PriceRule(pattern: id, vendor: .anthropic, input: i, output: o, cacheRead: r)
        }
        func g(_ id: String, _ i: Double, _ r: Double, _ o: Double,
               long: (Double, Double, Double)? = nil, note: String = "") -> PriceRule {
            PriceRule(pattern: id, vendor: .openai, input: i, output: o, cacheRead: r,
                      longThreshold: long == nil ? nil : 272_000,
                      longInput: long?.0, longOutput: long?.2, longCacheRead: long?.1, note: note)
        }
        func d(_ id: String, hit: Double, miss: Double, out: Double, note: String) -> PriceRule {
            PriceRule(pattern: id, vendor: .deepseek, currency: .cny, input: miss, output: out, cacheRead: hit,
                      cacheWrite: miss, offPeakFactor: 0.5, note: note)
        }
        return [
            // Anthropic (USD)
            a("claude-fable-5-1", 10, 50, 0.25), a("claude-mythos-5-1", 10, 50, 0.25),
            a("claude-fable-5", 10, 50, 1.0), a("claude-mythos-5", 10, 50, 1.0),
            a("claude-opus-5-5", 4, 20, 0.20), a("claude-opus-5", 5, 25, 0.5),
            a("claude-opus-4-8", 5, 25, 0.5), a("claude-opus-4-7", 5, 25, 0.5), a("claude-opus-4-6", 5, 25, 0.5),
            a("claude-sonnet-5-5", 2, 10, 0.20), a("claude-sonnet-5", 2, 10, 0.20), a("claude-sonnet-4-6", 3, 15, 0.3),
            a("claude-haiku-5-5", 0.1, 0.5, 0.01), a("claude-haiku-4-5", 1, 5, 0.1),
            // OpenAI (USD, Standard tier; >272K prompt uses long-context prices)
            g("gpt-6-astra", 10, 1, 50, long: (20, 2, 75)),
            g("gpt-6.1-sol", 2, 0.10, 10, long: (4, 0.20, 15)),
            g("gpt-6-sol", 2, 0.20, 10, long: (4, 0.40, 15)),
            g("gpt-6-luna", 0.10, 0.01, 0.50, long: (0.20, 0.02, 0.75)),
            g("gpt-5.6-sol", 4, 0.40, 20, long: (8, 0.80, 30), note: "官网标注为促销价，至少到 2026-11-21"),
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
            d("deepseek-v4-pro", hit: 0.30, miss: 9, out: 27, note: "高峰价；闲时 5 折"),
            d("deepseek-flash", hit: 0.04, miss: 2, out: 8, note: "高峰价；闲时 5 折"),
            d("deepseek-v4-flash", hit: 0.04, miss: 2, out: 8, note: "旧别名，按 Flash 计费"),
            // Family fallbacks for ids not listed above (estimates)
            PriceRule(pattern: "opus", match: .contains, vendor: .anthropic, input: 5, output: 25, cacheRead: 0.5,
                      note: "未列出的 Opus 版本，按同系列估算"),
            PriceRule(pattern: "sonnet", match: .contains, vendor: .anthropic, input: 3, output: 15, cacheRead: 0.3,
                      note: "未列出的 Sonnet 版本，按同系列估算"),
            PriceRule(pattern: "haiku", match: .contains, vendor: .anthropic, input: 1, output: 5, cacheRead: 0.1,
                      note: "未列出的 Haiku 版本，按同系列估算"),
            PriceRule(pattern: "deepseek", match: .contains, vendor: .deepseek, currency: .cny,
                      input: 2, output: 8, cacheRead: 0.04, cacheWrite: 2, offPeakFactor: 0.5,
                      note: "未列出的 DeepSeek 模型，按 Flash 估算"),
        ]
    }()

    /// "claude-opus-5-5" -> "Opus 5.5", "gpt-6.1-sol" -> "GPT-6.1 Sol", "deepseek-v4-pro" -> "DeepSeek V4 Pro".
    static func displayName(_ model: String) -> String {
        let m = model.lowercased()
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
