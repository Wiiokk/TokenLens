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

extension HarnessState {
    static func stepKey(_ data: [String: Any]) -> String? {
        guard let turn = data["turn"] as? Int, let step = data["step"] as? Int else { return nil }
        return "\(turn)#\(step)"
    }

    /// The header applies until the next selection within this physical log. A child can
    /// have a different model and effort from the parent whose project owns its usage.
    mutating func observeMode(type: String, data: [String: Any], date: Date?) {
        let fields: [String: Any]
        switch type {
        case "request/header":
            guard let header = data["header"] as? [String: Any], let config = header["config"] as? [String: Any] else { return }
            fields = config
        case "model/selection", "subagent/descriptor": fields = data
        default: return
        }
        requestMode = .unknown
        modeModel = (fields["agentModel"] ?? fields["model"]) as? String
        if let modeModel, !modeModel.isEmpty { model = modeModel }
        if let source = (fields["agentProvider"] ?? fields["provider"]) as? String { provider = source }
        if let level = RequestMode.level(fields["agentReasoningEffort"] ?? fields["reasoningEffort"] ?? fields["reasoning_effort"]) {
            requestMode.setEffort(level, source: type, at: date)
        }
        requestMode.thinking = RequestMode.toggle(fields["thinking"])
        if let tier = RequestMode.tier(fields["serviceTier"] ?? fields["service_tier"] ?? fields["speed"]) {
            requestMode.requestedSpeed = tier
            requestMode.requestedSpeedSource = type
        }
    }

    func mode(for model: String, data: [String: Any], usage: [String: Any], source: [String: Any]?,
              at date: Date, vendor: Vendor) -> RequestMode {
        var mode = modeModel == model ? requestMode : .unknown
        if let level = RequestMode.level(source?["reasoningEffort"] ?? data["reasoningEffort"] ?? usage["reasoning_effort"]) {
            mode.setEffort(level, source: "assistant/message", at: date)
        }
        mode.readSpeed(usage, source: "usage")
        if mode.speed == nil, let source { mode.readSpeed(source, source: "message.source") }
        if let toggle = RequestMode.toggle(source?["thinking"] ?? usage["thinking"]) {
            mode.thinking = toggle
        } else if vendor == .deepseek, let effort = mode.effort, mode.thinking == nil {
            mode.thinking = ["off", "none"].contains(effort) ? "disabled" : "enabled"
        }
        if let retryStep, retryStep == Self.stepKey(data) { mode.purpose = tr("重试后响应") }
        else if isSubagent { mode.purpose = tr("子代理") }
        return mode
    }

    /// A provider failure is not a local rejection. Only a matching, previously issued
    /// web call can remove a provisional charge, and replaying its result has no effect.
    mutating func observeWeb(type: String, data: [String: Any], into file: inout FileParse) {
        guard !pendingWeb.isEmpty, let step = Self.stepKey(data) else { return }
        if type == "tool/call" {
            guard let call = data["callId"] as? String,
                  ["web_fetch", "web_search"].contains(data["name"] as? String) else { return }
            let key = step + "|" + call
            if pendingWeb[key] != nil { issuedWeb.insert(key) }
            return
        }
        guard let message = data["message"] as? [String: Any], let call = message["toolCallId"] as? String else { return }
        let key = step + "|" + call
        guard issuedWeb.remove(key) != nil, let index = pendingWeb.removeValue(forKey: key),
              file.events.indices.contains(index), var web = file.events[index].event.deepSeekWeb,
              message["isError"] as? Bool == true,
              (data["error"] as? [String: Any])?["code"] as? String == "WEB_BLOCKED_URL",
              web.unverified > 0 else { return }
        web.blocked += 1
        web.unverified -= 1
        file.events[index].event.deepSeekWeb = web
        file.events[index].event.webCalls = max(web.modelCalls, web.modelAttempts, web.unverified)
        file.revision += 1
    }
}
