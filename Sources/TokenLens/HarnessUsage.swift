import Foundation

/// Harness's normalized input excludes cache reads. Raw OpenAI-compatible input includes them.
struct HarnessUsage {
    let input: Int
    let output: Int
    let read: Int
    let write: Int
    let thinking: Int

    init?(_ usage: [String: Any]) {
        func count(_ key: String) -> Int? { usage[key] as? Int }
        let reasoning: Int
        if usage["prompt_tokens"] != nil || usage["completion_tokens"] != nil {
            let prompt = count("prompt_tokens")
            let details = usage["prompt_tokens_details"] as? [String: Any]
            let hit = count("prompt_cache_hit_tokens") ?? details?["cached_tokens"] as? Int
            let miss = count("prompt_cache_miss_tokens")
            if let prompt, let hit, (hit < 0 || hit > prompt) { return nil }
            if let prompt, let miss, (miss < 0 || miss > prompt) { return nil }
            read = hit ?? (prompt.flatMap { total in miss.map { total - $0 } }) ?? 0
            if let prompt, let miss, miss != prompt - read { return nil }
            if let prompt { input = miss ?? (prompt - read) } else { input = miss ?? 0 }
            output = count("completion_tokens") ?? 0
            write = 0
            reasoning = (usage["completion_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? Int ?? 0
        } else if let details = usage["input_tokens_details"] as? [String: Any], let prompt = count("input_tokens") {
            let cached = details["cached_tokens"] as? Int ?? 0
            guard prompt >= 0 && (0...prompt).contains(cached) else { return nil }
            input = prompt - cached
            read = cached
            write = 0
            output = count("output_tokens") ?? 0
            reasoning = (usage["output_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? Int ?? 0
        } else {
            input = count("inputTokens") ?? count("input_tokens") ?? 0
            output = count("outputTokens") ?? count("output_tokens") ?? 0
            read = count("cacheReadTokens") ?? count("cache_read_input_tokens") ?? 0
            write = count("cacheWriteTokens") ?? count("cache_creation_input_tokens") ?? 0
            reasoning = count("reasoningTokens") ?? 0
        }
        // Prevent malformed logs from creating negative totals or overflowing downstream sums.
        let counts = [input, output, read, write]
        guard counts.allSatisfy({ (0...Int.max / 4).contains($0) }), counts.contains(where: { $0 > 0 }) else { return nil }
        thinking = min(max(0, reasoning), output)
    }
}
