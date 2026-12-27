import Foundation

/// A scoped transcript's first header identifies its owner. Forks can repeat parent
/// metadata and history, so only a usage record for the owning thread opens that segment.
struct CodexQuotaOwner: Sendable, Codable {
    private var seenHeader = false
    private var session: String?
    private(set) var account: String?
    private var forked = false
    private(set) var history: CodexHistoryBoundary?
    private var ownSegment = false
    private var openAIProvider = false
    private(set) var lastUsage: Date?

    private var reviewThread: Bool?
    private var contextTurn: String?
    private var contextModel: String?
    private struct TurnModel: Codable, Sendable {
        let id: String
        let model: String
    }
    // Late legacy responses often land just after another turn's context. Bound
    // this append checkpoint regardless of how many turns the transcript contains.
    private var recentModels: [TurnModel]?
    private var generalPoolAt: Date?
    private struct Pending: Codable, Sendable {
        let work: CodexQuotaWork
        let input, output: Int
    }
    private var pending: Pending?
    private var awaitingPool: [CodexQuotaWork]?
    private struct CountSnapshot: Codable, Sendable, Equatable {
        let cumulative: [String: Int]
        let account: String?
        let pool: String
        let plan: String?
        let windows: [CodexQuota.Window]
        let credits: CodexCreditBalance?
    }
    private var lastCountSnapshot: CountSnapshot?
    enum Observation {
        case reading(CodexQuota, [CodexWorkReceipt])
        case replay
    }

    // Only the first header assigns the billing account. A proven review, foreign
    // provider or unscoped transcript cannot contribute even in an unread prefix.
    var mayContributeWork: Bool { !seenHeader || (account != nil && openAIProvider && reviewThread != true) }

