import CoreFoundation
import Foundation

/// State from Google's statusLine callback. None of these gauges are billable events.
/// Queued input is already submitted, so it must never create a confirmation prompt.
struct AntigravitySessionState: Equatable, Codable, Sendable {
    let tasks: Int
    let queued: Int
    let contextPercent: Int?
    let contextSize: Int?
    let effort: String?
    let vendor: Vendor?
    let cycleMode: String?
    let artifacts: Int?
    // This is the CLI's cumulative list-price estimate, inclusive of subagents.
    // It must never be appended as an individual ledger charge.
    let listPriceUSD: Double?
    let subagentUSD: Double?

    init?(_ fields: [String: Any]) {
        func count(_ field: Any?, maximum: Int = 1_000_000_000) -> Int? {
            guard let value = field as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  let result = Int(exactly: value.doubleValue), (0...maximum).contains(result) else { return nil }
            return result
        }
        tasks = count(fields["task_count"]) ?? 0
        queued = count(fields["pending_input_count"]) ?? 0
        let context = fields["context_window"] as? [String: Any]
        let size = count(context?["context_window_size"]).flatMap { $0 > 0 ? $0 : nil }
        contextSize = size
        if size != nil, !(context?["current_usage"] is NSNull),
           let used = context?["used_percentage"] as? NSNumber, CFGetTypeID(used) != CFBooleanGetTypeID(),
           (0...100).contains(used.doubleValue) {
            contextPercent = Int(used.doubleValue.rounded())
        } else { contextPercent = nil }
        let model = fields["model"] as? [String: Any]
        effort = (model?["effort"] as? String).flatMap { ["none", "low", "medium", "high", "xhigh", "max"].contains($0) ? $0 : nil }
        vendor = (model?["id"] as? String).map { Vendor.detect(model: $0) }
        cycleMode = (fields["cycle_mode"] as? String).flatMap { ["accept-edits", "auto", "plan"].contains($0) ? $0 : nil }
        artifacts = count(fields["artifact_count"]).flatMap { $0 > 0 ? $0 : nil }
        func amount(_ raw: Any?) -> Double? {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, number.doubleValue >= 0 else { return nil }
            return number.doubleValue
        }
        let cost = fields["cost"] as? [String: Any]
        let total = amount(cost?["total_usd"])
        listPriceUSD = total
        subagentUSD = total.flatMap { limit in
            amount(cost?["subagent_usd"]).flatMap { $0 <= limit ? $0 : nil }
        }
        if tasks == 0 && queued == 0 && contextPercent == nil && effort == nil && vendor == nil &&
            cycleMode == nil && artifacts == nil && listPriceUSD == nil { return nil }
    }

    var summary: String {
        var parts: [String] = []
        if let effort { parts.append(effort) }
        if let contextPercent { parts.append(tr("上下文 \(contextPercent)%")) }
        if tasks > 0 { parts.append(tr("后台 \(tasks)")) }
        if queued > 0 { parts.append(tr("排队 \(queued)")) }
        if parts.isEmpty, let first = extra.first { return first }
        return parts.joined(separator: " · ")
    }

    private var extra: [String] {
        var lines: [String] = []
        switch cycleMode {
        case "accept-edits": lines.append(tr("自动接受编辑"))
        case "auto": lines.append(tr("自动模式"))
        case "plan": lines.append(tr("计划模式"))
        default: break
        }
        if let artifacts { lines.append(tr("产物 \(artifacts) 项")) }
        if let contextSize { lines.append(tr("上下文窗口 ") + Fmt.tokens(contextSize) + " tok") }
        if let listPriceUSD {
            func usd(_ value: Double) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(2...6))) }
            var cost = tr("CLI 标价估算 ") + usd(listPriceUSD)
            if let subagentUSD, subagentUSD > 0 { cost += tr("（含子代理 ") + usd(subagentUSD) + "）" }
            lines.append(cost)
        }
        return lines
    }

    var detail: String {
        let lines = extra
        return lines.isEmpty ? summary : lines.joined(separator: "\n")
    }
}
