import Foundation

/// OpenAI counts cache writes inside input. An aggregate without a consistent split
/// carries no evidence about its retention period, including on older Codex versions.
struct CacheWriteRetention: Codable, Sendable, Equatable {
    var total: Int
    var thirtyMinutes = 0
    var twelveHours = 0
    var unknown: Int { total - thirtyMinutes - twelveHours }

    init(usage: [String: Any], capacity: Int) {
        let details = usage["input_tokens_details"] as? [String: Any]
        let split = (details?["cache_write_tokens_details"] ?? usage["cache_write_tokens_details"]) as? [String: Any]
        let short = split?["ttl_30m_tokens"] as? Int
        let long = split?["ttl_12h_tokens"] as? Int
        let valid = short.map { (0...capacity).contains($0) } == true &&
            long.map { $0 >= 0 && $0 <= capacity - (short ?? 0) } == true
        let declared = (details?["cache_write_tokens"] ?? usage["cache_write_input_tokens"]) as? Int
        let sum = valid ? (short ?? 0) + (long ?? 0) : 0
        total = min(capacity, max(0, declared ?? sum))
        if valid && sum == (declared ?? sum) {
            thirtyMinutes = short ?? 0
            twelveHours = long ?? 0
        }
    }

    init(total: Int, thirtyMinutes: Int = 0, twelveHours: Int = 0) {
        self.total = total
        self.thirtyMinutes = thirtyMinutes
        self.twelveHours = twelveHours
    }
}

/// Distinguish provider-reported successful model calls, auxiliary model dispatches,
/// user-linked successful direct HTTP receipts, and generic tool invocations.
struct DeepSeekWebUsage: Codable, Sendable, Equatable {
    var modelSearches = 0
    var modelFetches = 0
    var modelAttempts = 0
    var directSearches = 0
    var directFetches = 0
    var unverified = 0
    var blocked = 0
    var modelCalls: Int { modelSearches + modelFetches }
    var directCalls: Int { directSearches + directFetches }
    var hasEvidence: Bool { modelCalls + modelAttempts + directCalls + unverified + blocked > 0 }

    init() {}

    init(usage: [String: Any]) {
        let tools = usage["server_tool_use"] as? [String: Any]
        func count(_ key: String) -> Int { min(Int(Int32.max), max(0, tools?[key] as? Int ?? 0)) }
        modelSearches = max(count("tool_search"), count("web_search_requests")) + count("tool_image_search")
        modelFetches = max(count("tool_fetch"), count("web_fetch_requests"))
    }
}
