import Darwin
import Foundation

/// Only the two subscription meters from the documented statusLine payload.
/// Each callback is one snapshot. Never fill one profile's missing window from another.
struct ClaudeCodeQuota: Codable, Equatable, Sendable {
    struct Window: Codable, Equatable, Sendable {
        let used: Double
        let reset: Date?
    }

    let observed: Date
    let fiveHour: Window?
    let sevenDay: Window?
    let account: String?

    static let changed = Notification.Name("local.tokenlens.claude-code-quota.changed")
    static var profile: URL { ClaudeUserSettings.url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath() }
    static func file(for profile: URL) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "TokenLens/ClaudeCodeQuota").appending(path: LedgerIndex.key(profile.path) + ".json")
    }

    /// Only compare opaque account scopes. Unidentified main profiles can still display a
    /// single observed snapshot. Custom profiles never use the default profile's identity.
    static func accountKey(for profile: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        struct Config: Decodable {
            struct Account: Decodable { let organizationUuid, accountUuid: String? }
            let oauthAccount: Account?
        }
        let standard = home.appending(path: ".claude").standardizedFileURL.resolvingSymlinksInPath()
        let file = profile == standard ? home.appending(path: ".claude.json") : profile.appending(path: ".claude.json")
        guard let data = try? Data(contentsOf: file), let config = try? JSONDecoder().decode(Config.self, from: data),
              let account = config.oauthAccount?.accountUuid, !account.isEmpty else { return nil }
        return LedgerIndex.key(account + "|" + (config.oauthAccount?.organizationUuid ?? ""))
    }

    static func parse(_ data: Data, at now: Date, account: @autoclosure () -> String?) -> Self? {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limits = payload["rate_limits"] as? [String: Any] else { return nil }
        func window(_ name: String, duration: TimeInterval) -> Window? {
            guard let fields = limits[name] as? [String: Any],
                  let percent = OfficialUsage.percent(fields["used_percentage"]) else { return nil }
            if fields["resets_at"] == nil || fields["resets_at"] is NSNull { return Window(used: percent, reset: nil) }
            guard let epoch = fields["resets_at"] as? NSNumber, CFGetTypeID(epoch) != CFBooleanGetTypeID(),
                  epoch.doubleValue.isFinite else { return nil }
            let reset = Date(timeIntervalSince1970: epoch.doubleValue)
            let remaining = reset.timeIntervalSince(now)
            guard remaining > 0, remaining <= duration + 300 else { return nil }
            return Window(used: percent, reset: reset)
        }
        let short = window("five_hour", duration: 5 * 3600), long = window("seven_day", duration: 7 * 86400)
        guard short != nil || long != nil else { return nil }
        return Self(observed: now, fiveHour: short, sevenDay: long, account: account())
    }

    func official(at now: Date) -> OfficialUsage? {
        guard (0..<3600).contains(now.timeIntervalSince(observed)) else { return nil }
        func valid(_ window: Window?) -> OfficialUsage.Window? {
            guard let window, window.reset.map({ $0 > now }) ?? true else { return nil }
            return .init(percent: window.used, resetsAt: window.reset)
        }
        let short = valid(fiveHour), long = valid(sevenDay)
        guard short != nil || long != nil else { return nil }
        return OfficialUsage(fiveHour: short, sevenDay: long, fetchedAt: observed, fromCLI: true)
    }

    static func load(_ file: URL, account: @autoclosure () -> String?) -> Self? {
        guard let quota = read(file), quota.account == account() else { return nil }
        return quota
    }

    private static func read(_ file: URL) -> Self? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    /// Many rendering callbacks repeat the same API response. Publish on change, and
    /// occasionally renew an identical reading without generating a write on every keystroke.
    func save(to file: URL) throws -> Bool {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let lock = Darwin.open(file.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        if let previous = Self.read(file) {
            guard observed >= previous.observed else { return false }
            if previous.account == account, previous.fiveHour == fiveHour, previous.sevenDay == sevenDay,
               observed.timeIntervalSince(previous.observed) < 900 { return false }
        }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        if account != nil { try? CLIQuotaJournal.append(self, at: observed, beside: file) }
        return true
    }
}
