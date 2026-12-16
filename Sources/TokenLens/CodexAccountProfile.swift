import Foundation

/// Local display preferences only. No login data or account labels go in the quota journal.
struct CodexAccountProfile: Codable, Equatable {
    var nickname: String
    var colorIndex: Int
    var shared: Bool

    var normalized: Self {
        let clean = nickname.components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(nickname: String(clean.prefix(20)), colorIndex: min(5, max(0, colorIndex)), shared: shared)
    }
}

struct CodexAccountCard: Identifiable, Equatable {
    let id: String
    let root: String
    let isCurrent: Bool
    let profile: CodexAccountProfile
    let reports: [ReportedQuota]
    let observedAt: Date
    let canCustomizeSharing: Bool

    var name: String { profile.nickname.isEmpty ? tr("账户 ") + id.prefix(6).uppercased() : profile.nickname }
    var plan: String? { reports.first { $0.snapshot.planType?.isEmpty == false }?.snapshot.planLabel }
    var isShared: Bool { reports.contains(where: \.isShared) }
}

struct CodexAccountCatalog {
    private static let defaultsKey = "codexAccountProfiles.v1"
    private var profiles: [String: CodexAccountProfile]

    init(defaults: UserDefaults) {
        profiles = defaults.data(forKey: Self.defaultsKey).flatMap {
            try? JSONDecoder().decode([String: CodexAccountProfile].self, from: $0)
        } ?? [:]
    }

    private func key(_ id: String, in root: String) -> String {
        LedgerIndex.key(root + "\0" + id)
    }

    mutating func save(_ profile: CodexAccountProfile, for card: CodexAccountCard, defaults: UserDefaults) {
        var updated = profile.normalized
        if !card.canCustomizeSharing { updated.shared = card.profile.shared }
        profiles[key(card.id, in: card.root)] = updated
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    /// Never fold distinct pools into one, even when their percentages and reset times match.
    func card(root: String, direct: CodexAccountLimits?, reports: [ReportedQuota], current: Bool) -> CodexAccountCard? {
        guard direct == nil || direct?.root == root,
              let id = direct == nil ? reports.first?.snapshot.accountKey : direct?.accountKey, !id.isEmpty,
              reports.allSatisfy({ $0.snapshot.accountKey == id }),
              let observed = reports.map(\.snapshot.observedAt).max() ?? direct?.observedAt else { return nil }
        let fallback = Int(id.prefix(4), radix: 16) ?? 0
        let profile = profiles.isEmpty ? nil : profiles[key(id, in: root)]?.normalized
        var visible = reports
        let customizable = visible.count == 1 && visible[0].id == "codex" && !visible[0].isShared
        if customizable, profile?.shared == true { visible[0].sharedOverride = true }
        return CodexAccountCard(id: id, root: root, isCurrent: current,
            profile: profile ?? CodexAccountProfile(nickname: "", colorIndex: fallback % 6, shared: false),
            reports: visible, observedAt: observed, canCustomizeSharing: customizable)
    }

    /// Called only for the popover. Group by verified account before reconciling
    /// snapshots so a newer log from another account cannot steal the current slot.
    func cards(log: CodexQuotaLog, samples: [CodexAccountLimits], verified: Bool) -> [CodexAccountCard] {
        let direct = samples.last(where: { $0.root == log.root })
        let current = verified ? (direct == nil ? log.reports(direct: nil).first?.snapshot.accountKey : direct?.accountKey) : nil
        var latest: [String: CodexAccountLimits] = [:]
        for row in samples.reversed() where row.root == log.root {
            if let id = row.accountKey, latest[id] == nil { latest[id] = row }
        }
        var local: [String: CodexQuotaLog] = [:]
        for quota in log.latestSamples {
            guard let id = quota.accountKey else { continue }
            local[id, default: CodexQuotaLog(root: log.root)].add(quota, history: false)
        }
        return Set(latest.keys).union(local.keys).compactMap { id -> CodexAccountCard? in
            let reports = local[id]?.reports(direct: latest[id]) ?? latest[id]?.buckets ?? []
            return card(root: log.root, direct: latest[id], reports: reports, current: id == current)
        }.sorted {
            if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
            if $0.observedAt != $1.observedAt { return $0.observedAt > $1.observedAt }
            return $0.id < $1.id
        }
    }
}
