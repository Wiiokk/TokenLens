import Foundation

/// Standard text API equivalents from https://aistudio.google.com/docs/pricing, checked 2026-12-12.
/// Antigravity account quotas and explicit cache-storage hours are separate from token costs.
enum GooglePricing {
    /// Keep the effort of CLI model IDs in the ledger. Pricing resolves their base SKU separately.
    static func modelID(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = clean.lowercased()
        for prefix in ["models/", "google/"] where key.hasPrefix(prefix) { key.removeFirst(prefix.count) }
        if let separator = key.range(of: " (", options: .backwards), key.hasSuffix(")") {
            let base = key[..<separator.lowerBound].replacingOccurrences(of: " ", with: "-")
            let level = String(key[separator.upperBound..<key.index(before: key.endIndex)])
            if base.hasPrefix("gemini-4-") {
                let cliLevel = level == "extra" ? "xhigh" : level
                return effortModels[base + "-" + cliLevel] == base ? base : clean
            }
            if ["low", "medium", "high", "max", "minimal"].contains(level), knownIDs.contains(base) { return base }
        }
        key = key.replacingOccurrences(of: " ", with: "-")
        return knownIDs.contains(key) || effortModels[key] != nil ? key : clean
    }

    static func pricingID(_ raw: String) -> String {
        let id = modelID(raw)
        return effortModels[id] ?? id
    }

    static func displayName(_ raw: String) -> String? {
        let id = modelID(raw)
        let base = effortModels[id] ?? id
        guard knownIDs.contains(base) else { return nil }
        let name = base.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
        guard base != id else { return name }
        let level = id.dropFirst(base.count + 1)
        return name + " (" + (level == "xhigh" ? "Extra" : level.capitalized) + ")"
    }

    private static let knownIDs = Set(rules.map(\.pattern))

    /// Google's model selector and headless CLI reference identify these efforts (Extra = xhigh).
    /// https://antigravity.google/docs/cli/headless/
    /// An Orchestrator, image model or unrecognized suffix has no inferred text-model price.
    private static let effortModels: [String: String] = {
        var aliases: [String: String] = [:]
        let standard = ["low", "medium", "high"]
        let extended = standard + ["xhigh"]
        let models = ["gemini-4-argon": standard, "gemini-4-carbon": standard,
                      "gemini-4-hydrogen": extended, "gemini-4-neon": extended,
                      "gemini-3.8-flash": standard, "gemini-3.6-flash": ["medium", "high"]]
        for (model, levels) in models {
            for level in levels { aliases[model + "-" + level] = model }
        }
        return aliases
    }()

    static let rules: [PriceRule] = {
        func text(_ id: String, input: Double, output: Double, cached: Double) -> PriceRule {
            PriceRule(pattern: id, vendor: .google, input: input, output: output, cacheRead: cached,
                      note: tr("Gemini 标准文本 API 等价 · 不含缓存存储及工具费用"))
        }
        func flash(_ id: String) -> PriceRule {
            var rule = text(id, input: 0.75, output: 3.75, cached: 0.075)
            rule.rateChangeAt = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 00:00 UTC.
            rule.rateChangeFactor = 2
            rule.note = tr("标准文本 API 等价 · 2027-01-01 起输入、输出与缓存读取按两倍计（UTC 日期界线）")
            return rule
        }
        var pro = text("gemini-3.1-pro-preview", input: 2, output: 12, cached: 0.20)
        pro.longThreshold = 200_000
        pro.longInput = 4
        pro.longOutput = 18
        pro.longCacheRead = 0.40
        return [
            text("gemini-4-carbon", input: 4, output: 20, cached: 0.20),
            text("gemini-4-neon", input: 3, output: 15, cached: 0.15),
            text("gemini-4-hydrogen", input: 1.5, output: 7.5, cached: 0.075),
            text("gemini-4-argon", input: 4, output: 20, cached: 0.20),
            flash("gemini-3.8-flash"), flash("gemini-3.6-flash"),
            text("gemini-3.5-flash-lite", input: 0.30, output: 2.50, cached: 0.03),
            text("gemini-3.1-flash-lite", input: 0.25, output: 1.50, cached: 0.025),
            pro,
            text("gemini-3-flash-preview", input: 0.50, output: 3, cached: 0.05),
            text("gemini-2.5-flash-lite", input: 0.10, output: 0.40, cached: 0.01)
        ]
    }()
}
