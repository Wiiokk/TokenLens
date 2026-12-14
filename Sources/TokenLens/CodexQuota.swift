import Foundation
import CoreFoundation

/// A preference, not a data source: switching it never disables background scanning.
enum HomeProvider: String, CaseIterable, Identifiable, Sendable {
    case chatgpt, claude, antigravity, deepseek
    var id: String { rawValue }
    var scope: UsageScope {
        switch self {
        case .chatgpt: .vendor(.openai)
        case .claude: .vendor(.anthropic)
        case .deepseek: .vendor(.deepseek)
        case .antigravity: .antigravity
        }
    }
    var label: String { scope.label }
    var vendor: Vendor? { scope.vendor }
}

enum UsageScope: Hashable, Sendable {
    case all, vendor(Vendor), antigravity

    var vendor: Vendor? {
        if case let .vendor(value) = self { value } else { nil }
    }
    var client: Client? { self == .antigravity ? .antigravity : nil }
    var label: String {
        switch self {
        case .all: "全部来源"
        case .vendor(let value): value.label
        case .antigravity: "Antigravity"
        }
    }
}

/// Server-reported limits preserved as one atomic snapshot. `primary` is NOT always five hours:
/// Pro can report its weekly limit there, with no secondary limit at all.
struct CodexQuota: Equatable, Sendable, Codable {
    enum Pool: String, Codable, Sendable { case codex, chatgpt }

    struct Window: Equatable, Identifiable, Sendable, Codable {
        let id: String
        let usedPercent: Double
        let minutes: Int?
        let resetsAt: Date?

        var fraction: Double { usedPercent / 100 }
        var remainingPercent: Double { max(0, 100 - usedPercent) }
        var label: String {
            guard let minutes else { return id == "primary" ? "主额度" : "附加额度" }
            if minutes == 10080 { return "每周额度" }
            if minutes % 1440 == 0 { return "\(minutes / 1440) 天窗口" }
            if minutes % 60 == 0 { return "\(minutes / 60) 小时窗口" }
            return "\(minutes) 分钟窗口"
        }
        func expired(at now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }
    }

    let observedAt: Date
    let planType: String?
    let windows: [Window]
    var accountKey: String? = nil
    // Older v2 entries only stored general Codex snapshots.
    private(set) var limitID: Pool? = nil
    var pool: Pool { limitID ?? .codex }

    var planLabel: String {
        guard let planType, !planType.isEmpty else { return "套餐未识别" }
        return planType.replacingOccurrences(of: "_", with: " ").capitalized
    }
    func stale(at now: Date) -> Bool { now.timeIntervalSince(observedAt) > 15 * 60 }

    /// Only an explicit ChatGPT pool can populate chat usage. Legacy logs omitted the Codex ID.
    static func parse(_ object: [String: Any], at date: Date, for pool: Pool = .codex) -> CodexQuota? {
        if let id = object["limit_id"] {
            guard id as? String == pool.rawValue else { return nil }
        } else if pool != .codex { return nil }
        let windows = ["primary", "secondary"].compactMap { key -> Window? in
            guard let raw = object[key] as? [String: Any],
                  let percent = number(raw["used_percent"]), (0...100).contains(percent) else { return nil }
            let duration = number(raw["window_minutes"]).flatMap {
                $0 > 0 && $0 <= 525600 && $0.rounded() == $0 ? Int($0) : nil
            }
            let reset = number(raw["resets_at"]).flatMap {
                $0 > 0 && $0 < 253402300800 ? Date(timeIntervalSince1970: $0) : nil
            }
            return Window(id: key, usedPercent: percent, minutes: duration, resetsAt: reset)
        }
        // A valid empty snapshot replaces older windows; absence does not mean 0% or unlimited.
        guard object.keys.contains("primary") || object.keys.contains("secondary") else { return nil }
        let account = (object["account_id"] as? String).flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : LedgerIndex.key($0)
        }
        return CodexQuota(observedAt: date, planType: object["plan_type"] as? String, windows: windows,
                          accountKey: account, limitID: pool)
    }

    static func latest(_ samples: [CodexQuota]) -> CodexQuota? {
        samples.max { $0.observedAt < $1.observedAt }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    /// Includes values as well as time, so quota-only writes invalidate the UI cache.
    var fingerprint: String {
        "\(pool.rawValue)|\(accountKey ?? "")|\(observedAt.timeIntervalSince1970)|\(planType ?? "")|" + windows.map {
            "\($0.id):\($0.usedPercent):\($0.minutes ?? 0):\($0.resetsAt?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
    }
}
