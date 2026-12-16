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
        case .all: tr("全部来源")
        case .vendor(let value): value.label
        case .antigravity: "Antigravity"
        }
    }
}

/// Spending credits reported for a quota bucket. Reset cards are a separate
/// account-level inventory and never change this balance locally.
struct CodexCreditBalance: Equatable, Sendable, Codable {
    let hasCredits: Bool
    let unlimited: Bool
    let balance: Decimal?

    static func parse(_ fields: [String: Any]?) -> Self? {
        guard let fields, let hasCredits = jsonFlag(fields["has_credits"] ?? fields["hasCredits"]),
              let unlimited = jsonFlag(fields["unlimited"]) else { return nil }
        let balance = (fields["balance"] as? String).flatMap { text -> Decimal? in
            // Decimal(string:) alone accepts numeric prefixes of malformed text.
            guard text.utf8.count <= 64, text.wholeMatch(of: #/[0-9]+(?:\.[0-9]+)?/#) != nil,
                  text.filter(\.isNumber).drop(while: { $0 == "0" }).count <= 38 else { return nil }
            return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        }
        return Self(hasCredits: hasCredits, unlimited: unlimited, balance: balance)
    }

    static func jsonFlag(_ raw: Any?) -> Bool? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
}

/// Server-reported limits preserved as one atomic snapshot. `primary` is NOT always five hours:
/// Pro can report its weekly limit there, with no secondary limit at all.
struct CodexQuota: Equatable, Sendable, Codable {
    enum Pool: String, Codable, Sendable { case codex, chatgpt, shared }

    struct Window: Equatable, Identifiable, Sendable, Codable {
        let id: String
        let usedPercent: Double
        let minutes: Int?
        let resetsAt: Date?

        var fraction: Double { usedPercent / 100 }
        var remainingPercent: Double { max(0, 100 - usedPercent) }
        var label: String {
            guard let minutes else { return id == "primary" ? tr("主额度") : tr("附加额度") }
            if minutes == 10080 { return tr("每周额度") }
            if minutes % 1440 == 0 { return tr("\(minutes / 1440) 天窗口") }
            if minutes % 60 == 0 { return tr("\(minutes / 60) 小时窗口") }
            return tr("\(minutes) 分钟窗口")
        }
        /// Concurrent writers can return the same reset with a one-second discrepancy.
        /// Compare to a fixed anchor so adjacent timestamps never chain across distinct cycles.
        static func sameReset(_ date: Date?, _ anchor: Date?) -> Bool {
            guard let date, let anchor else { return false }
            return abs(date.timeIntervalSince(anchor)) <= 2
        }

        /// Some log writers project the weekly reset from a countdown. Only an
        /// account reading can anchor that jitter, while both windows are active.
        static func matchesWeeklyAccountReset(_ local: Date?, _ official: Date?, at observed: Date) -> Bool {
            guard let local, let official, abs(local.timeIntervalSince(official)) <= 90 else { return false }
            return observed < min(local, official)
                && observed >= max(local, official).addingTimeInterval(-7 * 86_400)
        }

        /// A late session can still be writing the previous week after an early
        /// reset. Compare deadlines only within one account, pool and window.
        /// Small countdown discrepancies and future cycles are not evidence.
        static func isOlderWeek(_ candidate: Date?, than active: Date?, at observed: Date) -> Bool {
            guard let candidate, let active else { return false }
            return active.timeIntervalSince(candidate) > 90 && active > observed &&
                active.timeIntervalSince(observed) <= 7 * 86_400 + 2
        }

        func expired(at now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }
    }

    let observedAt: Date
    let planType: String?
    let windows: [Window]
    var credits: CodexCreditBalance? = nil
    var accountKey: String? = nil
    // Older v2 entries only stored general Codex snapshots.
    private(set) var limitID: String? = nil
    var poolID: String { limitID ?? Pool.codex.rawValue }
    var pool: Pool? { Pool(rawValue: poolID) }

    static func supportsCodexWork(_ id: String?) -> Bool { id == "codex" || id == "shared" }
    var supportsCodexWork: Bool { Self.supportsCodexWork(poolID) }

    func isOlderWeek(than other: Self) -> Bool {
        guard supportsCodexWork, other.poolID == poolID, let accountKey, accountKey == other.accountKey,
              let local = windows.first(where: { $0.minutes == 10_080 }),
              let active = other.windows.first(where: { $0.id == local.id && $0.minutes == 10_080 }) else { return false }
        return Window.isOlderWeek(local.resetsAt, than: active.resetsAt, at: max(observedAt, other.observedAt))
    }

    /// Caller selected this account and pool. Keep the log's measured usage and
    /// timestamp, with the account's fixed reset as the identity of the weekly fit.
    func anchoredWeeklyWindow(_ window: Window, accountSnapshot: Self?) -> Window {
        guard supportsCodexWork, window.minutes == 10_080, let accountKey, let accountSnapshot,
              accountSnapshot.pool == pool, accountSnapshot.accountKey == accountKey,
              accountSnapshot.observedAt <= observedAt,
              let official = accountSnapshot.windows.first(where: { $0.id == window.id && $0.minutes == window.minutes }),
              Window.matchesWeeklyAccountReset(window.resetsAt, official.resetsAt, at: observedAt),
              Window.matchesWeeklyAccountReset(window.resetsAt, official.resetsAt, at: accountSnapshot.observedAt) else { return window }
        return Window(id: window.id, usedPercent: window.usedPercent, minutes: window.minutes, resetsAt: official.resetsAt)
    }

    var planLabel: String {
        guard let planType, !planType.isEmpty else { return tr("套餐未识别") }
        return planType.replacingOccurrences(of: "_", with: " ").capitalized
    }
    func stale(at now: Date) -> Bool { now.timeIntervalSince(observedAt) > 15 * 60 }

    /// Only an explicit ChatGPT pool can populate chat usage. Legacy logs omitted the Codex ID.
    static func parse(_ object: [String: Any], at date: Date, for pool: Pool = .codex) -> CodexQuota? {
        guard let value = parseReported(object, at: date), value.pool == pool else { return nil }
        return value
    }

    static func parseReported(_ object: [String: Any], at date: Date) -> CodexQuota? {
        let id: String
        if let raw = object["limit_id"] {
            guard let value = raw as? String, !value.isEmpty, value.utf8.count <= 256,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
            id = value
        } else { id = Pool.codex.rawValue }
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
                          credits: CodexCreditBalance.parse(object["credits"] as? [String: Any]), accountKey: account, limitID: id)
    }

    static func latest(_ samples: [CodexQuota]) -> CodexQuota? {
        samples.max { ($0.observedAt, $0.accountKey ?? "", $0.poolID) < ($1.observedAt, $1.accountKey ?? "", $1.poolID) }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    /// Includes values as well as time, so quota-only writes invalidate the UI cache.
    var fingerprint: String {
        let creditKey = credits.map { "\($0.hasCredits):\($0.unlimited):\($0.balance?.description ?? "?")|" } ?? ""
        return "\(creditKey)\(poolID)|\(accountKey ?? "")|\(observedAt.timeIntervalSince1970)|\(planType ?? "")|" + windows.map {
            "\($0.id):\($0.usedPercent):\($0.minutes ?? 0):\($0.resetsAt?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
    }
}
