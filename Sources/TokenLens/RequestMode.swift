import Foundation

extension UsageEvent {
    /// https://api-docs.deepseek.com/guides/thinking_mode/
    /// Apply the compatibility mapping only for an explicit API field on a known
    /// DeepSeek model. Native Harness selections and generic client settings stay intact.
    mutating func applyDeepSeekCompatibility(_ record: [String: Any], usage: [String: Any]) {
        guard vendor == .deepseek, ["deepseek-flash", "deepseek-v4-pro"].contains(model.lowercased()),
              client != .harness || usage["prompt_tokens"] != nil || usage["input_tokens_details"] != nil else { return }
        let reasoning = record["reasoning"] as? [String: Any]
        let config = record["output_config"] as? [String: Any]
        let raw = usage["reasoning_effort"] ?? record["reasoning_effort"] ?? reasoning?["effort"] ?? config?["effort"]
        guard let requested = RequestMode.level(raw) else { return }
        let mapped: String
        switch requested {
        case "minimal", "low": mapped = "low"
        case "medium", "high", "xhigh": mapped = "high"
        case "max", "ultra": mapped = "max"
        case "none": mapped = "none"
        default: return
        }
        let disabled = RequestMode.toggle(record["thinking"]) == "disabled" || mapped == "none"
        mode.setEffort(disabled ? "none" : mapped, source: tr("DeepSeek API · 请求 ") + requested, at: date)
        mode.thinking = disabled ? "disabled" : "enabled"
    }
}

/// Response evidence travels with the event. A request preference can explain a fallback,
/// but is never a receipt for a faster service tier. Do not store arbitrary configuration.
struct RequestMode: Hashable, Codable, Sendable {
    static let unknown = RequestMode()

    var effort: String?
    var thinking: String?
    var speed: String?
    var requestedSpeed: String?
    var thinkingMs: Int?
    var cacheIssue: String?
    var cacheMissedTokens: Int?
    var unattributedTokens: Int?
    var purpose: String?
    var effortSource: String?
    var effortDate: Date?
    var speedSource: String?
    var requestedSpeedSource: String?
    var collaboration: String?

    var evidence: String? {
        let fields = [effortSource, speedSource, requestedSpeedSource].compactMap { $0 }
        return fields.isEmpty ? nil : fields.joined(separator: " · ")
    }

    var label: String {
        var parts: [String] = []
        if let effort { parts.append(Self.effortLabel(effort)) }
        else if let thinking {
            parts.append(thinking == "disabled" ? tr("关闭思考") : thinking == "adaptive" ? tr("自适应") : tr("思考"))
        }
        if let speed { parts.append(Self.speedLabel(speed)) }
        else if let requestedSpeed { parts.append(tr("请求 ") + Self.speedLabel(requestedSpeed)) }
        return parts.isEmpty ? tr("未记录") : parts.joined(separator: " · ")
    }

    static func effortLabel(_ value: String) -> String {
        switch value {
        case "xhigh": "XHigh"
        case "none", "off": tr("关闭思考")
        case "mixed": tr("多档")
        case "unknown": tr("未记录")
        default: value.capitalized
        }
    }

    static func speedLabel(_ value: String) -> String {
        switch value {
        case "default", "standard", "normal": tr("标准")
        case "priority": "Priority"
        case "ultrafast": "UltraFast"
        default: value.capitalized
        }
    }

    static func level(_ raw: Any?) -> String? {
        guard let value = (raw as? String)?.lowercased() else { return nil }
        switch value {
        case "extra", "extra_high", "extra-high": return "xhigh"
        case "none", "off", "minimal", "low", "medium", "high", "xhigh", "max", "ultra": return value
        default: return nil
        }
    }

    static func tier(_ raw: Any?) -> String? {
        guard let value = (raw as? String)?.lowercased() else { return nil }
        switch value {
        case "priority", "fast", "ultrafast", "standard", "default", "normal", "flex", "batch", "scale": return value
        default: return nil
        }
    }

    static func toggle(_ raw: Any?) -> String? {
        let value = ((raw as? [String: Any])?["type"] ?? raw) as? String
        guard let value, ["enabled", "disabled", "adaptive"].contains(value) else { return nil }
        return value
    }

    mutating func setEffort(_ value: String, source: String, at date: Date?) {
        effort = value
        effortSource = source
        effortDate = date
    }

    mutating func readSpeed(_ fields: [String: Any], source: String) {
        for key in ["speed", "service_tier", "serviceTier"] {
            if let value = Self.tier(fields[key]) {
                speed = value
                speedSource = source + "." + key
                return
            }
        }
    }

    /// A provider may report a larger total than the known components. Keep that
    /// discrepancy separate, since neither its price nor its token category is known.
    mutating func reconcile(_ usage: [String: Any], accounted: Int) {
        guard let total = (usage["total_tokens"] ?? usage["totalTokens"]) as? Int,
              (0...Int(Int32.max)).contains(total) else { return }
        unattributedTokens = (0..<total).contains(accounted) ? total - accounted : nil
    }

    static func codex(_ record: [String: Any], usage: [String: Any], at date: Date,
                      turn: ExecutionTurnRecord?) -> Self {
        var result = Self()
        let reasoning = record["reasoning"] as? [String: Any]
        if let level = level(record["reasoning_effort"] ?? record["effort"] ?? reasoning?["effort"] ?? usage["reasoning_effort"]) {
            result.setEffort(level, source: tr("请求回执"), at: date)
        } else if let turn, let level = level(turn.effort) {
            result.setEffort(level, source: "turn_context", at: turn.effortDate)
        }
        result.collaboration = turn?.collaboration
        result.requestedSpeed = tier(record["requested_service_tier"]) ?? turn?.requestedSpeed
        if result.requestedSpeed != nil {
            result.requestedSpeedSource = record["requested_service_tier"] != nil ? "requested_service_tier" : "turn_context.service_tier"
        }
        result.readSpeed(usage, source: "usage")
        if result.speed == nil { result.readSpeed(record, source: "record") }
        return result
    }

    /// Multiple content blocks can repeat the same cumulative diagnostics.
    mutating func absorbClaude(_ row: [String: Any], message: [String: Any], usage: [String: Any], at date: Date) {
        let perTurn = Self.level(row["perTurnEffort"])
        if let value = perTurn ?? Self.level(row["effort"]), effort == nil || (perTurn != nil && effortSource != "perTurnEffort") {
            setEffort(value, source: perTurn != nil ? "perTurnEffort" : "effort", at: date)
        }
        if speedSource != "usage.speed" { readSpeed(usage, source: "usage") }
        if let ms = row["thinkingDurationMs"] as? Int, (0...Int(Int32.max)).contains(ms) {
            thinkingMs = max(thinkingMs ?? 0, ms)
        }
        if let toggle = Self.toggle(message["thinking"]) { thinking = toggle }
        guard let diagnostics = message["diagnostics"] as? [String: Any],
              let miss = diagnostics["cache_miss_reason"] as? [String: Any] else { return }
        let reason = miss["type"] as? String ?? ""
        switch reason {
        case "previous_message_not_found", "messages_changed", "tools_changed", "model_changed": cacheIssue = reason
        case "system_changed", "system_prompt_changed": cacheIssue = "system_changed"
        default: cacheIssue = cacheIssue ?? "unknown"
        }
        if let count = miss["cache_missed_input_tokens"] as? Int, (0...Int(Int32.max)).contains(count) {
            cacheMissedTokens = max(cacheMissedTokens ?? 0, count)
        }
    }
}
