import CoreFoundation
import Darwin
import Foundation

/// Account quota is an observation from the signed-in CLI. Its counters never enter the usage ledger.
struct AntigravityQuota: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable { case statusLine, usageCommand }

    struct Bucket: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let fraction: Double?
        let amount: Double?
        let reset: Date?
        let disabled: Bool
        var group: String? = nil
        var window: String? = nil
        var name: String? = nil

        var label: String {
            let family: String? = switch group?.lowercased() {
            case "gemini models": "Gemini"
            case "claude and gpt models": "Claude / GPT"
            default: group ?? (id.hasPrefix("gemini-") ? "Gemini" : id.hasPrefix("3p-") ? "Claude / GPT" : nil)
            }
            let period: String? = switch window ?? id.split(separator: "-").last.map(String.init) {
            case "weekly": tr("每周")
            case "5h": tr("5 小时")
            default: name ?? window
            }
            return [family, period ?? id].compactMap { $0 }.joined(separator: " · ")
        }

        var readout: String {
            if disabled { return tr("已停用") }
            if let fraction { return tr("剩余 ") + Fmt.quotaPercentage(fraction) }
            if let amount { return tr("剩余额度 ") + amount.formatted() }
            return tr("暂无读数")
        }

        func isExpired(at now: Date) -> Bool { reset.map { $0 <= now } ?? false }
    }

    let observed: Date
    let buckets: [Bucket]
    // Snapshots written before direct queries were introduced always came from the status line.
    var source: Source? = nil
    // The usage command currently omits identity. Never borrow a prior status-line login.
    var accountKey: String? = nil
    var tier: String? = nil
    var sourceLabel: String { source == .usageCommand ? tr("CLI 账户查询") : tr("CLI 状态栏快照") }
    func isStale(at now: Date) -> Bool { !(0..<3600).contains(now.timeIntervalSince(observed)) }

    private static func account(_ raw: Any?) -> String? {
        guard let value = raw as? String else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.utf8.count <= 320, normalized.split(separator: "@").count == 2,
              normalized.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        return LedgerIndex.key("antigravity|" + normalized)
    }

    private static func plan(_ raw: Any?) -> String? {
        guard let name = raw as? String, !name.isEmpty, name.count <= 48,
              name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _+-().")).contains($0) })
        else { return nil }
        return name
    }

    static func file(root: String) -> URL {
        let products = AntigravityFiles.products(root)
        let product = products.first { $0.url.lastPathComponent == "antigravity-cli" } ?? products[0]
        return product.url.appending(path: "tokenlens-usage/quota.json")
    }

    struct Invalidation: Codable, Equatable {
        let date: Date
        let reason: AntigravityQuotaError
    }
    enum Cached {
        case observation(AntigravityQuota), invalid(Invalidation)
    }

    static func cached(root: String) -> Cached? {
        guard let data = try? Data(contentsOf: file(root: root)) else { return nil }
        let decoder = JSONDecoder()
        if let quota = try? decoder.decode(Self.self, from: data) { return .observation(quota) }
        return (try? decoder.decode(Invalidation.self, from: data)).map(Cached.invalid)
    }

    static func load(root: String) -> Self? {
        if case let .observation(quota) = cached(root: root) { return quota }
        return nil
    }

    static func parse(_ data: Data, at now: Date) throws -> Self? {
        guard let status = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              status["product"] as? String == "antigravity" || (status["product"] == nil && status["quota"] != nil) else {
            throw CocoaError(.coderReadCorrupt)
        }
        guard let raw = status["quota"], !(raw is NSNull) else { return nil }
        guard let quota = raw as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
        let dates = UsageLoader.makeISO()
        let buckets = quota.keys.sorted().compactMap { id in
            bucket(id: id, fields: quota[id], group: nil, dates: dates, now: now)
        }
        // An empty object clears the previous account's limits. A malformed one is not an empty account.
        guard quota.isEmpty || !buckets.isEmpty else { throw CocoaError(.coderReadCorrupt) }
        return Self(observed: now, buckets: buckets, source: .statusLine,
                    accountKey: account(status["email"]), tier: plan(status["plan_tier"]))
    }

    static func parseUsage(_ data: Data, at now: Date) throws -> Self {
        guard let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = envelope["status"] as? String else { throw AntigravityQuotaError.invalid }
        guard status == "SUCCESS" else { throw AntigravityQuotaError.classify(data) }
        guard let command = envelope["command"] as? [String: Any], command["name"] as? String == "usage",
              let details = command["data"] as? [String: Any], let groups = details["groups"] as? [[String: Any]] else {
            throw AntigravityQuotaError.invalid
        }
        var ids: Set<String> = [], buckets: [Bucket] = []
        let dates = UsageLoader.makeISO()
        for group in groups {
            guard let entries = group["buckets"] as? [[String: Any]] else { throw AntigravityQuotaError.invalid }
            for entry in entries {
                guard let id = entry["id"] as? String,
                      let item = bucket(id: id, fields: entry, group: group["name"] as? String, dates: dates, now: now),
                      ids.insert(id).inserted else { throw AntigravityQuotaError.invalid }
                buckets.append(item)
            }
        }
        return Self(observed: now, buckets: buckets, source: .usageCommand,
                    accountKey: account(details["email"]), tier: plan(details["plan_tier"]))
    }

    private static func bucket(id: String, fields: Any?, group: String?, dates: (ISO8601DateFormatter, ISO8601DateFormatter), now: Date) -> Bucket? {
        func label(_ raw: Any?) -> String? {
            guard let text = raw as? String, !text.isEmpty, text.count <= 128,
                  text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return text
        }
        func number(_ raw: Any?) -> Double? {
            guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        guard label(id) != nil, let raw = fields as? [String: Any] else { return nil }
        let fraction = number(raw["remaining_fraction"]).flatMap { (0...1).contains($0) ? $0 : nil }
        let amount = number(raw["remaining_amount"]).flatMap { $0 >= 0 ? $0 : nil }
        let flag = raw["disabled"] as? NSNumber
        let disabled = flag.map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
        let hasInvalidValue = ["remaining_fraction", "remaining_amount"].contains { raw[$0] != nil && !(raw[$0] is NSNull) }
        guard fraction != nil || amount != nil || disabled || !hasInvalidValue else { return nil }
        let absoluteReset = (raw["reset_time"] as? String).flatMap { dates.0.date(from: $0) ?? dates.1.date(from: $0) }
        // The CLI can return the Unix epoch for an unused bucket without a running window.
        let reset = absoluteReset.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
            ?? number(raw["reset_in_seconds"]).flatMap { (1...31_622_400).contains($0) ? Date(timeIntervalSince1970: (now.timeIntervalSince1970 + $0).rounded()) : nil }
        return Bucket(id: id, fraction: fraction, amount: amount, reset: reset, disabled: disabled,
                      group: label(group), window: label(raw["window"]), name: label(raw["name"]))
    }

    private static func withLock(root: String, _ action: (URL) throws -> Void) throws {
        let url = file(root: root)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Multiple CLI windows may finish their callbacks in a different order.
        let lock = Darwin.open(directory.appending(path: ".quota.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        try action(url)
    }

    /// A callback from a still-open terminal cannot establish that the CLI signed in again.
    static func invalidate(_ reason: AntigravityQuotaError, root: String, at date: Date) throws {
        guard reason == .authentication || reason == .apiKey else { return }
        try withLock(root: root) { url in
            switch cached(root: root) {
            case .observation(let last) where last.observed > date: return
            case .invalid(let previous) where previous.date >= date: return
            default:
                let hadIdentity = load(root: root)?.accountKey != nil
                try JSONEncoder().encode(Invalidation(date: date, reason: reason)).write(to: url, options: .atomic)
                // A signed-out epoch breaks learning even if the same user signs in again.
                if hadIdentity { try? CLIQuotaJournal.append(Self(observed: date, buckets: []), at: date, beside: url) }
            }
        }
    }

    static func save(_ snapshot: Self, root: String, requestedAt: Date? = nil) throws {
        try withLock(root: root) { url in
            let current = cached(root: root)
            // A slow CLI response might belong to the login from before a status-line
            // change. The command's completion date alone cannot establish ordering.
            let boundary = min(requestedAt ?? snapshot.observed, snapshot.observed)
            if case .invalid(let barrier) = current {
                guard snapshot.source == .usageCommand && boundary > barrier.date else { return }
            }
            if case .observation(let last) = current {
                guard boundary >= last.observed, snapshot != last else { return }
                let unchanged = last.buckets.count == snapshot.buckets.count && zip(last.buckets, snapshot.buckets).allSatisfy { a, b in
                    let sameReset = a.reset == b.reset || (a.reset.flatMap { x in b.reset.map { abs(x.timeIntervalSince($0)) <= 2 } } == true)
                    return a.id == b.id && a.fraction == b.fraction && a.amount == b.amount && a.disabled == b.disabled && sameReset
                }
                if snapshot.source != .usageCommand && last.source != .usageCommand && unchanged &&
                    snapshot.accountKey == last.accountKey && snapshot.tier == last.tier &&
                    snapshot.observed.timeIntervalSince(last.observed) < 900 { return }
            }
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            try? CLIQuotaJournal.append(snapshot, at: snapshot.observed, beside: url)
        }
    }
}