    mutating func header(_ object: [String: Any]) {
        guard !seenHeader else { return }
        seenHeader = true
        history = CodexHistoryBoundary(header: object, created: nil)
        guard let id = (object["id"] ?? object["session_id"]) as? String, !id.isEmpty else { return }
        session = id
        let other = ((object["source"] as? [String: Any])?["subagent"] as? [String: Any])?["other"] as? String
        reviewThread = [object["thread_source"] as? String, other].contains { $0?.lowercased().contains("review") == true }
        forked = object["forked_from_id"] is String || object["parent_thread_id"] is String
        ownSegment = !forked
        openAIProvider = object["model_provider"] as? String == "openai"
        if let scoped = object["account_scoped"] as? NSNumber,
           CFGetTypeID(scoped) == CFBooleanGetTypeID(), scoped.boolValue,
           let raw = object["creator_account_id"] as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            account = LedgerIndex.key(raw)
        }
    }

    mutating func context(_ object: [String: Any]) {
        contextTurn = object["turn_id"] as? String
        contextModel = (object["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let turn = contextTurn, !turn.isEmpty, let model = contextModel, !model.isEmpty else { return }
        var recent = recentModels ?? []
        if recent.last?.id == turn && recent.last?.model == model { return }
        recent.removeAll { $0.id == turn }
        recent.append(TurnModel(id: turn, model: model))
        if recent.count > 8 { recent.removeFirst() }
        recentModels = recent
    }

    func responseModel(_ record: [String: Any], usage: [String: Any], unscoped: String? = nil) -> String? {
        if let reported = CodexParser.responseModel(record, usage: usage) { return reported }
        guard let turn = record["turn_id"] as? String, !turn.isEmpty else { return unscoped }
        if contextTurn == turn, let model = contextModel, !model.isEmpty { return model }
        if let known = recentModels?.last(where: { $0.id == turn }) { return known.model }
        return contextTurn == nil && recentModels == nil ? unscoped : nil
    }

    /// Only positive, measured responses contribute. A matching turn may supply a
    /// missing model; the caller can decline a fit when the model remains unknown.
    mutating func usage(_ record: [String: Any], at date: Date) -> [CodexWorkReceipt] {
        var changes: [CodexWorkReceipt] = []
        pending = nil
        if let thread = (record["thread_id"] ?? record["session_id"]) as? String { ownSegment = thread == session }
        else if forked { ownSegment = false }
        guard ownSegment, openAIProvider, reviewThread != true, let account, let counts = record["usage"] as? [String: Any],
              let input = counts["input_tokens"] as? Int, input >= 0,
              let output = counts["output_tokens"] as? Int, output >= 0, input < Int.max / 4, output < Int.max / 4,
              input + output > 0 else { return changes }
        let raw = responseModel(record, usage: counts) ?? ""
        guard !raw.lowercased().contains("review"), raw.isEmpty || Vendor.detect(model: raw, hint: .openai) == .openai else { return changes }
        let model = Vendor.detect(model: raw) == .openai && raw != "codex" && !raw.contains("unknown") ? raw : ""
        lastUsage = max(lastUsage ?? .distantPast, date)
        guard date >= Date.now.addingTimeInterval(-48 * 3600), let id = record["response_id"] as? String,
              !id.isEmpty, id.utf8.count <= 512 else { return changes }
        let cached = ((counts["input_tokens_details"] as? [String: Any])?["cached_tokens"] ?? counts["cached_input_tokens"]) as? Int
        let work = CodexQuotaWork(id: id, date: date, tokens: input + output, model: model,
                                  cachedInput: cached.flatMap { (0...input).contains($0) ? $0 : nil }, output: output)
        let provisional = generalPoolAt.map { date >= $0 && date.timeIntervalSince($0) <= 300 } ?? false
        pending = Pending(work: work, input: input, output: output)
        if provisional {
            var outstanding = awaitingPool ?? []
            outstanding.removeAll { $0.id == id || date.timeIntervalSince($0.date) > 900 }
            outstanding.append(work)
            if outstanding.count > 256 {
                changes.append(CodexWorkReceipt(account: account, work: outstanding.removeFirst(), status: .uncovered, observed: date))
            }
            awaitingPool = outstanding
            changes.append(CodexWorkReceipt(account: account, work: work, status: .provisional, observed: date))
        }
        return changes
    }

    mutating func confirm(_ quota: CodexQuota, info: [String: Any]?) -> [CodexWorkReceipt] {
        let general = ownSegment && quota.accountKey != nil && quota.accountKey == account && quota.supportsCodexWork
        generalPoolAt = general ? quota.observedAt : nil
        defer { pending = nil }
        guard let account else { return [] }
        guard general else {
            let retract = awaitingPool ?? []
            awaitingPool = nil
            return retract.map { CodexWorkReceipt(account: account, work: $0, status: .excluded, observed: quota.observedAt) }
        }
        guard let item = pending else { return [] }
        let last = info?["last_token_usage"] as? [String: Any]
        let delay = quota.observedAt.timeIntervalSince(item.work.date)
        guard (0...30).contains(delay), last?["input_tokens"] as? Int == item.input,
              last?["output_tokens"] as? Int == item.output else { return [] }
        awaitingPool?.removeAll { $0.id == item.work.id }
        return [CodexWorkReceipt(account: account, work: item.work, status: .confirmed, observed: quota.observedAt)]
    }

    func identified(_ limits: [String: Any], at date: Date) -> CodexQuota? {
        guard var quota = CodexQuota.parseReported(limits, at: date) else { return nil }
        if limits["account_id"] == nil && ownSegment { quota.accountKey = account }
        return quota
    }

    /// An idle writer can re-emit its last token_count minutes after another
    /// thread spent quota. The new envelope timestamp alone is not a new reading.
    mutating func observation(_ limits: [String: Any], info: [String: Any]?, at date: Date) -> Observation? {
        guard let quota = identified(limits, at: date) else { return nil }
        if let counts = info?["total_token_usage"] as? [String: Int], let total = counts["total_tokens"], total > 0 {
            let next = CountSnapshot(cumulative: counts, account: quota.accountKey, pool: quota.poolID,
                                     plan: quota.planType, windows: quota.windows, credits: quota.credits)
            if pending == nil, next == lastCountSnapshot { return .replay }
            lastCountSnapshot = next
        } else {
            lastCountSnapshot = nil
        }
        return .reading(quota, confirm(quota, info: info))
    }

    mutating func skippedBytes() {
        seenHeader = true
        if forked { ownSegment = false }
        pending = nil
        awaitingPool = nil
        generalPoolAt = nil
        contextTurn = nil
        contextModel = nil
        recentModels = nil
        lastCountSnapshot = nil
    }
}

/// Event-driven reader. Each wake reads only complete appended lines, or a bounded
/// tail for an unfamiliar/rotated file. Full history stays with the normal loader.
actor CodexQuotaTail {
    struct Update: Sendable {
        let path: String
        let identity: LedgerFileIdentity
        let offset: Int
        /// A bounded tail may skip a large prefix. Estimates wait for an index covering it.
        let requiredPrefix: Int
        let samples: [CodexQuota]
        let work: [CodexWorkReceipt]
        let restarted: Bool
        let account: String?
        let usage: Date?
        let recentActivity: Bool
        var endWitness: Data? = nil
        var replayedSamples: Int = 0

        func covered(by file: FileParse?, through end: Int) -> Bool {
            guard let file, file.quotaSchemaCurrent, let indexed = file.indexIdentity ?? file.quotaPrefixIdentity else { return false }
            return indexed.device == identity.device && indexed.inode == identity.inode
                && file.offset >= end && indexed.bytes >= Int64(end)
        }
    }
    /// When an unread overlay is evicted, remember the exact file/account range,
    /// so an unrelated account or a busy neighbouring file can continue reporting.
    struct MissingWork {
        let path: String
        let account: String?
        let identity: LedgerFileIdentity
        let offset: Int
        let noticedAt: Date

        init?(_ update: Update, at date: Date) {
            guard update.requiredPrefix > 0 || !update.work.isEmpty else { return nil }
            path = update.path
            account = update.account
            identity = update.identity
            offset = update.offset
            noticedAt = date
        }

        func resolved(by file: FileParse?, scanStarted: Date?) -> Bool {
            if let file, file.quotaSchemaCurrent, let seen = file.indexIdentity ?? file.quotaPrefixIdentity,
               seen.device == identity.device, seen.inode == identity.inode,
               seen.bytes >= Int64(offset), file.offset >= offset { return true }
            // A full scan following deletion/replacement owns the new ledger.
            guard let scanStarted, scanStarted >= noticedAt else { return false }
            if let seen = LedgerFileIdentity(URL(fileURLWithPath: path)) {
                return (seen.device != identity.device || seen.inode != identity.inode) && file?.quotaSchemaCurrent == true
            }
            return errno == ENOENT
        }
    }

    private struct Cursor {
        var identity: LedgerFileIdentity
        var owner: CodexQuotaOwner
        var offset: Int
        var witness: Data?
    }
    private let limit = 256 * 1024
    private(set) var lastReadBytes = 0
    private var cursors: [String: Cursor] = [:]
    private var recent: [String] = []
    private static let markers = ["\"session_meta\"", "\"token_usage_record\"", "\"turn_context\"", "\"rate_limits\""].map { Data($0.utf8) }

    static func physical(_ path: String, under root: BoostTail.Root) -> String? {
        let file = root.canonical(path)
        return file.hasSuffix(".jsonl") && (file.hasPrefix(root.path + "/sessions/") || file.hasPrefix(root.path + "/archived_sessions/")) ? file : nil
    }

    private func parse(_ data: Data, owner: inout CodexQuotaOwner, fractional: ISO8601DateFormatter,
                       plain: ISO8601DateFormatter) -> (samples: [CodexQuota], work: [CodexWorkReceipt], recentActivity: Bool, replayedSamples: Int) {
        var samples: [CodexQuota] = []
        var work: [CodexWorkReceipt] = []
        var recentActivity = false
        var replayedSamples = 0
        for line in data.jsonLines() where Self.markers.contains(where: { line.has($0) }) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { continue }
            let type = object["type"] as? String
            if type == "session_meta" { owner.header(payload); continue }
            guard owner.history?.includes(object) != false else { continue }
            if type == "turn_context" { owner.context(payload); continue }
            guard let raw = object["timestamp"] as? String, let date = fractional.date(from: raw) ?? plain.date(from: raw) else { continue }
            if type == "token_usage_record" {
                work.record(owner.usage(payload, at: date))
                if let counts = payload["usage"] as? [String: Any], date > Date.now.addingTimeInterval(-120), date <= Date.now,
                   ["input_tokens", "output_tokens", "total_tokens"].contains(where: { (counts[$0] as? Int ?? 0) > 0 }) {
                    recentActivity = true
                }
            }
            if type == "event_msg", payload["type"] as? String == "token_count",
               let fields = payload["rate_limits"] as? [String: Any],
               let reading = owner.observation(fields, info: payload["info"] as? [String: Any], at: date) {
                switch reading {
                case let .reading(sample, receipts):
                    samples.append(sample)
                    work.record(receipts)
                    if date > Date.now.addingTimeInterval(-120), date <= Date.now { recentActivity = true }
                case .replay:
                    replayedSamples += 1
                }
            }
        }
        return (samples, work, recentActivity, replayedSamples)
    }

    private struct Repair {
        let path: String
        let checkpoint: Int
        let end: Int
        let identity: LedgerFileIdentity
        let startWitness: Data
        let endWitness: Data
        let work: [CodexWorkReceipt]
    }
    private var repairs: [Repair] = []

    /// Restore short gaps from the index's validated parser checkpoint. Reparse
    /// the clipped tail too, so response → pool matching is continuous at both ends.
    /// Large gaps and replaced files wait for the already scheduled full scan.
    func work(updates: [Update], root: BoostTail.Root, cache: [String: FileParse], account: String) -> [CodexWorkReceipt]? {
        let relevant = updates.filter { $0.account == nil || $0.account == account }
        let grouped = Dictionary(grouping: relevant, by: \.path)
        var work: [CodexWorkReceipt] = []
        for (path, changes) in grouped {
            if Task.isCancelled { return nil }
            let indexed = root.cachedFile(path, in: cache)
            if let gap = changes.last(where: { $0.requiredPrefix > 0 && !$0.covered(by: indexed, through: $0.offset) }) {
                guard let indexed, let recovered = repair(gap, from: indexed) else { return nil }
                work.append(contentsOf: recovered)
                for change in changes where change.offset > gap.offset { work.append(contentsOf: change.work) }
            } else {
                for change in changes { work.append(contentsOf: change.work) }
            }
        }
        return work
    }

    private func repair(_ gap: Update, from file: FileParse) -> [CodexWorkReceipt]? {
        let count = gap.offset - file.offset
        guard count > 0, count <= 4 * limit, gap.covered(by: file, through: file.offset),
              var owner = file.codex?.quotaOwner, let startWitness = file.appendWitness,
              let endWitness = gap.endWitness else { return nil }
        if let hit = repairs.last(where: { $0.path == gap.path && $0.identity == gap.identity
            && $0.checkpoint == file.offset && $0.end == gap.offset
            && $0.startWitness == startWitness && $0.endWitness == endWitness }) { return hit.work }
        let url = URL(fileURLWithPath: gap.path)
        guard let initial = LedgerFileIdentity(url), initial.device == gap.identity.device, initial.inode == gap.identity.inode,
              initial.bytes >= gap.offset, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard UsageLoader.appendWitness(url: url, through: file.offset) == startWitness,
              (try? handle.seek(toOffset: UInt64(file.offset))) != nil,
              let data = try? handle.read(upToCount: count), data.count == count, data.last == 10,
              UsageLoader.appendWitness(url: url, through: gap.offset) == endWitness,
              let final = LedgerFileIdentity(url), final == initial || (final.device == initial.device
                && final.inode == initial.inode && final.bytes > initial.bytes) else { return nil }
        let (fractional, plain) = UsageLoader.makeISO()
        let rows = parse(data, owner: &owner, fractional: fractional, plain: plain).work
        if var cursor = cursors[gap.path], cursor.identity == gap.identity, cursor.offset == gap.offset {
            cursor.owner = owner
            cursors[gap.path] = cursor
        }
        repairs.removeAll { $0.path == gap.path }
        if repairs.count >= 8 { repairs.removeFirst() }
        repairs.append(Repair(path: gap.path, checkpoint: file.offset, end: gap.offset, identity: gap.identity,
                              startWitness: startWitness, endWitness: endWitness, work: rows))
        return rows
    }

    /// Date-based Codex folders let us attach to an already-open writer at launch
    /// without enumerating the full transcript tree.
    func recentPaths(root: String, now: Date = .now) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var recent: [(path: String, date: Date)] = []
        let sessions = URL(fileURLWithPath: root).appending(path: "sessions")
        var directories = [sessions]
        for day in [now, now.addingTimeInterval(-86400)] {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            guard let y = parts.year, let m = parts.month, let d = parts.day else { continue }
            directories.append(sessions.appending(path: String(format: "%04d/%02d/%02d", y, m, d)))
        }
        for dir in directories {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                      options: .skipsHiddenFiles)) ?? []
            for file in files where file.pathExtension == "jsonl" {
                guard let stamp = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      now.timeIntervalSince(stamp) < 86400 else { continue }
                recent.append((file.path, stamp))
            }
        }
        return recent.sorted { $0.date > $1.date }.prefix(6).map(\.path)
    }

    func read(_ paths: [String], root: String) -> [Update] {
        let source = BoostTail.Root(path: root, client: .codex)
        var updates: [Update] = []
        lastReadBytes = 0
        func count(_ bytes: Int) { lastReadBytes += bytes }
        let (fractional, plain) = UsageLoader.makeISO()
        for changed in paths.prefix(8) where !Task.isCancelled {
            guard let path = Self.physical(changed, under: source), let resolved = realpath(path, nil) else { continue }
            defer { free(resolved) }
            guard String(cString: resolved) == path else { continue }
            let url = URL(fileURLWithPath: path)
            guard let id = LedgerFileIdentity(url), id.bytes > 0, let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            let size = Int(id.bytes)
            var owner = CodexQuotaOwner()
            var start = 0
            var restarted = cursors[path] != nil
            if let cursor = cursors[path], cursor.identity == id { continue }
            if let cursor = cursors[path], cursor.identity.device == id.device, cursor.identity.inode == id.inode,
               cursor.offset <= size, let witness = cursor.witness,
               witness == UsageLoader.appendWitness(url: url, through: cursor.offset, didRead: count) {
                owner = cursor.owner
                start = cursor.offset
                restarted = false
            } else if size > limit, let head = try? file.read(upToCount: limit) {
                count(head.count)
                if let end = head.firstIndex(of: 10),
                      let row = try? JSONSerialization.jsonObject(with: head[..<end]) as? [String: Any],
                      row["type"] as? String == "session_meta", let payload = row["payload"] as? [String: Any] {
                    owner.header(payload)
                }
            }
            let clipping = size - start > limit
            if clipping { start = size - limit; owner.skippedBytes() }
            guard (try? file.seek(toOffset: UInt64(start))) != nil,
                  let data = try? file.read(upToCount: size - start) else { continue }
            count(data.count)
            guard let end = data.lastIndex(of: 10) else { continue }
            let from = clipping ? (data.firstIndex(of: 10) ?? end) + 1 : 0
            let parsed = parse(data[from..<(end + 1)], owner: &owner, fractional: fractional, plain: plain)
            let offset = start + end + 1
            guard let after = LedgerFileIdentity(url), after == id ||
                    (after.device == id.device && after.inode == id.inode && after.bytes > id.bytes) else { continue }
            let witness = UsageLoader.appendWitness(url: url, through: offset, didRead: count)
            cursors[path] = Cursor(identity: id, owner: owner, offset: offset, witness: witness)
            recent.removeAll { $0 == path }
            recent.append(path)
            if recent.count > 16 { cursors.removeValue(forKey: recent.removeFirst()) }
            updates.append(Update(path: path, identity: id, offset: offset, requiredPrefix: clipping && owner.mayContributeWork ? start + from : 0, samples: parsed.samples, work: parsed.work, restarted: restarted, account: owner.account, usage: owner.lastUsage, recentActivity: parsed.recentActivity, endWitness: witness, replayedSamples: parsed.replayedSamples))
        }
        return updates
    }
}

