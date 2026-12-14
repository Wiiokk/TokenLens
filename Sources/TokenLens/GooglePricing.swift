import Foundation

/// Standard text API equivalents from https://aistudio.google.com/docs/pricing, checked 2026-12-04.
/// Antigravity account quotas and explicit cache-storage hours are separate from token costs.
enum GooglePricing {
    /// Accept exact API IDs and verified display names; only the effort suffix is removable.
    static func modelID(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = clean.lowercased()
        for prefix in ["models/", "google/"] where key.hasPrefix(prefix) { key.removeFirst(prefix.count) }
        for suffix in [" (low)", " (medium)", " (high)", " (max)", " (minimal)"] where key.hasSuffix(suffix) {
            key.removeLast(suffix.count)
        }
        key = key.replacingOccurrences(of: " ", with: "-")
        return knownIDs.contains(key) ? key : clean
    }

    static func displayName(_ raw: String) -> String? {
        let id = modelID(raw)
        guard knownIDs.contains(id) else { return nil }
        return id.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }

    private static let knownIDs = Set(rules.map(\.pattern))

    static let rules: [PriceRule] = {
        func text(_ id: String, input: Double, output: Double, cached: Double) -> PriceRule {
            PriceRule(pattern: id, vendor: .google, input: input, output: output, cacheRead: cached,
                      note: "Gemini 标准文本 API 等价 · 不含缓存存储及工具费用")
        }
        func flash(_ id: String) -> PriceRule {
            var rule = text(id, input: 0.75, output: 3.75, cached: 0.075)
            rule.rateChangeAt = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 00:00 UTC.
            rule.rateChangeFactor = 2
            rule.note = "标准文本 API 等价 · 2027-01-01 起输入、输出与缓存读取按两倍计（UTC 日期界线）"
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
