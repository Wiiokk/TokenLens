import Foundation
import Observation

/// Explicitly registered client profiles. Neither registration nor polling adds
/// a log directory to the scanner, changes a login, or credits the active ledger.
struct ExtraQuotaHome: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case codex = "Codex", claude = "Claude Code"
    }

    let id: UUID
    let kind: Kind
    let root: String

    var name: String { URL(fileURLWithPath: root).lastPathComponent }
    var historyKey: String { "extraQuotaHistory.v1." + id.uuidString }

    var available: Bool {
        let url = URL(fileURLWithPath: root)
        guard url.standardizedFileURL.resolvingSymlinksInPath().path == root,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return false }
        let files = kind == .codex ? ["auth.json", "config.toml"] : [".claude.json", "settings.json"]
        return files.contains { file in
            let item = url.appending(path: file)
            return (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }
}

struct ExtraQuotaReading: Codable, Equatable, Sendable {
    struct Meter: Identifiable, Codable, Equatable, Sendable {
        let pool: String
        let window: CodexQuota.Window
        var id: String { pool + "/" + window.id }
    }

    let account: String // Existing opaque hash only.
    let observed: Date
    let meters: [Meter]
    let allowed: Bool?

    init?(_ response: CodexAccountLimits) {
        guard let key = response.accountKey, !key.isEmpty else { return nil }
        account = key
        observed = response.observedAt
        allowed = response.ordinaryUsageAllowed
        meters = response.buckets.filter(\.supportsCodexWork).flatMap { report in
            report.snapshot.windows.map { Meter(pool: report.id, window: $0) }
        }
    }

    init?(_ response: ClaudeCodeQuota) {
        guard let key = response.account, !key.isEmpty else { return nil }
        account = key
        observed = response.observed
        allowed = nil
        var result: [Meter] = []
        for (minutes, value) in [(300, response.fiveHour), (10080, response.sevenDay)] {
            guard let value, (0...100).contains(value.used) else { continue }
            result.append(Meter(pool: "claude", window: .init(id: String(minutes), usedPercent: value.used,
                                                              minutes: minutes, resetsAt: value.reset)))
        }
        meters = result
    }

    func fresh(at now: Date) -> Bool {
        (0..<900).contains(now.timeIntervalSince(observed))
    }

    /// Suggestions require all windows to be current. A missing reset is not
    /// evidence that a depleted window has opened again.
    func bottleneck(at now: Date) -> Double? {
        guard fresh(at: now), !meters.isEmpty,
              meters.allSatisfy({ ($0.window.resetsAt ?? .distantPast) > now }) else { return nil }
        return allowed == false ? 0 : meters.map(\.window.remainingPercent).min()
    }

    func betterAlternative(to current: Self, at now: Date) -> Bool {
        guard account != current.account,
              (meters.first?.pool == "claude") == (current.meters.first?.pool == "claude"),
              let initial = current.bottleneck(at: now), initial <= 15,
              let remaining = bottleneck(at: now) else { return false }
        return remaining >= initial + 15 && remaining > 15
    }
}

struct ExtraQuotaHistory: Codable, Equatable, Sendable {
    private(set) var samples: [ExtraQuotaReading] = []

    mutating func record(_ next: ExtraQuotaReading) {
        // Don't let an old profile's data survive a switch in the same folder.
        if samples.last?.account != next.account { samples.removeAll() }
        if let last = samples.last, next.observed <= last.observed { return }
        samples.append(next)
        if samples.count > 96 { samples.removeFirst(samples.count - 96) }
    }

    /// Work backwards only within a continuous run in the same pool and
    /// reset cycle. Replenishment and long gaps invalidate previous rates.
    func series(for meter: ExtraQuotaReading.Meter) -> [(date: Date, used: Double)] {
        var points: [(date: Date, used: Double)] = []
        for sample in samples.reversed() {
            guard let value = sample.meters.first(where: { $0.id == meter.id })?.window,
                  value.minutes == meter.window.minutes,
                  CodexQuota.Window.sameReset(value.resetsAt, meter.window.resetsAt),
                  !value.expired(at: sample.observed) else { break }
            if let newer = points.last, newer.used < value.usedPercent ||
                newer.date.timeIntervalSince(sample.observed) > 1800 { break }
            points.append((sample.observed, value.usedPercent))
        }
        return points.reversed()
    }

    /// Recalibrate against the observed change over actual elapsed time,
    /// ignoring repeated callbacks. Never borrow the active account's tokens.
    func hourlySpend(for meter: ExtraQuotaReading.Meter) -> Double? {
        guard let last = samples.last?.observed else { return nil }
        let points = series(for: meter).filter { last.timeIntervalSince($0.date) <= 3600 }
        guard points.count >= 3, let start = points.first, let end = points.last,
              end.used > start.used, last.timeIntervalSince(start.date) >= 600 else { return nil }
        return (end.used - start.used) * 3600 / last.timeIntervalSince(start.date)
    }
}

enum ExtraQuotaFailure: Error {
    case unavailable, unverified, noSnapshot
}

