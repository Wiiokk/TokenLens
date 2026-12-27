import CryptoKit
import Darwin
import Foundation

/// ctime catches an in-place rewrite even when a producer restores its old mtime.
struct LedgerFileIdentity: Codable, Hashable, Sendable {
    let device: Int32
    let inode: UInt64
    let bytes: Int64
    let changed: Int
    let nanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        device = info.st_dev; inode = info.st_ino; bytes = info.st_size
        changed = info.st_ctimespec.tv_sec; nanoseconds = info.st_ctimespec.tv_nsec
    }
}

struct LedgerIndex: Sendable {
    enum Mode { case previous, refresh, rebuild }
    let directory: URL

    static let standard: Self = {
        let base = ProcessInfo.processInfo.environment["TOKENLENS_INDEX_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: ("local.tokenlens.app") + "/LedgerIndex")
        return Self(directory: base.appending(path: "v2"))
    }()

    static func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ path: String, kind: Client) -> URL {
        directory.appending(path: Self.key(kind.rawValue + "|" + path) + ".entry")
    }

    private struct Row: Codable {
        var key: String
        var event: UsageEvent
        var hasPrivateDetail: Bool

        init(_ value: (key: String, event: UsageEvent)) {
            key = value.key
            event = value.event
            hasPrivateDetail = event.detail?.text != nil || !(event.detail?.tools.isEmpty ?? true)
            event.detail?.text = nil
            event.detail?.tools = []
            event.indexedDetailFile = nil
            event.indexedDetailIdentity = nil
        }

        func restore(_ path: String, identity: LedgerFileIdentity) -> (String, UsageEvent) {
            var result = event
            if hasPrivateDetail { result.indexedDetailFile = path; result.indexedDetailIdentity = identity }
            return (key, result)
        }
    }

    /// Explicit allowlist. Raw prompts, tool arguments and response excerpts are read on demand.
    private struct Entry: Codable {
        // Older quota histories included replayed counters stamped with a later wall time.
        static let currentQuotaSchema = 3
        var quotaSchema: Int? = Self.currentQuotaSchema
        var quotaWork: [CodexWorkReceipt]?
        // Version 2 prices Codex usage with the model attached to each response.
        var billingSchema = 2
        // Per-response modes and Harness decisions must be reconstructed from the transcript.
        var providerExecutionSchema: Int? = 2
        let identity: LedgerFileIdentity
        let modified: Date
        let offset: Int
        let appendWitness: Data?
        let revision: Int
        let events, fallback: [Row]
        let hasRecords: Bool
        let titles: [String: String]
        let promptRanges: [String: Range<Int>]
        let harness: HarnessState?
        let codex: CodexState?
        let execution: ExecutionLedger
        let compactions: [Compaction]
        let costStates: [CostState]
        let errors: [ApiError]
        let limitHits: [LimitHit]
        let quota: [CodexQuota]
        // Additive v2 field. An older entry has no evidence of a separate chat reading.
        let chatGPTByAccount: [String: CodexQuota]?

        init(_ p: FileParse, identity: LedgerFileIdentity) {
            self.identity = identity
            appendWitness = p.appendWitness
            modified = p.modified; offset = p.offset; revision = p.revision
            events = p.events.map(Row.init)
            fallback = p.hasRecords && !p.events.isEmpty ? [] : p.fallback.map(Row.init)
            hasRecords = p.hasRecords; titles = p.titles; promptRanges = p.promptRanges
            quotaWork = p.quotaWork.isEmpty ? nil : p.quotaWork
            harness = p.harness
            codex = p.codex
            execution = p.execution; compactions = p.compactions; costStates = p.costStates
            errors = p.errors; limitHits = p.limitHits; quota = p.quotaHistory
            chatGPTByAccount = p.chatGPTByAccount.isEmpty ? nil : p.chatGPTByAccount
        }

        // Old v2 caches can contain two full representations of a transcript.
        // Read quota and execution independently, but skip materializing the
        // running totals if this file already has per-response usage. Keep
        // encoding the existing key so earlier versions can read new caches.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            quotaSchema = try c.decodeIfPresent(Int.self, forKey: .quotaSchema)
            quotaWork = try c.decodeIfPresent([CodexWorkReceipt].self, forKey: .quotaWork)
            billingSchema = try c.decode(Int.self, forKey: .billingSchema)
            providerExecutionSchema = try c.decodeIfPresent(Int.self, forKey: .providerExecutionSchema)
            identity = try c.decode(LedgerFileIdentity.self, forKey: .identity)
            modified = try c.decode(Date.self, forKey: .modified)
            offset = try c.decode(Int.self, forKey: .offset)
            appendWitness = try c.decodeIfPresent(Data.self, forKey: .appendWitness)
            revision = try c.decode(Int.self, forKey: .revision)
            hasRecords = try c.decode(Bool.self, forKey: .hasRecords)
            events = try c.decode([Row].self, forKey: .events)
            fallback = hasRecords && !events.isEmpty ? [] : try c.decode([Row].self, forKey: .fallback)
            titles = try c.decode([String: String].self, forKey: .titles)
            promptRanges = try c.decode([String: Range<Int>].self, forKey: .promptRanges)
            harness = try c.decodeIfPresent(HarnessState.self, forKey: .harness)
            codex = try c.decodeIfPresent(CodexState.self, forKey: .codex)
            execution = try c.decode(ExecutionLedger.self, forKey: .execution)
            compactions = try c.decode([Compaction].self, forKey: .compactions)
            costStates = try c.decode([CostState].self, forKey: .costStates)
            errors = try c.decode([ApiError].self, forKey: .errors)
            limitHits = try c.decode([LimitHit].self, forKey: .limitHits)
            quota = try c.decode([CodexQuota].self, forKey: .quota)
            chatGPTByAccount = try c.decodeIfPresent([String: CodexQuota].self, forKey: .chatGPTByAccount)
        }