/// A short-lived official read is a fallback for missing/stale local evidence.
/// There is no periodic network poll; repeated writes and transient failures share a cooldown.
struct CodexQuotaRefreshPolicy {
    private var nextAttempt = Date.distantPast
    private var failures = 0
    private var switching = CodexAccountSwitch()

    var authRevision: Int { switching.authRevision }
    var hasPendingSwitch: Bool { switching.hasPendingSwitch }
    var canRetryAuthImmediately: Bool { switching.canRetryAuthImmediately }

    @discardableResult
    mutating func observeAuth(root: String, current: CodexAccountLimits?, at now: Date, force: Bool = false) -> Bool {
        switching.observeAuth(root: root, current: current, at: now, force: force)
    }

    mutating func noteActivity(_ update: CodexQuotaTail.Update, current: CodexAccountLimits?, at now: Date) {
        switching.noteActivity(update, current: current, at: now)
    }

    func shouldRead(reports: [ReportedQuota], at now: Date, recheckAccount: Bool = false) -> Bool {
        guard !switching.reading else { return false }
        // Account changes bypass the normal successful-read cooldown, never failure backoff.
        if hasPendingSwitch { return failures == 0 || now >= nextAttempt }
        guard now >= nextAttempt else { return false }
        guard !recheckAccount, !reports.isEmpty else { return true }
        return reports.contains { report in
            let snapshot = report.snapshot
            return now.timeIntervalSince(snapshot.observedAt) >= 300
                || snapshot.windows.contains(where: { $0.expired(at: now) && ($0.resetsAt ?? now) > snapshot.observedAt })
        }
    }