@MainActor @Observable
final class ExtraQuotaMonitor {
    static let shared = ExtraQuotaMonitor(defaults: AppPreferences.defaults)
    private static let profileKey = "extraQuotaProfiles.v1"
    private let defaults: UserDefaults
    private(set) var homes: [ExtraQuotaHome]
    private(set) var reading = Set<UUID>()
    private(set) var histories: [UUID: ExtraQuotaHistory] = [:]
    private(set) var failures: [UUID: ExtraQuotaFailure] = [:]
    private var attempts: [UUID: Date] = [:]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        homes = defaults.data(forKey: Self.profileKey).flatMap {
            try? JSONDecoder().decode([ExtraQuotaHome].self, from: $0)
        } ?? []
    }

    func add(_ home: ExtraQuotaHome) -> Bool {
        guard !homes.contains(where: { $0.root == home.root || $0.id == home.id }) else { return false }
        homes.append(home)
        persist()
        return true
    }

    func remove(_ home: ExtraQuotaHome) {
        homes.removeAll { $0.id == home.id }
        histories[home.id] = nil
        failures[home.id] = nil
        attempts[home.id] = nil
        defaults.removeObject(forKey: home.historyKey)
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(homes) { defaults.set(data, forKey: Self.profileKey) }
    }

    struct Scope: Equatable {
        let codex: String?
        let claude: String?
        let automaticCodex: Bool

        @MainActor init(_ store: UsageStore) {
            let settings = store.settings
            codex = !store.isDemo && settings.codexEnabled ? store.quotaRoot : nil
            claude = !store.isDemo && settings.claudeEnabled ? ClaudeCodeQuota.profile.path : nil
            automaticCodex = settings.autoRefreshCodexQuota
        }

        func enabled(_ home: ExtraQuotaHome) -> Bool {
            guard let primary = home.kind == .codex ? codex : claude else { return false }
            return home.root != primary
        }
    }

    /// Only explicitly selected homes enter this path. Several open windows may
    /// request a refresh at once; each profile is read at most once per interval.
    func refresh(_ store: UsageStore, manual: Bool = false, kind: ExtraQuotaHome.Kind? = nil) async {
        guard !store.isDemo else { return }
        for home in homes where kind == nil || home.kind == kind {
            guard !Task.isCancelled else { return }
            let scope = Scope(store)
            guard homes.contains(home), scope.enabled(home), !reading.contains(home.id) else { continue }
            if !manual {
                if home.kind == .codex && !scope.automaticCodex { continue }
                if let previous = attempts[home.id], (0..<300).contains(Date.now.timeIntervalSince(previous)) { continue }
            }
            reading.insert(home.id)
            attempts[home.id] = .now
            defer { reading.remove(home.id) }
            let previous = defaults.data(forKey: home.historyKey)
            let result = await Task.detached(priority: .utility) {
                Self.fetch(home, previous: previous)
            }.value
            // An in-flight operation must not resurrect a removed profile.
            guard homes.contains(home), Scope(store).enabled(home) else { attempts[home.id] = nil; continue }
            switch result {
            case .success(let (history, data)):
                failures[home.id] = nil
                histories[home.id] = history
                if let data, data != previous { defaults.set(data, forKey: home.historyKey) }
            case .failure(let failure):
                histories[home.id] = nil
                failures[home.id] = failure
            }
        }
    }

    nonisolated private static func fetch(_ home: ExtraQuotaHome, previous: Data?)
        -> Result<(ExtraQuotaHistory, Data?), ExtraQuotaFailure> {
        guard home.available else { return .failure(.unavailable) }
        let reading: ExtraQuotaReading?
        switch home.kind {
        case .codex:
            var revision = CodexAccountSwitch()
            _ = revision.observeAuth(root: home.root, current: nil, at: .now, force: true)
            guard let response = try? CodexAccountLimits.read(root: home.root, isolated: true),
                  !revision.observeAuth(root: home.root, current: nil, at: .now, force: true) else {
                return .failure(.unverified)
            }
            reading = ExtraQuotaReading(response)
        case .claude:
            let url = URL(fileURLWithPath: home.root)
            guard let key = ClaudeCodeQuota.accountKey(for: url) else { return .failure(.unverified) }
            guard let snapshot = ClaudeCodeQuota.load(ClaudeCodeQuota.file(for: url), account: key) else {
                return .failure(.noSnapshot)
            }
            reading = ExtraQuotaReading(snapshot)
        }
        guard let reading, reading.observed <= .now else { return .failure(.unverified) }
        var history = previous.flatMap { try? JSONDecoder().decode(ExtraQuotaHistory.self, from: $0) } ?? ExtraQuotaHistory()
        if let last = history.samples.last, last.account == reading.account {
            // Re-reading an unchanged Claude cache is common. Avoid redundant
            // preference writes and reject conflicting samples with equal clocks.
            if last == reading { return .success((history, nil)) }
            guard reading.observed > last.observed else { return .failure(.unverified) }
        }
        history.record(reading)
        return .success((history, try? JSONEncoder().encode(history)))
    }
}