        func restore(path: String) -> FileParse {
            var p = FileParse(modified: modified, size: Int(identity.bytes))
            p.quotaSchemaCurrent = quotaSchema == Self.currentQuotaSchema
            p.indexIdentity = identity; p.fromIndex = true
            p.appendWitness = appendWitness
            p.revision = revision; p.offset = offset
            p.events = events.map { $0.restore(path, identity: identity) }; p.fallback = fallback.map { $0.restore(path, identity: identity) }
            p.hasRecords = hasRecords; p.titles = titles; p.promptRanges = promptRanges
            p.quotaWork = quotaWork ?? []
            p.harness = harness
            p.codex = codex
            p.execution = execution; p.executionFingerprint = execution.fingerprint
            p.compactions = compactions; p.costStates = costStates; p.errors = errors
            p.limitHits = limitHits; p.quotaHistory = quota
            p.chatGPTByAccount = chatGPTByAccount ?? [:]
            return p
        }
    }

    func read(path: String, kind: Client, identity: LedgerFileIdentity?) -> FileParse? {
        guard let data = try? Data(contentsOf: file(path, kind: kind), options: .mappedIfSafe), data.count > 32 else { return nil }
        let payload = data.dropFirst(32)
        guard SHA256.hash(data: payload).elementsEqual(data.prefix(32)),
              let entry = try? JSONDecoder().decode(Entry.self, from: payload),
              entry.billingSchema == 2 || (kind != .codex && entry.billingSchema == 1),
              entry.providerExecutionSchema == 2,
              identity == nil || kind != .codex || entry.quotaSchema == Entry.currentQuotaSchema,
              kind != .codex || entry.codex?.waits?.needsQuestionReplay != true,
              kind != .harness || entry.harness != nil,
              identity == nil || identity == entry.identity else { return nil }
        // Only legacy child/fork indexes can contain replayed parent events.
        // Keep all unrelated indexes usable after an upgrade.
        if kind == .codex, entry.codex?.history == nil, let owner = entry.codex?.sessionId,
           let thread = entry.execution.threads[owner], thread.parentID != nil || thread.forkParentID != nil {
            return nil
        }
        return entry.restore(path: path)
    }

    func recentWrite(path: String, kind: Client) -> Bool {
        guard let mtime = try? file(path, kind: kind).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
        return Date().timeIntervalSince(mtime) < 600
    }

    func write(_ parse: FileParse, path: String, kind: Client, identity: LedgerFileIdentity) {
        guard let encoded = try? JSONEncoder().encode(Entry(parse, identity: identity)) else { return }
        var data = Data(SHA256.hash(data: encoded))
        data.append(encoded)
        save(data, to: file(path, kind: kind))
    }

    @discardableResult
    private func save(_ data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    private struct Stamp: Codable {
        let config: LoadConfig
        let at: Date
        // File identities in entries are hashed. Keep a local catalogue so a missing
        // directory can be restored without scanning unrelated accounts or clients.
        let locations: [String: [String]]?
    }

    func previousLocations() -> [String: [String]] {
        guard let data = try? Data(contentsOf: directory.appending(path: "last-scan")),
              let marker = try? JSONDecoder().decode(Stamp.self, from: data) else { return [:] }
        return marker.locations ?? [:]
    }
    func previousScan(config: LoadConfig) -> Date? {
        guard let data = try? Data(contentsOf: directory.appending(path: "last-scan")),
              let marker = try? JSONDecoder().decode(Stamp.self, from: data), marker.config == config else { return nil }
        return marker.at
    }

    func finish(config: LoadConfig, at date: Date, keeping paths: Set<String>, locations: [String: [String]] = [:]) {
        guard let data = try? JSONEncoder().encode(Stamp(config: config, at: date, locations: locations)) else { return }
        guard save(data, to: directory.appending(path: "last-scan")) else { return }
        // An index is exclusive to one application/configuration. Disabled or deleted sources must disappear.
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in urls where url.pathExtension == "entry" && !paths.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func entryName(_ path: String, kind: Client) -> String { file(path, kind: kind).lastPathComponent }
}

enum StartupTrace {
    static let start = ProcessInfo.processInfo.systemUptime
    static func mark(_ phase: String) {
        guard let path = ProcessInfo.processInfo.environment["TOKENLENS_STARTUP_TRACE"] else { return }
        let origin = start
        let elapsed = phase == "boot" ? 0 : ProcessInfo.processInfo.systemUptime - origin
        let line = String(format: "%@ %.6f\n", phase, elapsed)
        let url = URL(fileURLWithPath: path)
        if phase == "boot" { try? Data(line.utf8).write(to: url, options: .atomic); return }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