    /// Local logs can stay fresh throughout a reset but do not carry the account's card inventory.
    /// Run only on the existing activity/foreground triggers and share the normal RPC cooldown.
    static func needsAccountEvidence(_ direct: CodexAccountLimits?, reports: [ReportedQuota], at now: Date) -> Bool {
        guard let direct else { return true }
        let age = now.timeIntervalSince(direct.observedAt)
        guard age >= 0 else { return false }
        if age >= ((direct.resetCredits?.availableCount ?? 0) > 0 ? 300 : 1_800) { return true }
        return reports.contains { report in
            guard !report.direct, report.snapshot.observedAt > direct.observedAt,
                  report.snapshot.accountKey == direct.accountKey, direct.accountKey != nil,
                  let previous = direct.buckets.first(where: { $0.id == report.id })?.snapshot else { return false }
            return report.snapshot.windows.contains { next in
                guard let old = previous.windows.first(where: { $0.id == next.id && $0.minutes == next.minutes }) else { return false }
                return old.usedPercent - next.usedPercent > 1
            }
        }
    }

    mutating func started(at now: Date) {
        switching.started(at: now)
        nextAttempt = now.addingTimeInterval(120)
    }
    mutating func finished(success: Bool, at now: Date) {
        switching.finished(success: success)
        failures = success ? 0 : min(failures + 1, 4)
        nextAttempt = now.addingTimeInterval(failures == 0 ? 120 : min(900, 60 * pow(2, Double(failures))))
    }
}
