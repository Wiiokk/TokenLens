import Foundation
import CoreServices
import CryptoKit

/// A spawned transcript can replay parent messages with brand new timestamps,
/// including a synthetic abort for the still-running parent. The first header
/// describes the new log. Never let a second header reset that boundary.
struct CodexHistoryBoundary: Codable, Sendable {
    let firstOwnedOrdinal: Int
    private let legacySpawn: Date?
    private var inheritedTurn: String?

    init(header: [String: Any], created: Date?) {
        let raw = header["subagent_history_start_ordinal"] as? NSNumber
        if let raw, CFGetTypeID(raw) != CFBooleanGetTypeID(), let n = raw as? Int, n > 0 {
            firstOwnedOrdinal = n
        } else { firstOwnedOrdinal = 0 }
        let fork = header["forked_from_id"] is String || header["parent_thread_id"] is String
        legacySpawn = fork && firstOwnedOrdinal == 0 ? created : nil
    }

    func includes(_ envelope: [String: Any]) -> Bool {
        guard firstOwnedOrdinal > 0, let ordinal = envelope["ordinal"] as? Int else { return true }
        return ordinal >= firstOwnedOrdinal
    }

    mutating func includesEvent(_ payload: [String: Any]) -> Bool {
        // Old forks may omit ordinals. Only suppress positively identified
        // inherited lifecycle markers, never an unscoped cost or a new turn.
        guard let legacySpawn, let turn = payload["turn_id"] as? String,
              let kind = payload["type"] as? String,
              kind == "task_started" || kind == "task_complete" || kind == "turn_aborted" else { return true }
        if let seconds = payload["started_at"] as? Double, seconds > 0,
           seconds < legacySpawn.timeIntervalSince1970.rounded(.down) {
            inheritedTurn = turn
            return false
        }
        if kind == "task_started" { inheritedTurn = nil }
        return inheritedTurn != turn
    }
}

/// Codex parse state that has to survive between incremental reads of the same file.
struct CodexState: Sendable, Codable {
    var waits: CodexWaitState?
    var sessionId: String?
    var cwd: String?
    var model = "gpt-unknown"
    var firstModel: String?
    var providerHint: Vendor = .openai
    var quota: CodexQuota?
    var quotaOwner: CodexQuotaOwner?
    var currentTurnID: String?
    var currentThreadID: String?
    var currentContextWindow: Int?
    var history: CodexHistoryBoundary?

    mutating func owns(_ envelope: [String: Any], type: String?, payload: [String: Any], at date: Date?) -> Bool {
        if type == "session_meta", sessionId == nil, history == nil {
            history = CodexHistoryBoundary(header: payload, created: date)
            return true
        }
        guard history?.includes(envelope) != false else { return false }
        return type != "event_msg" || history?.includesEvent(payload) != false
    }
}

/// Everything parsed out of one transcript file. Transcripts are append-only JSONL,
/// so a grown file is read from `offset` (the end of the last complete line) instead of from the start.
struct FileParse: Sendable {
    var modified: Date
    var quotaSchemaCurrent = true
    var size: Int
    /// Changes on full rereads and edits to an already-counted response.
    var revision = 0
    var indexIdentity: LedgerFileIdentity?
    /// A growing Codex JSONL can have a proven prefix without a persistable whole-file identity.
    var quotaPrefixIdentity: LedgerFileIdentity?
    var quotaPrefixHash: SHA256?
    var fromIndex = false
    var appendWitness: Data?
    var quotaHistory: [CodexQuota] = []
    var quotaWork: [CodexWorkReceipt] = []
    // Keep chat snapshots separate from the Codex timeline. An empty key denotes an unidentified account.
    var chatGPTByAccount: [String: CodexQuota] = [:]
    var offset = 0
    var events: [(key: String, event: UsageEvent)] = []
    /// Codex running-total events, used only when the file has no per-response records.
    var fallback: [(key: String, event: UsageEvent)] = []
    var hasRecords = false
    var titles: [String: String] = [:]
    var prompts: [String: String] = [:]
    var promptRanges: [String: Range<Int>] = [:]
    var codex: CodexState?
    var execution = ExecutionLedger()
    var executionFingerprint = ""
    var claude: ClaudeState?
    var antigravitySession: String?
    var antigravityTurnID: String?
    var harness: HarnessState?
    var compactions: [Compaction] = []
    var costStates: [CostState] = []
    var errors: [ApiError] = []
    var limitHits: [LimitHit] = []

    /// Confirm every byte that contributed to these rows, allowing the unparsed suffix to grow.
    /// The descriptor and the path must still identify the same file when verification finishes.
    func verifiedQuotaPrefix(at url: URL, identity: LedgerFileIdentity) -> LedgerFileIdentity? {
        guard let expected = quotaPrefixHash, offset > 0, Int64(offset) <= identity.bytes,
              let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        var info = stat()
        guard fstat(input.fileDescriptor, &info) == 0, info.st_dev == identity.device, info.st_ino == identity.inode,
              info.st_size >= identity.bytes else { return nil }
        var hash = SHA256()
        var remaining = offset
        while remaining > 0 {
            guard !Task.isCancelled, let data = try? input.read(upToCount: min(512 * 1024, remaining)),
                  !data.isEmpty else { return nil }
            hash.update(data: data)
            remaining -= data.count
        }
        guard hash.finalize() == expected.finalize(), let end = LedgerFileIdentity(url),
              end.device == identity.device, end.inode == identity.inode, end.bytes >= info.st_size else { return nil }
        guard end.bytes > info.st_size || (end.changed == info.st_ctimespec.tv_sec && end.nanoseconds == info.st_ctimespec.tv_nsec) else { return nil }
        return end
    }
}

/// Claude Code parse state carried across incremental reads.
struct ClaudeState: Sendable {
    var execution = ClaudeExecution()
    var pendingRequest: Date?
    var lastTimestamp: Date?
    var lastModel: (session: String, model: String)?
    var pendingSummary: (session: String, date: Date, chars: Int)?
    // Content blocks can be interleaved with other requests or replayed on resume.
    var responses: [String: (index: Int, started: Date?)] = [:]
    var blockIDs: Set<String> = []
}

/// Checks against Claude Code's own running totals (`cost-state`), one per conversation file.
/// Continued sessions copy the history into a new file, so copies with identical totals count once.
struct Reconciliation: Sendable {
    /// One model's reported totals across the checked conversations.
    struct ModelTotal: Sendable {
        var tokens = [0, 0, 0, 0] // input, output, cacheRead, cacheWrite
        var searches = 0
        var reportedUSD = 0.0
    }

    var sessions = 0
    var reportedUSD = 0.0
    var reportedTokens = 0
    /// Tokens of the responses written to the same files after each conversation started.
    var loggedTokens = 0
    var models: [String: ModelTotal] = [:]
    var hiddenTokens = 0
    var compactions = 0
    var estimated = 0
    /// Share of Claude Code's tokens that appear as logged responses; the rest is rebuilt as hidden usage.
    var coverage: Double { reportedTokens > 0 ? Double(loggedTokens) / Double(reportedTokens) : 0 }
}

/// One folder a source is read from, with what was found there.
struct ScanLocation: Sendable, Identifiable {
    let label: String
    let path: String
    var exists = false
    var discovered = 0
    var files = 0
    var compressed = 0
    var skipped = 0
    var failed = 0
    var duplicates = 0
    var events = 0
    var latest: Date?
    var id: String { label + path }
}

struct SourceStatus: Sendable, Identifiable {
    let client: Client
    let root: String
    var enabled: Bool
    var exists = false
    var files = 0
    var events = 0
    var today = 0
    var latest: Date?
    var note: String?
    var locations: [ScanLocation] = []
    var failed: Int { locations.reduce(0) { $0 + $1.failed } }
    var id: String { client.rawValue }
}

struct LoadConfig: Sendable, Equatable, Codable {
    var claudeEnabled: Bool
    var claudePath: String
    var claudeExtra: [String] = []
    var codexEnabled: Bool
    var codexPath: String
    var codexArchived: Bool
    var harnessEnabled: Bool
    var harnessPath: String
    var chatEnabled = false
    var antigravityEnabled = false
    var antigravityPath = SourceLocator.home + "/.gemini"
    var chatScope: String?

    /// Every folder a change should trigger a reload for. A folder that doesn't exist yet is watched through
    /// its nearest existing parent so it is noticed when it appears; the home folder itself would be too noisy.
    var watchedPaths: [String] { watchPlan.paths }

    var watchPlan: LedgerWatchPlan {
        var paths: [String] = []
        if claudeEnabled {
            paths += SourceLocator.claudeRoots(self).map(\.path)
            paths += [SourceLocator.desktopSessions, SourceLocator.coworkRoot]
        }
        if codexEnabled {
            for root in SourceLocator.codexRoots(self) { paths += [root + "/sessions", root + "/archived_sessions"] }
        }
        if harnessEnabled { paths.append(SourceLocator.harnessSessions(self)) }
        if antigravityEnabled {
            for product in AntigravityFiles.products(antigravityPath) {
                paths += ["brain", "tokenlens-usage"].map { product.url.appending(path: $0).path }
            }
        }
        if chatEnabled, let chat = ChatLedger(scope: chatScope) { paths.append(chat.directory.path) }
        return LedgerWatchPlan(directories: paths.map(SourceLocator.resolved))
    }
}

/// Where each tool can keep its records, beyond the folder set in Settings.
enum SourceLocator {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let appSupport = home + "/Library/Application Support/Claude"
    static let desktopSessions = appSupport + "/claude-code-sessions"
    static let coworkRoot = appSupport + "/local-agent-mode-sessions"

    /// Apps opened from the Dock don't inherit the shell's variables, so launchd is asked as well. Asked once.
    private static let environment: [String: String] = {
        var out: [String: String] = [:]
        for name in ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "DSH_HOME"] {
            if let v = ProcessInfo.processInfo.environment[name], !v.isEmpty { out[name] = v; continue }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["getenv", name]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { continue }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let v = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { out[name] = v }
        }
        return out
    }()

    static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath().path
    }

    static func nearestExisting(_ resolvedPath: String) -> String? {
        var current = resolvedPath
        while current != "/", current != home {
            if FileManager.default.fileExists(atPath: current) { return current }
            current = (current as NSString).deletingLastPathComponent
        }
        return nil
    }

    private static func unique(_ roots: [(label: String, path: String)]) -> [(label: String, path: String)] {
        var seen = Set<String>()
        return roots.compactMap { root in
            let path = resolved(root.path)
            return seen.insert(path).inserted ? (root.label, path) : nil
        }
    }

    /// The configured folder, the standard ones, `$CLAUDE_CONFIG_DIR`, then folders the user added.
    static func claudeRoots(_ config: LoadConfig) -> [(label: String, path: String)] {
        var roots: [(label: String, path: String)] = [(tr("主目录"), config.claudePath), (tr("默认位置"), home + "/.claude/projects"),
                                                      (tr("XDG 位置"), home + "/.config/claude/projects")]
        if let dir = environment["CLAUDE_CONFIG_DIR"] { roots.append(("CLAUDE_CONFIG_DIR", dir + "/projects")) }
        roots += config.claudeExtra.map { (tr("自定义"), $0) }
        return unique(roots)
    }

    /// Cowork keeps each task's Claude Code home at `<account>/<org>/local_<id>/.claude/projects`.
    static func coworkProjectRoots() -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        for account in (try? fm.contentsOfDirectory(atPath: coworkRoot)) ?? [] where account != "skills-plugin" {
            let accountPath = coworkRoot + "/" + account
            for org in (try? fm.contentsOfDirectory(atPath: accountPath)) ?? [] {
                let orgPath = accountPath + "/" + org
                for task in (try? fm.contentsOfDirectory(atPath: orgPath)) ?? [] where task.hasPrefix("local_") {
                    let projects = orgPath + "/" + task + "/.claude/projects"
                    if fm.fileExists(atPath: projects) { out.append(projects) }
                }
            }
        }
        return out
    }

    static func harnessSessions(_ config: LoadConfig) -> String {
        let configured = resolved(config.harnessPath)
        let root = configured == resolved(home + "/.dsh") ? environment["DSH_HOME"].map(resolved) ?? configured : configured
        let url = URL(fileURLWithPath: root)
        return url.lastPathComponent == "sessions" ? root : url.appending(path: "sessions").path
    }

    static func codexRoots(_ config: LoadConfig) -> [String] {
        var roots = [config.codexPath, home + "/.codex"]
        if let dir = environment["CODEX_HOME"] { roots.append(dir) }
        return unique(roots.map { ("", $0) }).map(\.path)
    }
}

struct LoadResult: Sendable {
    var execution = ExecutionLedger()
    var events: [UsageEvent]
    var metas: [String: SessionMeta]
    var cache: [String: FileParse]
    var sources: [SourceStatus]
    var compactions: [Compaction]
    var errors: [ApiError]
    var limitHits: [LimitHit]
    var plan: ClaudePlan
    var claudeProfile: ClaudePlan.Profile?
    var quotaLog: CodexQuotaLog
    var codexQuota: CodexQuota? { quotaLog.reports(direct: nil).first { $0.id == "codex" }?.snapshot }
    var chatGPTQuota: CodexQuota? { quotaLog.reports(direct: nil).first { $0.id == "chatgpt" }?.snapshot }
    var quotaHistory: [QuotaReading] { quotaLog.history(direct: []) }
    var planSamples: [PlanSample]
    var subscriptionStart: Date?
    var reconciliation: Reconciliation
    /// Cheap fingerprint of the merged data; unchanged means nothing to redraw.
    var signature: String
    var recentWork: [WorkReply] = []
}

/// Reads Claude Code (~/.claude/projects/**/*.jsonl and Cowork tasks), Codex (~/.codex/sessions, archived_sessions),
/// DeepSeek Harness (~/.dsh/sessions/**/session.v4.jsonl.zstd) transcripts and the synced Claude chat ledger.
enum UsageLoader {
    /// Sort compact keys instead of repeatedly moving the whole request
    /// (including its usage breakdown and references). Apply each cycle once.
    static func orderEvents(_ events: inout [UsageEvent]) {
        guard events.count > 1 else { return }
        if events.count < 256 {
            events.sort { $0.date == $1.date ? $0.recordID < $1.recordID : $0.date < $1.date }
            return
        }
        var order = events.indices.map { (date: events[$0].date, source: $0) }
        order.sort { a, b in
            if a.date != b.date { return a.date < b.date }
            return events[a.source].recordID < events[b.source].recordID
        }
        for start in order.indices where order[start].source != start {
            var i = start
            while order[i].source != start {
                let next = order[i].source
                events.swapAt(i, next)
                order[i].source = i
                i = next
            }
            order[i].source = i
        }
    }

    static func load(config: LoadConfig, cache old: [String: FileParse], codexRoots: [String]? = nil,
                     index: LedgerIndex? = nil, mode: LedgerIndex.Mode = .refresh,
                     receiptStore: SearchReceiptStore = .standard, progress: HUDReadProgress? = nil) -> LoadResult {
        var cache: [String: FileParse] = [:]
        var owner: [String: Client] = [:]

        var claude = SourceStatus(client: .claudeCode, root: config.claudePath, enabled: config.claudeEnabled)
        var codex = SourceStatus(client: .codex, root: config.codexPath, enabled: config.codexEnabled)
        var harness = SourceStatus(client: .harness, root: config.harnessPath, enabled: config.harnessEnabled)
        var antigravity = SourceStatus(client: .antigravity, root: config.antigravityPath, enabled: config.antigravityEnabled)
        let chatDirectory = ChatLedger(scope: config.chatScope)?.directory
        var chat = SourceStatus(client: .chat, root: (chatDirectory ?? ChatLedger.root).path, enabled: config.chatEnabled)
        var codexTitles: [String: String] = [:]
        var targets: [(url: URL, modified: Date, size: Int, kind: Client)] = []
        var targetBytes: Int64 = 0
        var oldestLog: Date?
        var seenFiles = Set<String>()
        var locationOf: [String: String] = [:]
        var quotaSource: [String: String] = [:]
        var previousLocations: [String: [String]]?
        var unavailable = Set<String>()

        let zstd = config.codexArchived || config.harnessEnabled ? Zstd.binary : nil

        /// Adds one folder's files; a file reachable from two roots is read once, under the first.
        func add(_ status: inout SourceStatus, label: String, path: String, suffixes: [String],
                 roots: [String]? = nil, selected: [(URL, Date, Int)]? = nil) {
            progress?.discovering(status.client)
            let resolvedQuotaRoot = status.client == .codex ? SourceLocator.resolved((path as NSString).deletingLastPathComponent) : ""
            var location = ScanLocation(label: label, path: path)
            var directory: ObjCBool = false
            location.exists = FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
            var complete = location.exists && FileManager.default.isReadableFile(atPath: path)
            for root in roots ?? [path] {
                let url = URL(fileURLWithPath: root, isDirectory: true)
                let candidates = selected ?? files(under: url, suffixes: suffixes, complete: &complete)
                let current = status.client == .harness ? HarnessParser.currentFiles(candidates) : candidates
                for found in current where seenFiles.insert(found.0.path).inserted {
                    location.discovered += 1
                    if isCompressed(found.0) {
                        location.compressed += 1
                        if status.client == .codex && !config.codexArchived || zstd == nil {
                            location.skipped += 1
                            continue
                        }
                    }
                    targets.append((found.0, found.1, found.2, status.client))
                    targetBytes += Int64(max(0, found.2))
                    oldestLog = min(oldestLog ?? found.1, found.1)
                    owner[found.0.path] = status.client
                    locationOf[found.0.path] = location.id
                    if status.client == .codex { quotaSource[found.0.path] = resolvedQuotaRoot }
                }
            }
            // A missing configured directory is different from an accessible directory
            // with individual files removed. Never resurrect explicitly deleted files.
            if !complete {
                let key = status.client.rawValue + "|" + location.id
                var prior = old.keys.filter { $0.hasPrefix(path + "/") }
                if prior.isEmpty, let index {
                    if previousLocations == nil { previousLocations = index.previousLocations() }
                    prior = previousLocations?[key] ?? []
                }
                for file in prior where !seenFiles.contains(file) {
                    if status.client == .codex && !config.codexArchived && isCompressed(URL(fileURLWithPath: file)) { continue }
                    guard let restored = old[file] ?? index?.read(path: file, kind: status.client, identity: nil) else { continue }
                    cache[file] = restored
                    seenFiles.insert(file)
                    owner[file] = status.client
                    locationOf[file] = location.id
                    if status.client == .codex { quotaSource[file] = resolvedQuotaRoot }
                }
                if !prior.isEmpty || location.exists {
                    unavailable.insert(location.id)
                    location.failed += 1
                }
            }
            status.exists = status.exists || location.exists
            status.locations.append(location)
        }

        if config.claudeEnabled {
            for root in SourceLocator.claudeRoots(config) {
                add(&claude, label: root.label, path: root.path, suffixes: [".jsonl"])
            }
            add(&claude, label: tr("Cowork 任务"), path: SourceLocator.coworkRoot, suffixes: [".jsonl"],
                roots: SourceLocator.coworkProjectRoots())
        }
        if config.codexEnabled {
            let suffixes = [".jsonl", ".jsonl.zst", ".jsonl.zstd"]
            for root in codexRoots ?? SourceLocator.codexRoots(config) {
                codexTitles.merge(CodexParser.threadNames(URL(fileURLWithPath: root + "/session_index.jsonl"))) { a, _ in a }
                add(&codex, label: tr("会话"), path: root + "/sessions", suffixes: suffixes)
                add(&codex, label: tr("归档"), path: root + "/archived_sessions", suffixes: suffixes)
            }
            if codex.locations.contains(where: { $0.skipped > 0 }) {
                codex.note = config.codexArchived ? tr("读取压缩会话需要 zstd") : tr("可在数据源设置中开启压缩会话")
            }
        }
        if config.harnessEnabled {
            let root = SourceLocator.harnessSessions(config)
            add(&harness, label: tr("会话"), path: root, suffixes: [".jsonl", ".jsonl.zstd", ".jsonl.zst"])
            if harness.locations.contains(where: { $0.skipped > 0 }) { harness.note = tr("读取压缩会话需要 zstd") }
        }
        if config.antigravityEnabled {
            for product in AntigravityFiles.products(config.antigravityPath) {
                add(&antigravity, label: product.label, path: product.url.path, suffixes: [],
                    selected: AntigravityFiles.records(in: product.url))
            }
        }
        if config.chatEnabled, let chatDirectory {
            add(&chat, label: tr("同步账本"), path: chatDirectory.path, suffixes: [".jsonl"])
        }

        progress?.beginFiles(count: targets.count, bytes: targetBytes, oldestLog: oldestLog, cached: mode == .previous)
        // Files are independent: parse them across cores.
        var parsed = [FileParse?](repeating: nil, count: targets.count)
        let lock = NSLock()
        let largeFileSlots = DispatchSemaphore(value: 3)
        let knownTitles = Set(codexTitles.keys)
        DispatchQueue.concurrentPerform(iterations: targets.count) { i in
            let t = targets[i]
            let p = autoreleasepool {
                indexedParse(url: t.url, modified: t.modified, size: t.size, old: old[t.url.path],
                             kind: t.kind, zstd: zstd, slots: largeFileSlots, index: index, mode: mode, knownTitles: knownTitles)
            }
            lock.lock()
            parsed[i] = p
            lock.unlock()
            progress?.checked(bytes: t.size, modified: t.modified, client: t.kind,
                              project: p?.events.last?.event.project ?? p?.fallback.last?.event.project)
        }
        progress?.organizing()
        var failedByLocation: [String: Int] = [:]
        var projectedCount = 0
        for (i, t) in targets.enumerated() {
            let path = t.url.path
            if let p = parsed[i] {
                cache[path] = p
                projectedCount += t.kind == .codex && !p.hasRecords ? p.fallback.count : p.events.count
            } else {
                failedByLocation[locationOf[path] ?? "", default: 0] += 1
                // A cold launch can also encounter a temporarily locked file.
                cache[path] = old[path] ?? index?.read(path: path, kind: t.kind, identity: nil)
            }
        }

        // Merge: the same API response can be logged on several lines (and files), count it once.
        var seen = Set<String>()
        var events: [UsageEvent] = []
        seen.reserveCapacity(projectedCount)
        events.reserveCapacity(projectedCount)
        var metas: [String: SessionMeta] = [:]
        var perClient: [Client: (files: Int, events: Int, today: Int, latest: Date?)] = [:]
        var duplicatesByLocation: [String: Int] = [:]
        var perLocation: [String: (files: Int, events: Int, latest: Date?)] = [:]
        let startOfToday = Calendar.current.startOfDay(for: .now)
        var execution = ExecutionLedger()
        var compactions: [Compaction] = []
        var errors: [ApiError] = []
        var limitHits: [LimitHit] = []
        var revisions = Hasher()
        let selectedRoot = SourceLocator.resolved(config.codexPath)
        var quotaLog = CodexQuotaLog(root: selectedRoot)
        let antigravityFiles = cache.keys.filter { owner[$0] == .antigravity }
        let workspaces = AntigravityWorkspace.directories(for: antigravityFiles)
        let captures = antigravityFiles.filter(AntigravityFiles.isCapture).sorted()
        var captured: [String: UsageEvent] = [:]
        for path in captures {
            for (key, event) in cache[path]!.events { captured[key] = event }
        }
        // Prefer the transcript's recorded date and model when the same step was also captured live.
        let capturePaths = Set(captures)
        let ordered = captures.isEmpty ? cache.keys.sorted() : cache.keys.filter { !capturePaths.contains($0) }.sorted() + captures
        let receipts = Dictionary(grouping: (try? receiptStore.links())?.values.map { $0 } ?? [],
                                  by: \.recordID)
        progress?.merging(count: ordered.count)
        for path in ordered {
            let file = cache[path]!
            if quotaSource[path] == selectedRoot {
                quotaLog.observeFile(path, modified: file.modified)
                for item in file.quotaWork where item.work.date >= startOfToday.addingTimeInterval(-48 * 3600) {
                    quotaLog.work.add(item)
                }
                if let owner = file.codex?.quotaOwner { quotaLog.recordUsage(account: owner.account, at: owner.lastUsage) }
                if file.quotaSchemaCurrent {
                    for quota in file.quotaHistory { quotaLog.add(quota) }
                    for quota in file.chatGPTByAccount.values { quotaLog.add(quota) }
                    if let quota = file.codex?.quota { quotaLog.add(quota) }
                }
            }
            revisions.combine(path)
            revisions.combine(file.revision)
            revisions.combine(file.indexIdentity)
            revisions.combine(file.events.count)
            revisions.combine(file.fallback.count)
            revisions.combine(file.costStates.count)
            revisions.combine(file.codex?.firstModel)
            revisions.combine(file.executionFingerprint)
            execution.merge(file.execution, resolveOwners: false)
            let client = owner[path] ?? .claudeCode
            var stat = perClient[client] ?? (0, 0, 0, nil)
            stat.files += 1
            var place = perLocation[locationOf[path] ?? ""] ?? (0, 0, nil)
            place.files += 1
            let workspace = workspaces[path]
            if let workspace { revisions.combine(workspace) }
            let rows = client == .codex && !file.hasRecords ? file.fallback : file.events
            let firstModel = file.codex?.firstModel
            for (key, raw) in rows {
                guard seen.insert(key).inserted else {
                    duplicatesByLocation[locationOf[path] ?? "", default: 0] += 1
                    continue
                }
                var event = raw
                event.recordID = key
                if let links = receipts[key] {
                    var web = event.deepSeekWeb ?? DeepSeekWebUsage()
                    for link in links {
                        if link.receipt.operation == .search { web.directSearches += 1 } else { web.directFetches += 1 }
                    }
                    event.deepSeekWeb = web
                    if web.unverified > 0 {
                        let observed = max(web.modelAttempts, web.modelCalls) + web.directCalls
                        event.webCalls = max(event.webCalls, observed)
                    } else {
                        event.webCalls += web.directCalls
                    }
                    revisions.combine(web.directSearches)
                    revisions.combine(web.directFetches)
                }
                if client == .antigravity {
                    if let extra = captured[key] { AntigravityParser.enrich(&event, from: extra) }
                    if let workspace {
                        event.projectDirectory = workspace
                        event.project = projectName(cwd: workspace)
                    }
                }
                // Codex records logged before the first turn_context belong to the file's first model.
                if event.model == "gpt-unknown", let firstModel {
                    event.model = firstModel
                    event.vendor = Vendor.detect(model: firstModel, hint: file.codex?.providerHint)
                }
                events.append(event)
                stat.events += 1
                if event.date >= startOfToday { stat.today += 1 }
                stat.latest = max(stat.latest ?? event.date, event.date)
                place.events += 1
                place.latest = max(place.latest ?? event.date, event.date)
                if metas[event.sessionId]?.file == nil { metas[event.sessionId, default: SessionMeta()].file = path }
            }
            progress?.checked(bytes: 0, modified: file.modified, client: client, project: rows.last?.event.project)
            perClient[client] = stat
            perLocation[locationOf[path] ?? ""] = place
            compactions += file.compactions
            errors += file.errors
            limitHits += file.limitHits
            for (sid, title) in file.titles { metas[sid, default: SessionMeta()].title = title }
            for (sid, prompt) in file.prompts where metas[sid]?.firstPrompt == nil {
                metas[sid, default: SessionMeta()].firstPrompt = prompt
            }
        }
        execution.resolveCompactionOwners()
        progress?.organizing()
        for (sid, title) in codexTitles { metas[sid, default: SessionMeta()].title = title }
        // The desktop app's session list has the title you see there, including later renames.
        if config.claudeEnabled {
            for (sid, title) in DesktopTitles.load() where metas[sid] != nil { metas[sid]?.title = title }
        }
        let claudeFiles = cache.filter { owner[$0.key] == .claudeCode }
        let (hidden, reconciliation) = HiddenUsage.reconstruct(files: claudeFiles)
        for (key, raw) in hidden where seen.insert(key).inserted {
            var event = raw
            event.recordID = key
            events.append(event)
        }
        orderEvents(&events)
        var seenCompactions = Set<String>()
        compactions = compactions.filter { seenCompactions.insert($0.id).inserted }.sorted { $0.date < $1.date }
        errors = ApiError.unique(errors)

        var sources: [SourceStatus] = []
        for var s in [codex, claude, chat, harness, antigravity] {
            if let stat = perClient[s.client] {
                s.files = stat.files
                s.events = stat.events
                s.today = stat.today
                s.latest = stat.latest
            }
            for i in s.locations.indices {
                let id = s.locations[i].id
                s.locations[i].failed += failedByLocation[id, default: 0]
                s.locations[i].duplicates = duplicatesByLocation[id, default: 0]
                guard let place = perLocation[id] else { continue }
                s.locations[i].files = place.files
                s.locations[i].events = place.events
                s.locations[i].latest = place.latest
            }
            if s.client == .antigravity && s.enabled {
                if s.failed > 0 {
                    s.note = tr("部分日志读取失败，用量覆盖不完整")
                } else if s.events == 0 {
                    s.note = s.files == 0 ? tr("未发现可计量日志；可采集 Antigravity CLI 的逐步用量") : tr("检测到日志，尚无带 Token 计数的已完成步骤")
                }
            }
            if s.locations.contains(where: { unavailable.contains($0.id) }) {
                s.note = tr("目录暂不可用或读取不完整，保留上次可读记录，恢复后自动核对")
            }
            sources.append(s)
        }
        // Session indexes can be renamed independently of the transcript. Hash metadata once
        // per session, so a warm scan does not hash every token record or content block.
        let profile = config.claudeEnabled ? ClaudePlan.profile() : nil
        revisions.combine(profile?.plan)
        revisions.combine(profile?.start)
        revisions.combine(profile?.organization)
        revisions.combine(profile?.accountKey)
        revisions.combine(metas)
        let signature = "\(events.count)|\(events.last?.date.timeIntervalSince1970 ?? 0)|\(revisions.finalize())|\(compactions.count)|\(errors.count)|\(hidden.count)"
        var seenHits = Set<String>()
        limitHits = limitHits.filter { seenHits.insert("\($0.type)|\($0.resetsAt.timeIntervalSince1970)").inserted }
            .sorted { $0.date < $1.date }
        let plan = profile?.plan ?? .api
        if let index, mode != .previous, sources.allSatisfy({ $0.failed == 0 }),
           mode == .rebuild || old.isEmpty || old.count != cache.count ||
           cache.contains(where: { old[$0.key]?.indexIdentity != $0.value.indexIdentity }) {
            let names = Set(cache.keys.compactMap { path in owner[path].map { index.entryName(path, kind: $0) } })
            var locations: [String: [String]] = [:]
            for path in cache.keys {
                guard let client = owner[path], let location = locationOf[path] else { continue }
                locations[client.rawValue + "|" + location, default: []].append(path)
            }
            index.finish(config: config, at: .now, keeping: names, locations: locations)
        }
        // Session and archive files within one root may describe the same account. Missing IDs
        // cannot establish that link. A standalone chat reading does not require a Codex sample.
        quotaLog.work.prepareForLiveUpdates()
        return LoadResult(execution: execution, events: events, metas: metas, cache: cache, sources: sources, compactions: compactions,
                          errors: errors, limitHits: limitHits, plan: plan, claudeProfile: profile,
                          quotaLog: quotaLog,
                          planSamples: config.claudeEnabled ? DesktopPlanHistory.load() : [],
                          subscriptionStart: profile?.start,
                          reconciliation: reconciliation,
                          signature: signature + "|\(limitHits.count)",
                          recentWork: WorkReply.recent(execution, events: events, now: .now))
    }

    private static func isCompressed(_ url: URL) -> Bool {
        url.pathExtension == "zst" || url.pathExtension == "zstd"
    }

    private static func indexedParse(url: URL, modified: Date, size: Int, old: FileParse?, kind: Client,
                                     zstd: String?, slots: DispatchSemaphore, index: LedgerIndex?,
                                     mode: LedgerIndex.Mode, knownTitles: Set<String>) -> FileParse? {
        let outdated = kind == .codex && (old?.quotaSchemaCurrent == false || old?.codex?.waits?.needsQuestionReplay == true)
        let old = outdated ? nil : old
        guard let index, let identity = LedgerFileIdentity(url) else {
            return mode == .previous ? nil : refresh(url, modified: modified, size: size, old: old, kind: kind, zstd: zstd, slots: slots)
        }
        if mode == .refresh, let old, old.indexIdentity == identity { return old }
        if mode != .rebuild && old == nil {
            slots.wait()
            var restored = index.read(path: url.path, kind: kind, identity: mode == .previous ? nil : identity)
            if let p = restored, p.indexIdentity == identity {
                let ranges = p.promptRanges.filter { p.titles[$0.key] == nil && (kind != .codex || !knownTitles.contains($0.key)) }
                restored?.prompts = Self.promptTitles(url: url, kind: kind, ranges: ranges, zstd: zstd)
            }
            slots.signal()
            if let restored { return restored }
        }
        guard mode != .previous else { return nil }
        // A changed disk-restored file is parsed as a unit; the compact index omitted its private content.
        let plainCodex = kind == .codex && !isCompressed(url)
        let size = plainCodex ? Int(identity.bytes) : size
        let priorIdentity = old?.indexIdentity ?? old?.quotaPrefixIdentity
        let incremental = mode == .refresh && old?.fromIndex == false && priorIdentity?.device == identity.device &&
            priorIdentity?.inode == identity.inode && old.map { size > $0.size } == true ? old : nil
        guard var result = refresh(url, modified: modified, size: size, old: incremental, kind: kind, zstd: zstd, slots: slots) else { return nil }
        let inheritedPrefix = result.quotaPrefixIdentity
        result.indexIdentity = nil
        result.quotaPrefixIdentity = nil
        var finished = LedgerFileIdentity(url)
        var retainedIdentity = identity
        if plainCodex, finished != identity || (inheritedPrefix != nil && inheritedPrefix != identity) {
            guard let after = finished, after.device == identity.device, after.inode == identity.inode,
                  after == identity || after.bytes > identity.bytes else { return nil }
            if let verified = result.verifiedQuotaPrefix(at: url, identity: identity) {
                finished = verified
                // Capture a small suffix that arrived during the original parse.
                // If it is still being written, stay on the original prefix path.
                if after == verified, verified.bytes > identity.bytes,
                   let complete = catchUpVerifiedCodex(result, url: url, verified: verified) {
                    result = complete
                    retainedIdentity = verified
                }
            } else {
                // An edit inside the prefix invalidates all inherited rows. Retry a stable
                // generation from the beginning, never persist mixed-generation data.
                guard inheritedPrefix != nil, LedgerFileIdentity(url) == identity,
                      var fresh = refresh(url, modified: modified, size: size, old: nil, kind: kind, zstd: zstd, slots: slots),
                      LedgerFileIdentity(url) == identity else { return nil }
                fresh.revision = result.revision + 1
                result = fresh
                finished = identity
            }
        }
        if finished == retainedIdentity {
            result.indexIdentity = retainedIdentity
            if incremental != nil && index.recentWrite(path: url.path, kind: kind) { return result }
            slots.wait()
            index.write(result, path: url.path, kind: kind, identity: retainedIdentity)
            slots.signal()
        } else if plainCodex {
            // Keep the generation seen by the verifier. If it is still current at
            // the next scan, only the suffix has to be parsed to finish that generation.
            result.quotaPrefixIdentity = finished
        }
        return result
    }

    /// Called only after full prefix verification against a stationary generation.
    /// Read at most one small tail, starting at the last complete row. Never loop
    /// chasing a writer, and never publish a mixture of two file generations.
    static func catchUpVerifiedCodex(_ prefix: FileParse, url: URL, verified: LedgerFileIdentity) -> FileParse? {
        let remaining = Int(verified.bytes) - prefix.offset
        guard verified.bytes > Int64(prefix.size), prefix.offset > 0, prefix.quotaPrefixHash != nil,
              remaining > 0, remaining <= 2 * 1024 * 1024, !Task.isCancelled,
              LedgerFileIdentity(url) == verified,
              let modified = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              Calendar.current.isDate(prefix.modified, inSameDayAs: modified),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(prefix.offset))
            guard let data = try handle.read(upToCount: remaining), data.count == remaining,
                  data.last == 0x0A else { return nil }
            var next = prefix
            consume(data, into: &next, kind: .codex)
            guard next.offset == Int(verified.bytes),
                  let witness = appendWitness(url: url, through: next.offset),
                  LedgerFileIdentity(url) == verified else { return nil }
            next.appendWitness = witness
            next.modified = modified
            next.size = next.offset
            next.executionFingerprint = next.execution.fingerprint
            return next
        } catch { return nil }
    }

    /// A session named from its first prompt needs just that source row. The index keeps byte ranges only.
    private static func promptTitles(url: URL, kind: Client, ranges: [String: Range<Int>], zstd: String?) -> [String: String] {
        guard !ranges.isEmpty else { return [:] }
        let input: FileHandle
        var decoder: Process?
        if isCompressed(url) {
            guard let zstd else { return [:] }
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: zstd); p.arguments = ["-dcq", "--", url.path]
            p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [:] }
            input = pipe.fileHandleForReading; decoder = p
        } else {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return [:] }
            input = handle
        }
        defer {
            try? input.close()
            decoder?.waitUntilExit()
        }
        var result: [String: String] = [:], cursor = 0
        do {
            for (sid, range) in ranges.sorted(by: { $0.value.lowerBound < $1.value.lowerBound }) {
                guard range.lowerBound >= cursor, range.count > 0 else { continue }
                if decoder == nil {
                    try input.seek(toOffset: UInt64(range.lowerBound))
                    cursor = range.lowerBound
                } else {
                    while cursor < range.lowerBound {
                        guard let skip = try input.read(upToCount: min(262144, range.lowerBound - cursor)), !skip.isEmpty else { return result }
                        cursor += skip.count
                    }
                }
                var row = Data()
                while cursor < range.upperBound {
                    guard let chunk = try input.read(upToCount: min(262144, range.upperBound - cursor)), !chunk.isEmpty else { return result }
                    row.append(chunk); cursor += chunk.count
                }
                var parsed = FileParse(modified: .distantPast, size: 0)
                switch kind {
                case .codex:
                    parsed.codex = CodexState(sessionId: sid)
                    CodexParser.parse(row, into: &parsed)
                case .harness:
                    parsed.harness = HarnessState(sessionId: sid)
                    HarnessParser.parse(row, into: &parsed)
                case .claudeCode: ClaudeParser.parse(row, into: &parsed)
                case .chat, .antigravity: break
                }
                result[sid] = parsed.prompts[sid]
            }
        } catch { return result }
        return result
    }

    static func originalDetail(for event: UsageEvent) -> EventDetail? {
        guard let path = event.indexedDetailFile, let identity = event.indexedDetailIdentity else { return event.detail }
        let url = URL(fileURLWithPath: path)
        guard LedgerFileIdentity(url) == identity, let parsed = originalFile(path, kind: event.client),
              LedgerFileIdentity(url) == identity else { return nil }
        return parsed.events.first { $0.key == event.recordID }?.event.detail
    }

    private static let detailSlots = DispatchSemaphore(value: 1)

    static func originalFile(_ path: String, kind: Client) -> FileParse? {
        guard !Task.isCancelled else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate, let size = values.fileSize else { return nil }
        return refresh(url, modified: modified, size: size, old: nil, kind: kind, zstd: Zstd.binary, slots: detailSlots)
    }

    /// Reuses, extends or re-reads one file's parse. Returns nil on failure so callers can report it.
    private static func refresh(_ url: URL, modified: Date, size: Int, old: FileParse?, kind: Client,
                                zstd: String?, slots: DispatchSemaphore) -> FileParse? {
        if let old, old.modified == modified, old.size == size { return old }
        let compressed = isCompressed(url)

        // A chat ledger is rewritten whole (an edited message changes earlier lines), so it is never read from an offset.
        if !compressed, kind != .chat, var p = old, size > p.size, p.offset > 0, p.offset <= size,
           let witness = p.appendWitness, witness == appendWitness(url: url, through: p.offset) {
            guard readPlain(url, from: p.offset, bytes: size - p.offset, slots: slots,
                            consume: { consume($0, into: &p, kind: kind) }) else { return nil }
            if kind == .codex, !Calendar.current.isDate(p.modified, inSameDayAs: modified) {
                let lower = Date.now.addingTimeInterval(-48 * 3600)
                p.quotaWork.removeAll { $0.work.date < lower }
            }
            p.appendWitness = appendWitness(url: url, through: p.offset)
            p.modified = modified
            p.size = size
            if kind != .chat { p.executionFingerprint = p.execution.fingerprint }
            return p
        }

        if kind == .harness, compressed, let zstd, var previous = old, let decoded = previous.harness?.decodedBytes,
           size > previous.size, size - previous.size <= 2 * 1024 * 1024, let identity = LedgerFileIdentity(url),
           let witness = previous.appendWitness, witness == appendWitness(url: url, through: previous.size) {
            slots.wait()
            let frames = HarnessParser.decodeFrames(at: url, from: previous.size, identity: identity,
                                                    limit: 6 * 1024 * 1024, binary: zstd)
            slots.signal()
            if let frames {
                previous.offset = decoded
                consume(frames, into: &previous, kind: .harness)
                previous.harness?.decodedBytes = previous.offset
                previous.offset = 0
                previous.size = size
                previous.modified = modified
                previous.executionFingerprint = previous.execution.fingerprint
                previous.appendWitness = appendWitness(url: url, through: size)
                return previous
            }
        }

        var p = FileParse(modified: modified, size: size)
        if kind == .codex && !compressed { p.quotaPrefixHash = SHA256() }
        if let old { p.revision = old.revision + 1 }
        switch kind {
        case .codex: p.codex = CodexState()
        case .claudeCode: p.claude = ClaudeState()
        case .harness: p.harness = HarnessState()
        case .antigravity: p.antigravitySession = AntigravityFiles.session(for: url)
        case .chat: break
        }
        if compressed {
            guard let zstd else { return nil }
            slots.wait()
            defer { slots.signal() }
            guard Zstd.readLines(url, binary: zstd, consume: { consume($0, into: &p, kind: kind) }) else { return nil }
            if kind == .harness { p.harness?.decodedBytes = p.offset }
            p.offset = 0
            if kind == .harness { p.appendWitness = appendWitness(url: url, through: size) }
        } else {
            guard readPlain(url, from: 0, bytes: size, slots: slots,
                            consume: { consume($0, into: &p, kind: kind) }) else { return nil }
            if kind != .chat { p.appendWitness = appendWitness(url: url, through: p.offset) }
        }
        if kind != .chat { p.executionFingerprint = p.execution.fingerprint }
        return p
    }

    /// Append-only JSONL is the supported fast path. Cover small files fully and sample three
    /// 4 KiB blocks of long prefixes to detect rotations and in-place rewrites at bounded cost.
    /// An explicit full rescan bypasses the witness and rereads the complete source.
    static func appendWitness(url: URL, through count: Int, didRead: (Int) -> Void = { _ in }) -> Data? {
        guard count > 0, let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        let width = min(count, 4 * 1024)
        let offsets = Set([0, (count - width) / 2, count - width]).sorted()
        var hash = SHA256()
        do {
            for start in offsets {
                try input.seek(toOffset: UInt64(start))
                guard let data = try input.read(upToCount: width), data.count == width else { return nil }
                didRead(data.count)
                hash.update(data: data)
            }
            return Data(hash.finalize())
        } catch { return nil }
    }

    /// Parses only complete lines, so a half-written last line is picked up on the next read.
    static func consume(_ data: Data, into p: inout FileParse, kind: Client) {
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return }
        let complete = data[data.startIndex...lastNewline]
        p.quotaPrefixHash?.update(data: complete)
        switch kind {
        case .claudeCode: ClaudeParser.parse(complete, into: &p)
        case .codex: CodexParser.parse(complete, into: &p)
        case .harness: HarnessParser.parse(complete, into: &p)
        case .antigravity: AntigravityParser.parse(complete, into: &p)
        case .chat: ChatLedger.parse(complete, into: &p)
        }
        p.offset += complete.count
    }

    private static func readPlain(_ url: URL, from offset: Int, bytes: Int, slots: DispatchSemaphore,
                                  consume: (Data) -> Void) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let large = bytes > 1024 * 1024
        if large { slots.wait() }
        defer { if large { slots.signal() } }
        do {
            try handle.seek(toOffset: UInt64(offset))
            try JSONLStream.read(handle, consumeFinal: false, byteLimit: bytes, consume: consume)
            return true
        } catch {
            return false
        }
    }

    private static func files(under root: URL, suffixes: [String], complete: inout Bool) -> [(URL, Date, Int)] {
        var visited: Set<String> = [root.path]
        return files(under: root, suffixes: suffixes, visited: &visited, complete: &complete)
    }

    /// Symbolic links are followed once each, so a project folder linked in from elsewhere is still read.
    private static func files(under root: URL, suffixes: [String], visited: inout Set<String>, complete: inout Bool) -> [(URL, Date, Int)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey]
        var failed = false
        defer { if failed { complete = false } }
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, errorHandler: { _, _ in
            failed = true
            return true
        }) else { complete = false; return [] }
        let resourceKeys = Set(keys)
        var out: [(URL, Date, Int)] = []
        func matches(_ url: URL) -> Bool {
            let name = url.lastPathComponent
            return suffixes.contains { name.hasSuffix($0) }
        }
        for case let url as URL in walker {
            let v = try? url.resourceValues(forKeys: resourceKeys)
            if v?.isSymbolicLink == true {
                let target = url.resolvingSymlinksInPath()
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if visited.insert(target.path).inserted {
                        out += files(under: target, suffixes: suffixes, visited: &visited, complete: &complete)
                    }
                } else if matches(url), visited.insert(target.path).inserted {
                    let t = try? target.resourceValues(forKeys: resourceKeys)
                    out.append((target, t?.contentModificationDate ?? .distantPast, t?.fileSize ?? 0))
                }
            } else if matches(url) {
                out.append((url, v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0))
            }
        }
        return out
    }

    static func projectName(cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "未知项目" }
        if cwd.contains("/scratch-workspaces/") { return "无文件夹会话" }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty ? cwd : name
    }

    static func cleanPrompt(_ text: String?) -> String? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, !raw.hasPrefix("<"), !raw.hasPrefix("[Request interrupted"), !raw.hasPrefix("#")
        else { return nil }
        let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? raw
        return String(firstLine.prefix(80))
    }

    static func makeISO() -> (ISO8601DateFormatter, ISO8601DateFormatter) {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (frac, ISO8601DateFormatter())
    }
}

// MARK: - Claude Code

enum ClaudeParser {
    private static let parentMark = Data(#""parentUuid""#.utf8)
    private static let usageMark = Data(#""usage""#.utf8)
    private static let assistantMark = Data(#""type":"assistant""#.utf8)
    private static let titleMark = Data(#""type":"custom-title""#.utf8)
    private static let userMark = Data(#""type":"user""#.utf8)
    private static let requestMark = Data(#""type":"api-request","#.utf8)
    private static let costMark = Data(#""type":"cost-state""#.utf8)
    private static let compactMark = Data(#""subtype":"compact_boundary""#.utf8)
    private static let summaryMark = Data(#""isCompactSummary":true"#.utf8)
    private static let errorMark = Data(#""subtype":"api_error""#.utf8)
    private static let limitMark = Data(#""usage_limit_reached""#.utf8)

    private enum Line { case assistant, title, user, request, cost, compact, summary, error, limit }

    private static func classify(_ line: Data) -> Line? {
        if line.has(assistantMark) {
            // Claude Code writes a synthetic "<synthetic>" reply when a plan limit stops the request.
            if line.has(limitMark) { return .limit }
            return line.has(usageMark) ? .assistant : nil
        }
        if line.has(requestMark) { return .request }
        if line.has(costMark) { return .cost }
        if line.has(compactMark) { return .compact }
        if line.has(errorMark) { return .error }
        if line.has(titleMark) { return .title }
        if line.has(userMark) {
            if line.has(summaryMark) { return .summary }
            return .user
        }
        return nil
    }

    static func parse(_ data: Data, into out: inout FileParse) {
        let (isoFrac, iso) = UsageLoader.makeISO()
        var st = out.claude ?? ClaudeState()
        out.claude = nil
        defer { out.claude = st }
        func date(_ obj: [String: Any]) -> Date? {
            (obj["timestamp"] as? String).flatMap { isoFrac.date(from: $0) ?? iso.date(from: $0) }
        }

        let linkDecoder = JSONDecoder()
        for line in data.jsonLines() {
            guard let kind = classify(line) else {
                // Attachments may sit between a prompt and its answer. Decode only the two IDs.
                if line.has(parentMark), let link = try? linkDecoder.decode(ClaudeExecution.Link.self, from: line) {
                    st.execution.inherit(link.uuid, parent: link.parentUuid)
                }
                continue
            }
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let sid = obj["sessionId"] as? String else { continue }
            st.execution.inherit(obj["uuid"] as? String, parent: obj["parentUuid"] as? String)
            let when = date(obj)
            if let when { st.lastTimestamp = max(st.lastTimestamp ?? when, when) }

            let turnID: String?
            if let when, kind == .user || kind == .assistant {
                turnID = st.execution.observe(obj, session: sid, at: when, ledger: &out.execution)
            } else { turnID = nil }
            switch kind {
            case .title:
                if let t = obj["customTitle"] as? String, !t.isEmpty { out.titles[sid] = t }

            case .request:
                st.pendingRequest = when

            case .limit:
                let params = obj["apiErrorParams"] as? [String: Any]
                guard let when, let info = params?["rate_limit_info"] as? [String: Any] ?? obj["quotaLimits"] as? [String: Any],
                      let resets = info["resetsAt"] as? Double else { continue }
                out.limitHits.append(LimitHit(date: when, type: info["rateLimitType"] as? String ?? "unknown",
                                              resetsAt: Date(timeIntervalSince1970: resets)))

            case .cost:
                guard let at = st.lastTimestamp, let mu = obj["modelUsage"] as? [String: Any] else { continue }
                var usage: [String: [Int]] = [:]
                var searches: [String: Int] = [:]
                var costs: [String: Double] = [:]
                for (model, raw) in mu {
                    guard let u = raw as? [String: Any] else { continue }
                    usage[model] = [u["inputTokens"] as? Int ?? 0, u["outputTokens"] as? Int ?? 0,
                                    u["cacheReadInputTokens"] as? Int ?? 0, u["cacheCreationInputTokens"] as? Int ?? 0]
                    searches[model] = u["webSearchRequests"] as? Int ?? 0
                    costs[model] = u["costUSD"] as? Double ?? 0
                }
                let start = (obj["startTime"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? at
                var cs = CostState(sessionId: sid, at: at, startTime: start,
                                   totalUSD: obj["totalCostUSD"] as? Double ?? 0, usage: usage,
                                   eventIndex: out.events.count)
                cs.compactionCount = out.compactions.count
                cs.searches = searches
                cs.costUSD = costs
                out.costStates.append(cs)

            case .compact:
                guard let when, let meta = obj["compactMetadata"] as? [String: Any] else { continue }
                var c = Compaction(date: when, sessionId: sid, trigger: meta["trigger"] as? String ?? "auto",
                                   preTokens: meta["preTokens"] as? Int ?? 0, postTokens: meta["postTokens"] as? Int ?? 0,
                                   durationMs: meta["durationMs"] as? Int ?? 0, model: st.lastModel?.session == sid ? st.lastModel?.model : nil,
                                   eventIndex: out.events.count)
                if let p = st.pendingSummary, p.session == sid, abs(p.date.timeIntervalSince(when)) < 30 {
                    c.summaryChars = p.chars
                    st.pendingSummary = nil
                }
                out.compactions.append(c)
                if out.execution.threads[sid] == nil {
                    out.execution.threads[sid] = ExecutionThread(id: sid, client: .claudeCode, model: c.model ?? "")
                }
                out.execution.compactions[c.id] = ExecutionCompaction(id: c.id, threadID: sid, date: when)

            case .summary:
                guard let when, let msg = obj["message"] as? [String: Any] else { continue }
                let chars: Int
                if let text = msg["content"] as? String {
                    chars = text.count
                } else if let blocks = msg["content"] as? [[String: Any]] {
                    chars = blocks.reduce(0) { $0 + (($1["text"] as? String)?.count ?? 0) }
                } else { continue }
                // The summary can be written just before or just after its boundary marker.
                if let i = out.compactions.lastIndex(where: { $0.sessionId == sid && $0.summaryChars == nil }),
                   abs(out.compactions[i].date.timeIntervalSince(when)) < 30 {
                    out.compactions[i].summaryChars = chars
                } else {
                    st.pendingSummary = (sid, when, chars)
                }

            case .error:
                guard let when else { continue }
                var text = (obj["error"] as? String) ?? ""
                if let e = obj["error"] as? [String: Any] {
                    text = [e["formatted"], e["message"], e["status"], (e["connection"] as? [String: Any])?["code"]]
                        .compactMap { $0.map { "\($0)" } }.joined(separator: " ")
                }
                out.errors.append(ApiError(date: when, sessionId: sid, category: ApiError.categorize(text), eventID: obj["uuid"] as? String))

            case .user:
                guard out.prompts[sid] == nil, obj["isSidechain"] as? Bool != true, obj["isMeta"] as? Bool != true,
                      let msg = obj["message"] as? [String: Any]
                else { continue }
                var text = msg["content"] as? String
                if text == nil, let blocks = msg["content"] as? [[String: Any]] {
                    text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String
                }
                if let blocks = msg["content"] as? [[String: Any]], blocks.contains(where: { $0["type"] as? String == "tool_result" }) { continue }
                if let p = UsageLoader.cleanPrompt(text) {
                    out.prompts[sid] = p
                    let offset = out.offset + line.startIndex - data.startIndex
                    out.promptRanges[sid] = offset..<(offset + line.count)
                }

            case .assistant:
                guard obj["type"] as? String == "assistant",
                      let msg = obj["message"] as? [String: Any],
                      let usage = msg["usage"] as? [String: Any],
                      let model = msg["model"] as? String, !model.hasPrefix("<"),
                      let when
                else { continue }
                let rowOffset = out.offset + line.startIndex - data.startIndex
                let blockID = obj["uuid"] as? String
                let messageID = msg["id"] as? String ?? blockID ?? "\(sid)#\(rowOffset)"
                let key = "cc|\(messageID)|\(obj["requestId"] as? String ?? "")"
                let response = st.responses[key]
                let old = response.map { out.events[$0.index].event }

                // Each block carries cumulative counts. A resumed transcript can replay an
                // earlier block after the final snapshot. Keep the high-water mark per counter.
                let input = max(old?.input ?? 0, usage["input_tokens"] as? Int ?? 0)
                let output = max(old?.output ?? 0, usage["output_tokens"] as? Int ?? 0)
                let read = max(old?.cacheRead ?? 0, usage["cache_read_input_tokens"] as? Int ?? 0)
                let split = usage["cache_creation"] as? [String: Any]
                let oneHour = max(0, split?["ephemeral_1h_input_tokens"] as? Int ?? 0)
                let fiveMinutes = max(0, split?["ephemeral_5m_input_tokens"] as? Int ?? 0)
                let write = max(old?.cacheWrite ?? 0, usage["cache_creation_input_tokens"] as? Int ?? (oneHour + fiveMinutes))
                let write1h = min(write, max(old?.write1h ?? 0, oneHour))
                guard input > 0 || output > 0 || write > 0 || read > 0 else { continue }

                var event = UsageEvent(
                    date: old?.date ?? when, sessionId: old?.sessionId ?? sid,
                    project: old?.project ?? UsageLoader.projectName(cwd: obj["cwd"] as? String),
                    model: model, vendor: Vendor.detect(model: model, hint: .anthropic), client: .claudeCode,
                    input: input, output: output, write5m: write - write1h, write1h: write1h, cacheRead: read,
                    fast: old?.fast == true || (usage["speed"] as? String) == "fast"
                )
                event.turnID = old?.turnID ?? turnID
                event.projectDirectory = old?.projectDirectory ?? obj["cwd"] as? String
                event.branch = old?.branch ?? (obj["gitBranch"] as? String).flatMap { $0.isEmpty || $0 == "HEAD" ? nil : $0 }
                let thinking = (usage["output_tokens_details"] as? [String: Any])?["thinking_tokens"] as? Int ?? 0
                event.thinking = min(output, max(old?.thinking ?? 0, thinking))
                event.mode = old?.mode ?? .unknown
                event.mode.absorbClaude(obj, message: msg, usage: usage, at: when)
                if event.vendor == .deepseek { event.applyDeepSeekCompatibility(msg, usage: usage) }
                if event.thinking > 0 || (event.mode.thinkingMs ?? 0) > 0 { event.mode.thinking = "enabled" }
                let tools = usage["server_tool_use"] as? [String: Any]
                event.searches = max(old?.searches ?? 0, tools?["web_search_requests"] as? Int ?? 0)
                let fetches = max((old?.webCalls ?? 0) - (old?.searches ?? 0), tools?["web_fetch_requests"] as? Int ?? 0)
                event.webCalls = event.searches + fetches
                if event.vendor == .deepseek && event.webCalls > 0 {
                    var web = DeepSeekWebUsage()
                    web.modelSearches = event.searches
                    web.modelFetches = fetches
                    event.deepSeekWeb = web
                }

                // The request clock belongs to its first block, even when another request
                // has already started by the time a later block is written.
                let start = response == nil ? st.pendingRequest : response?.started
                event.latencyMs = old?.latencyMs
                if let start, when >= start, when.timeIntervalSince(start) < 1800 {
                    event.latencyMs = max(event.latencyMs ?? 0, Int(when.timeIntervalSince(start) * 1000))
                }
                var detail = old?.detail ?? EventDetail(requestId: obj["requestId"] as? String)
                let newBlock = blockID.map { st.blockIDs.insert($0).inserted } ?? true
                if newBlock, let content = msg["content"] as? [[String: Any]] { detail.absorb(content) }
                if let stop = msg["stop_reason"] as? String { detail.stopReason = stop }
                if let tier = usage["service_tier"] as? String { detail.serviceTier = tier }
                event.detail = detail
                if let response {
                    out.events[response.index].event = event
                    out.revision += 1
                } else {
                    st.responses[key] = (out.events.count, start)
                    st.pendingRequest = nil
                    st.lastModel = (sid, model)
                    out.events.append((key, event))
                }
            }
        }
    }
}

/// Rebuilds usage that Claude Code bills but never writes as a response: conversation compaction
/// and background side calls. Each transcript carries `cost-state` lines with Claude Code's cumulative
/// totals for the conversation in that file (continued sessions replay the earlier history first), so
/// between two of them, the totals' increase minus the responses written in between is hidden usage.
enum HiddenUsage {
    static func reconstruct(files: [String: FileParse]) -> ([(key: String, event: UsageEvent)], Reconciliation) {
        var hidden: [(key: String, event: UsageEvent)] = []
        var rec = Reconciliation()
        var counted = Set<String>()
        var checked = Set<String>()
        var reconciledCompactions = Set<String>()

        for path in files.keys.sorted() where !path.contains("/subagents/") {
            guard let file = files[path] else { continue }
            // Side agents (web fetch etc.) log to <session>/subagents/*.jsonl and count toward the parent's totals.
            let prefix = String(path.dropLast(".jsonl".count)) + "/"
            let side = files.filter { $0.key.hasPrefix(prefix) }.flatMap { $0.value.events.map(\.event) }
            var directories = Set<String>(), names = Set<String>()
            func observeProject(_ event: UsageEvent) {
                names.insert(event.project)
                if let cwd = event.projectDirectory { directories.insert(cwd) }
            }
            for row in file.events { observeProject(row.event) }
            for row in side { observeProject(row) }
            let projectDirectory = directories.count == 1 ? directories.first : nil
            let project = names.count == 1 && directories.count <= 1 ? names.first! : "未知项目"
            var covered = Set<String>()

            var prev: [String: [Int]] = [:]
            var prevIndex = 0
            var prevAt = file.costStates.first?.startTime ?? .distantPast
            if let last = file.costStates.last {
                // Copies of a conversation carry the same totals; check each conversation once.
                let fingerprint = "\(last.startTime.timeIntervalSince1970)|\(last.usage.values.map { $0.reduce(0, +) }.reduce(0, +))"
                if checked.insert(fingerprint).inserted {
                    rec.sessions += 1
                    rec.reportedUSD += last.totalUSD
                    for (model, v) in last.usage {
                        var m = rec.models[model] ?? Reconciliation.ModelTotal()
                        for i in 0..<4 { m.tokens[i] += v[i] }
                        m.searches += last.searches[model] ?? 0
                        m.reportedUSD += last.costUSD[model] ?? 0
                        rec.models[model] = m
                        rec.reportedTokens += v.reduce(0, +)
                    }
                    // Replayed history keeps its original timestamps, before this conversation's start.
                    let own = file.events[..<last.eventIndex].map(\.event) + side.filter { $0.date <= last.at }
                    rec.loggedTokens += own.filter { $0.date >= last.startTime.addingTimeInterval(-1) }.reduce(0) { $0 + $1.total }
                }
            }
            for cs in file.costStates {
                let reset = cs.usage.contains { model, v in zip(v, prev[model] ?? [0, 0, 0, 0]).contains { $0 < $1 } }
                if reset { prev = [:] }
                let main = file.events[min(prevIndex, cs.eventIndex)..<cs.eventIndex].map(\.event)
                let window = main + side.filter { $0.date > prevAt && $0.date <= cs.at }
                let observed = file.compactions.prefix(cs.compactionCount ?? file.compactions.count)
                let inWindow = observed.filter { $0.sessionId == cs.sessionId && !covered.contains($0.id)
                    && $0.eventIndex >= prevIndex && $0.eventIndex <= cs.eventIndex
                    && $0.date >= cs.startTime.addingTimeInterval(-1) && $0.date <= cs.at.addingTimeInterval(60) }

                for (model, now) in cs.usage {
                    let before = prev[model] ?? [0, 0, 0, 0]
                    var seen = [0, 0, 0, 0]
                    for e in window where e.model == model {
                        seen[0] += e.input; seen[1] += e.output; seen[2] += e.cacheRead; seen[3] += e.cacheWrite
                    }
                    let gap = (0..<4).map { max(0, now[$0] - before[$0] - seen[$0]) }
                    guard gap.reduce(0, +) >= 200 else { continue }

                    // Spread the gap over this interval's compactions by size; with none, it is background work.
                    let targets: [Compaction?] = inWindow.isEmpty ? [nil] : inWindow
                    let weights = targets.map { Double(max(0, $0?.preTokens ?? 1)) }
                    let sum = weights.reduce(0, +)
                    var weight = 0.0
                    var allocated = [0, 0, 0, 0]
                    for (j, c) in targets.enumerated() {
                        weight += weights[j]
                        let share = sum > 0 ? weight / sum : Double(j + 1) / Double(targets.count)
                        let through = j + 1 == targets.count ? gap : gap.map { Int((Double($0) * share).rounded()) }
                        let part = zip(through, allocated).map(-)
                        allocated = through
                        var e = UsageEvent(date: c?.date ?? cs.at, sessionId: cs.sessionId, project: project, model: model,
                                           vendor: Vendor.detect(model: model, hint: .anthropic), client: .claudeCode,
                                           input: part[0], output: part[1], write5m: part[3], write1h: 0,
                                           cacheRead: part[2], fast: false)
                        e.projectDirectory = projectDirectory
                        e.kind = c == nil ? .background : .compaction
                        // Identical in a replayed copy of this file, so the copy is dropped by the caller.
                        let key = "hid|\(cs.sessionId)|\(model)|\(now)|\(before)|\(c?.id ?? "-")"
                        hidden.append((key, e))
                        if counted.insert(key).inserted { rec.hiddenTokens += e.total }
                    }
                }
                for c in inWindow { covered.insert(c.id); reconciledCompactions.insert(c.id) }
                prev = cs.usage
                prevIndex = cs.eventIndex
                prevAt = cs.at
            }

            // Compactions after the file's last cost-state: estimate until Claude Code writes the next total.
            for c in file.compactions where !covered.contains(c.id) {
                let model = c.model ?? "claude-unknown"
                var event = estimate(c, project: project, model: model)
                event.projectDirectory = projectDirectory
                hidden.append(("est|\(c.id)", event))
            }
        }
        rec.compactions = Set(files.values.flatMap { $0.compactions.map(\.id) }).count
        // A continued session may supply a cost snapshot for an earlier estimate.
        hidden.removeAll { $0.event.kind == .compactionEstimate && reconciledCompactions.contains(String($0.key.dropFirst(4))) }
        rec.estimated = Set(hidden.filter { $0.event.kind == .compactionEstimate }.map(\.key)).count
        return (hidden, rec)
    }

    /// The summary request re-reads the whole conversation (almost all from cache) and writes the summary.
    /// Output ≈ 0.64 tokens per summary character, measured on this machine's reconciled compactions.
    private static func estimate(_ c: Compaction, project: String, model: String) -> UsageEvent {
        var e = UsageEvent(date: c.date, sessionId: c.sessionId, project: project, model: model,
                           vendor: Vendor.detect(model: model, hint: .anthropic), client: .claudeCode,
                           input: 0, output: Int(Double(c.summaryChars ?? 12_000) * 0.64), write5m: 0, write1h: 0,
                           cacheRead: c.preTokens, fast: false)
        e.kind = .compactionEstimate
        return e
    }
}

// MARK: - Codex

enum CodexParser {
    private static let recordMark = Data(#""token_usage_record""#.utf8)
    private static let countMark = Data(#""token_count""#.utf8)
    private static let contextMark = Data(#""turn_context""#.utf8)
    private static let metaMark = Data(#""session_meta""#.utf8)
    private static let userMark = Data(#""role":"user""#.utf8)
    private static let executionMarks = ["task_started", "task_complete", "turn_aborted", "item_completed", "compacted", "update_plan", "stream_error"].map { Data($0.utf8) }

    /// The measured response can use a different model from its surrounding turn.
    /// Older writers place the same field beside the counters or omit it entirely.
    static func responseModel(_ record: [String: Any], usage: [String: Any]) -> String? {
        for value in [record["model"], usage["model"]] {
            if let raw = value as? String {
                let model = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !model.isEmpty { return model }
            }
        }
        return nil
    }

    static func parse(_ data: Data, into out: inout FileParse) {
        let (isoFrac, iso) = UsageLoader.makeISO()
        var st = out.codex ?? CodexState()
        var waits = st.waits ?? CodexWaitState()
        st.waits = nil
        var owner = st.quotaOwner ?? CodexQuotaOwner()
        defer { st.quotaOwner = owner; st.waits = waits; out.codex = st }

        func usageEvent(_ u: [String: Any], date: Date, sid: String, model: String) -> UsageEvent? {
            let input = max(0, u["input_tokens"] as? Int ?? 0)
            let details = u["input_tokens_details"] as? [String: Any]
            let cached = min(input, max(0, (details?["cached_tokens"] ?? u["cached_input_tokens"]) as? Int ?? 0))
            let writes = CacheWriteRetention(usage: u, capacity: input - cached)
            let output = max(0, u["output_tokens"] as? Int ?? 0)
            guard input > 0 || output > 0, input <= Int.max / 4, output <= Int.max / 4 else { return nil }
            var e = UsageEvent(
                date: date, sessionId: sid, project: UsageLoader.projectName(cwd: st.cwd), model: model,
                vendor: Vendor.detect(model: model, hint: st.providerHint), client: .codex,
                input: input - cached - writes.total, output: output, write5m: 0, write1h: 0,
                cacheRead: cached, fast: false
            )
            e.projectDirectory = st.cwd
            if writes.total > 0 { e.openAIWrites = writes }
            let outputDetails = u["output_tokens_details"] as? [String: Any]
            e.thinking = min(output, max(0, (outputDetails?["reasoning_tokens"] ?? u["reasoning_output_tokens"]) as? Int ?? 0))
            let web = DeepSeekWebUsage(usage: u)
            if e.vendor == .deepseek && web.hasEvidence {
                e.deepSeekWeb = web
                e.webCalls = web.modelCalls
                e.searches = web.modelSearches
            }
            return e
        }

        for line in data.jsonLines() {
            let isRecord = line.has(recordMark)
            let isCount = !isRecord && line.has(countMark)
            let isContext = !isRecord && !isCount && line.has(contextMark)
            let isMeta = !isRecord && !isCount && !isContext && line.has(metaMark)
            let isUser = !isRecord && !isCount && !isContext && !isMeta && line.has(userMark)
            let isExecution = executionMarks.contains { line.has($0) }
            let pendingWait = !waits.pending.isEmpty
            guard isRecord || isCount || isContext || isMeta || isUser || isExecution || CodexWaitState.needsParsing(line, pending: pendingWait),
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any]
            else { continue }
            let type = obj["type"] as? String
            let parsedDate = (obj["timestamp"] as? String).flatMap { isoFrac.date(from: $0) ?? iso.date(from: $0) }
            guard st.owns(obj, type: type, payload: payload, at: parsedDate) else { continue }
            if let type, let date = parsedDate {
                if type == "session_meta", st.sessionId == nil { waits.ownerStart = date }
                if CodexWaitState.isRelevant(type: type, payload: payload, pending: pendingWait), let sid = st.sessionId {
                    waits.consume(type: type, payload: payload, date: date, turn: st.currentTurnID,
                                      session: sid, project: UsageLoader.projectName(cwd: st.cwd))
                }
                if let session = st.sessionId {
                    CodexRunningTurn.consume(type, payload: payload, at: date, session: session,
                                              ownerStart: waits.ownerStart, current: &waits.runningTurn)
                }
                ExecutionParser.consume(type: type, payload: payload, date: date, state: &st, ledger: &out.execution)
            }

            if type == "session_meta" {
                owner.header(payload)
                // Forked files repeat the parent's meta after their own; the first one is this file's.
                if st.sessionId == nil { st.sessionId = payload["id"] as? String ?? payload["session_id"] as? String }
                if st.cwd == nil { st.cwd = payload["cwd"] as? String }
                if out.execution.threads[st.sessionId ?? ""] != nil,
                   (payload["id"] as? String ?? payload["session_id"] as? String) == st.sessionId,
                   let p = payload["model_provider"] as? String {
                    st.providerHint = p.lowercased().contains("deepseek") ? .deepseek : (p == "openai" ? .openai : .other)
                }
                continue
            }
            if type == "turn_context" {
                owner.context(payload)
                if let m = payload["model"] as? String, !m.isEmpty {
                    st.model = m
                    if st.firstModel == nil { st.firstModel = m }
                }
                if let c = payload["cwd"] as? String { st.cwd = c }
                continue
            }
            guard let ts = obj["timestamp"] as? String, let date = parsedDate else { continue }

            if type == "event_msg", payload["type"] as? String == "token_count",
               let limits = payload["rate_limits"] as? [String: Any],
               case let .reading(quota, receipts)? = owner.observation(limits, info: payload["info"] as? [String: Any], at: date) {
                out.quotaHistory.append(quota)
                out.quotaWork.record(receipts)
                if quota.supportsCodexWork, st.quota.map({ $0.observedAt <= date }) ?? true { st.quota = quota }
            }

            if type == "token_usage_record" {
                out.quotaWork.record(owner.usage(payload, at: date))
                out.hasRecords = true
                guard let u = payload["usage"] as? [String: Any],
                      // session_id may identify the root conversation while thread_id owns
                      // this response. Match execution activities and context to that owner.
                      let sid = payload["thread_id"] as? String ?? payload["session_id"] as? String ?? st.sessionId,
                      var event = usageEvent(u, date: date, sid: sid, model: owner.responseModel(payload, usage: u, unscoped: st.model) ?? "unknown")
                else { continue }
                event.turnID = payload["turn_id"] as? String
                event.rootTurnID = payload["root_turn_id"] as? String
                let turn = event.turnID.flatMap { out.execution.turns[$0] }
                event.mode = .codex(payload, usage: u, at: date, turn: turn)
                if event.vendor == .deepseek { event.applyDeepSeekCompatibility(payload, usage: u) }
                let accounted = event.total
                event.mode.reconcile(u, accounted: accounted)
                event.contextWindow = event.turnID.flatMap { out.execution.turns[$0]?.contextLimit } ?? st.currentContextWindow
                let rid = payload["response_id"] as? String ?? "\(sid)#\(ts)#\(obj["ordinal"] ?? "unknown")"
                // The merge uses a single representation per file. Once the first
                // valid response arrives, release any provisional running totals,
                // including those collected by a previous incremental read.
                if !out.fallback.isEmpty { out.fallback = [] }
                out.events.append(("cx|" + rid, event))
            } else if type == "event_msg", isCount, out.events.isEmpty, payload["type"] as? String == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let last = info["last_token_usage"] as? [String: Any],
                      let total = info["total_token_usage"] as? [String: Any],
                      let sid = st.sessionId,
                      var event = usageEvent(last, date: date, sid: sid, model: owner.responseModel(payload, usage: last, unscoped: st.model) ?? "unknown") {
                let id = payload["turn_id"] as? String ?? st.currentTurnID
                let turn = id.flatMap { out.execution.turns[$0] }
                if let turn, turn.threadID == sid, turn.endedAt.map({ date <= $0 }) ?? true {
                    event.turnID = turn.id
                    event.contextWindow = turn.contextLimit
                }
                event.mode = .codex(payload, usage: last, at: date, turn: event.turnID == nil ? nil : turn)
                if event.vendor == .deepseek { event.applyDeepSeekCompatibility(payload, usage: last) }
                let accounted = event.total
                event.mode.reconcile(last, accounted: accounted)
                // Older Codex builds only log running totals; key on the total so repeats collapse.
                out.fallback.append(("cxt|\(sid)|\(total["total_tokens"] as? Int ?? 0)", event))
            } else if type == "response_item", let sid = st.sessionId, out.prompts[sid] == nil,
                      payload["type"] as? String == "message", payload["role"] as? String == "user",
                      let content = payload["content"] as? [[String: Any]] {
                let text = content.first { ($0["type"] as? String)?.hasSuffix("text") == true }?["text"] as? String
                if let p = UsageLoader.cleanPrompt(text) {
                    out.prompts[sid] = p
                    let offset = out.offset + line.startIndex - data.startIndex
                    out.promptRanges[sid] = offset..<(offset + line.count)
                }
            }
        }
    }

    /// session_index.jsonl: one line per rename, the last one wins.
    static func threadNames(_ url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        var out: [String: String] = [:]
        for line in data.split(separator: 0x0A) {
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let id = obj["id"] as? String, let name = obj["thread_name"] as? String, !name.isEmpty
            else { continue }
            out[id] = name
        }
        return out
    }
}

// MARK: - DeepSeek Harness

/// Harness parse state carried across reads of the same session file.
struct HarnessState: Sendable, Codable {
    var requestMode = RequestMode.unknown
    var modeModel: String?
    var pendingWeb: [String: Int] = [:]
    var issuedWeb = Set<String>()
    var retryStep: String?
    var activity = HarnessActivityState()
    var decodedBytes: Int?
    var sessionId: String?
    var physicalID: String?
    var cwd: String?
    var isSubagent = false
    var model = "deepseek-unknown"
    var provider: String?
    var stepStart: Date?
    var seedLength = 0
    var awaitingSeedEnd = false
    var lastResponse: Int?
}

/// Reads settled responses from Harness generations. Chunks, retries and inherited fork history do not add usage.
enum HarnessParser {
    private static let prefix = Data(#"{"type":""#.utf8)
    private static let relevant: Set<String> = Set(["session", "session/title", "session/end-seed", "step/start", "step/end",
                                                  "model/selection", "subagent/descriptor", "request/header"]).union(HarnessActivityState.eventTypes)

    /// A migration leaves the previous canonical generation next to its successor.
    static func currentFiles(_ files: [(URL, Date, Int)]) -> [(URL, Date, Int)] {
        var chosen: [URL: (version: Int, index: Int)] = [:]
        var keep = Set(files.indices)
        for (index, item) in files.enumerated() {
            var name = item.0.lastPathComponent
            if name.hasSuffix(".zstd") { name.removeLast(5) }
            else if name.hasSuffix(".zst") { name.removeLast(4) }
            guard name.hasSuffix(".jsonl") else { continue }
            name.removeLast(6)
            let version: Int
            if name == "session" { version = 0 }
            else if name.hasPrefix("session.v"), let n = Int(name.dropFirst(9)), n >= 0, name == "session.v" + String(n) {
                version = n
            } else { continue }
            let directory = item.0.deletingLastPathComponent()
            if let old = chosen[directory] {
                let prior = files[old.index]
                if version < old.version || (version == old.version && (item.1, item.0.path) <= (prior.1, prior.0.path)) {
                    keep.remove(index)
                    continue
                }
                keep.remove(old.index)
            }
            chosen[directory] = (version, index)
        }
        return files.indices.compactMap { keep.contains($0) ? files[$0] : nil }
    }

    /// Released writers put "type" first. Skip large tool payloads before decoding them, but accept other key orders.
    private static func relevantLine(_ line: Data) -> Bool {
        guard line.starts(with: prefix) else { return true }
        let tail = line.dropFirst(prefix.count).prefix(64)
        guard let end = tail.firstIndex(of: 34) else { return false }
        return relevant.contains(String(decoding: tail[..<end], as: UTF8.self))
    }

    static func parse(_ bytes: Data, into out: inout FileParse) {
        var st = out.harness ?? HarnessState()
        defer { out.harness = st }

        for line in bytes.jsonLines() {
            guard relevantLine(line),
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let type = obj["type"] as? String, relevant.contains(type)
            else { continue }
            let data = obj["data"] as? [String: Any] ?? [:]
            let date = (obj["time"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            st.observeMode(type: type, data: data, date: date)
            if type != "session" {
                if type == "session/end-seed", data["inherited"] as? Bool == true { st.awaitingSeedEnd = false }
                if st.awaitingSeedEnd || (obj["seq"] as? Int).map({ $0 < st.seedLength }) == true {
                    if type == "request/context" {
                        st.activity.contextLimit = (data["contextWindow"] as? Int).flatMap { $0 > 0 ? $0 : nil }
                        st.activity.contextModel = data["model"] as? String
                    }
                    if type == "model/selection" {
                        st.model = data["model"] as? String ?? st.model
                        st.provider = data["provider"] as? String ?? st.provider
                    }
                    continue
                }
            }

            if let date, let thread = st.physicalID, let session = st.sessionId, HarnessActivityState.eventTypes.contains(type) {
                st.activity.consume(type, data: data, date: date, thread: thread, session: session, cwd: st.cwd,
                                    model: st.model, sequence: obj["seq"] as? Int, into: &out.execution)
            }

            switch type {
            case "session":
                let id = obj["id"] as? String
                let parent = obj["parentSession"] as? String
                st = HarnessState()
                st.isSubagent = obj["origin"] as? String == "subagent" || (obj["delegationDepth"] as? Int ?? 0) > 0
                st.physicalID = id
                st.sessionId = st.isSubagent ? parent ?? id : id
                st.cwd = obj["cwd"] as? String
                if let id {
                    var thread = ExecutionThread(id: id, parentID: st.isSubagent ? parent : nil,
                                                 forkParentID: st.isSubagent ? nil : parent, label: st.isSubagent ? tr("子代理") : tr("主会话"))
                    thread.client = .harness
                    out.execution.threads[id] = thread
                }
                st.seedLength = max(0, obj["seedLength"] as? Int ?? 0)
                st.awaitingSeedEnd = obj["isSeeded"] as? Bool == true && obj["seedLength"] == nil
            case "step/start":
                st.stepStart = date
                st.lastResponse = nil
                st.retryStep = nil
            case "step/end":
                st.stepStart = nil
                st.lastResponse = nil
            case "turn/end":
                st.lastResponse = nil
                st.pendingWeb.removeAll(keepingCapacity: true)
                st.issuedWeb.removeAll(keepingCapacity: true)
            case "llm/retry-started":
                st.retryStep = HarnessState.stepKey(data)
            case "tool/call", "tool/result":
                st.observeWeb(type: type, data: data, into: &out)
            case "web/deepseek-search-llm-request":
                guard let index = st.lastResponse, out.events.indices.contains(index) else { continue }
                var web = out.events[index].event.deepSeekWeb ?? DeepSeekWebUsage()
                web.modelAttempts += 1
                out.events[index].event.deepSeekWeb = web
                // A dispatch can correspond to the same tool invocation as a receipt.
                out.events[index].event.webCalls = max(out.events[index].event.webCalls, web.modelAttempts)
                if out.events[index].event.vendor == .deepseek {
                    out.events[index].event.searches = max(out.events[index].event.searches, web.modelAttempts)
                }
                out.revision += 1
            case "model/selection":
                if let m = data["model"] as? String, !m.isEmpty { st.model = m }
                st.provider = data["provider"] as? String
            case "compaction/summary":
                guard let date, let sid = st.sessionId, let thread = st.physicalID,
                      let id = data["compactionId"] as? String, let usage = data["usage"] as? [String: Any],
                      let counts = HarnessUsage(usage), let model = data["model"] as? String else { continue }
                let provider = (data["provider"] as? String)?.lowercased()
                let hint: Vendor = provider?.contains("deepseek") == true ? .deepseek : .other
                var event = UsageEvent(date: date, sessionId: sid, project: UsageLoader.projectName(cwd: st.cwd), model: model,
                                       vendor: Vendor.detect(model: model, hint: hint), client: .harness, input: counts.input,
                                       output: counts.output, write5m: counts.write, write1h: 0, cacheRead: counts.read, fast: false)
                event.kind = .compaction
                event.mode.purpose = tr("压缩摘要")
                event.mode.readSpeed(usage, source: "usage")
                let accounted = event.total
                event.mode.reconcile(usage, accounted: accounted)
                if let level = RequestMode.level(data["reasoningEffort"]) {
                    event.mode.setEffort(level, source: "compaction/summary", at: date)
                }
                event.thinking = counts.thinking
                event.projectDirectory = st.cwd
                out.events.append(("dsh|compact|" + thread + "|" + id, event))
            case "session/title":
                if !st.isSubagent, let sid = st.sessionId, let t = data["title"] as? String, !t.isEmpty {
                    out.titles[sid] = t
                }
            case "user/message":
                guard !st.isSubagent, let sid = st.sessionId, out.prompts[sid] == nil,
                      let content = ((data["message"] as? [String: Any])?["content"] ?? data["content"]) as? [[String: Any]]
                else { continue }
                let text = content.first { $0["type"] as? String == "text" }?["text"] as? String
                if let p = UsageLoader.cleanPrompt(text) {
                    out.prompts[sid] = p
                    let offset = out.offset + line.startIndex - bytes.startIndex
                    out.promptRanges[sid] = offset..<(offset + line.count)
                }
            case "assistant/message":
                guard let date, let sid = st.sessionId, let message = data["message"] as? [String: Any],
                      let usage = (data["usage"] ?? message["usage"]) as? [String: Any], let counts = HarnessUsage(usage)
                else { st.lastResponse = nil; continue }
                let source = message["source"] as? [String: Any]
                if let model = (source?["model"] ?? message["model"]) as? String, !model.isEmpty { st.model = model }
                let provider = (source?["provider"] as? String ?? st.provider)?.lowercased()
                let hint: Vendor = provider == nil || provider?.contains("deepseek") == true ? .deepseek : .other
                let vendor = st.model == "deepseek-unknown" ? hint : Vendor.detect(model: st.model, hint: hint)
                let model = vendor == .other && st.model == "deepseek-unknown" ? "unknown" : st.model
                var e = UsageEvent(
                    date: date, sessionId: sid, project: UsageLoader.projectName(cwd: st.cwd), model: model,
                    vendor: vendor, client: .harness,
                    input: counts.input, output: counts.output, write5m: counts.write, write1h: 0,
                    cacheRead: counts.read, fast: false
                )
                if st.activity.contextModel == nil || st.activity.contextModel == model {
                    e.contextWindow = st.activity.contextLimit
                }
                if let thread = st.physicalID {
                    out.execution.threads[thread]?.model = model
                    if let turn = data["turn"] as? Int {
                        let key = "\(thread)#\(turn)"
                        out.execution.turns[key]?.contextLimit = e.contextWindow
                        out.execution.turns[key]?.model = model
                    }
                }
                e.thinking = counts.thinking
                e.mode = st.mode(for: model, data: data, usage: usage, source: source, at: date, vendor: vendor)
                if e.vendor == .deepseek { e.applyDeepSeekCompatibility(source ?? [:], usage: usage) }
                let accounted = e.total
                e.mode.reconcile(usage, accounted: accounted)
                if let turn = data["turn"] as? Int, let thread = st.physicalID, let level = e.mode.effort {
                    out.execution.turns["\(thread)#\(turn)"]?.effort = level
                }
                var web = vendor == .deepseek ? DeepSeekWebUsage(usage: usage) : DeepSeekWebUsage()
                if vendor == .deepseek, let blocks = message["content"] as? [[String: Any]] {
                    for block in blocks where ["tool_use", "tool-call"].contains(block["type"] as? String)
                        && ["web_search", "web_fetch"].contains(block["name"] as? String) {
                        web.unverified += 1
                        if let id = block["id"] as? String, let step = HarnessState.stepKey(data) {
                            st.pendingWeb[step + "|" + id] = out.events.count
                        }
                    }
                }
                if web.hasEvidence {
                    e.deepSeekWeb = web
                    e.searches = web.modelSearches
                    e.webCalls = max(web.modelCalls, web.unverified)
                }
                if let turn = data["turn"] as? Int { e.turnID = "\(st.physicalID ?? sid)#\(turn)" }
                e.projectDirectory = st.cwd
                if let start = st.stepStart, date > start { e.latencyMs = Int(exactly: (date.timeIntervalSince(start) * 1000).rounded(.down)) }
                st.stepStart = nil
                var detail = EventDetail(requestId: message["id"] as? String)
                if let content = message["content"] as? [[String: Any]] { detail.absorb(content) }
                // The final stream chunk carries the actual outcome, including length limits and interrupted responses.
                let stream = data["stream"] as? [[String: Any]]
                let finish = stream?.reversed().lazy.compactMap { $0["chunk"] as? [String: Any] }.first { $0["type"] as? String == "finish" }
                let reason = (finish?["reason"] as? [String: Any])?["kind"] as? String ?? message["stop_reason"] as? String
                switch reason {
                case "stop": detail.stopReason = "end_turn"
                case "tool-calls": detail.stopReason = "tool_use"
                case "length": detail.stopReason = "max_tokens"
                default: detail.stopReason = reason ?? (detail.tools.isEmpty ? nil : "tool_use")
                }
                e.detail = detail
                let id = message["id"] as? String ?? "\(st.physicalID ?? sid)#\(obj["seq"] ?? date.timeIntervalSince1970)"
                st.lastResponse = out.events.count
                out.events.append(("dsh|" + id, e))
            default:
                continue
            }
        }
    }
}

/// Session titles from the Claude desktop app (claude-code-sessions/**/local_*.json), re-read only when a file changes.
enum DesktopTitles {
    private nonisolated(unsafe) static var seen: [String: (modified: Date, id: String?, title: String?)] = [:]
    private static let lock = NSLock()

    static func uniqueFile(for session: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let matches = seen.compactMap { $0.value.id == session ? $0.key : nil }
        return matches.count == 1 ? matches[0] : nil
    }

    static func load() -> [String: String] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Claude/claude-code-sessions", directoryHint: .isDirectory)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let resourceKeys = Set(keys)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [:] }
        lock.lock()
        defer { lock.unlock() }
        var out: [String: String] = [:]
        for case let url as URL in walker where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            let modified = (try? url.resourceValues(forKeys: resourceKeys))?.contentModificationDate ?? .distantPast
            if seen[url.path]?.modified != modified {
                let obj = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                seen[url.path] = (modified, obj?["cliSessionId"] as? String, obj?["title"] as? String)
            }
            if let entry = seen[url.path], let id = entry.id, let title = entry.title,
               !title.isEmpty, title != "New session" {
                out[id] = title
            }
        }
        return out
    }
}

enum Zstd {
    static let binary: String? = {
        let home = SourceLocator.home
        let candidates = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd", "/usr/bin/zstd",
                          "/opt/miniconda3/bin/zstd", "/opt/anaconda3/bin/zstd", "/opt/miniforge3/bin/zstd",
                          "/opt/homebrew/Caskroom/miniconda/base/bin/zstd", home + "/.local/bin/zstd",
                          home + "/miniconda3/bin/zstd", home + "/anaconda3/bin/zstd", home + "/miniforge3/bin/zstd"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    static func readLines(_ url: URL, binary: String, consume: (Data) -> Void) -> Bool {
        guard !Task.isCancelled else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-dcq", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        do {
            try JSONLStream.read(pipe.fileHandleForReading, consumeFinal: true, consume: consume)
        } catch {
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

enum JSONLStream {
    /// Pass whole rows to the parser while keeping the largest row as the only unbounded buffer.
    static func read(_ handle: FileHandle, consumeFinal: Bool, byteLimit: Int? = nil, consume: (Data) -> Void) throws {
        var pending = Data()
        var remaining = byteLimit ?? .max
        while remaining > 0 {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(512 * 1024, remaining)), !chunk.isEmpty else { break }
            remaining -= chunk.count
            guard let last = chunk.lastIndex(of: 0x0A) else { pending.append(chunk); continue }
            pending.append(chunk.prefix(through: last))
            autoreleasepool { consume(pending) }
            pending = Data(chunk.suffix(from: last + 1))
        }
        // Archives are sealed. An active plain log may still be appending to its final row.
        if consumeFinal && !pending.isEmpty {
            pending.append(0x0A)
            consume(pending)
        }
    }
}

extension Data {
    /// Find JSONL delimiters directly in the byte buffer, including on long rows with embedded media.
    func jsonLines() -> [Data] {
        withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return [] }
            var lines: [Data] = []
            var start = 0
            while start < buffer.count {
                let newline = memchr(base + start, 0x0A, buffer.count - start)
                let end = newline.map { base.distance(to: $0) } ?? buffer.count
                if end > start { lines.append(self[(startIndex + start)..<(startIndex + end)]) }
                start = end + 1
            }
            return lines
        }
    }

    /// Substring test via memmem; much faster than `range(of:)` for scanning large transcripts.
    func has(_ needle: Data) -> Bool {
        withUnsafeBytes { hay in
            needle.withUnsafeBytes { n in
                memmem(hay.baseAddress, hay.count, n.baseAddress, n.count) != nil
            }
        }
    }
}

// MARK: - File-system watching

/// A missing log directory is discovered via a parent watch. That parent may
/// be a busy application support folder. A sibling cache write cannot affect
/// a transcript, but a move of the directory itself or any ancestor can.
struct LedgerWatchPlan: Sendable {
    let paths: [String]
    private let requested: [String]
    private let parents: [String]

    init(directories: [String], nearest: (String) -> String? = SourceLocator.nearestExisting) {
        var watch = [String](), fallback = Set<String>()
        for path in directories {
            guard let parent = nearest(path) else { continue }
            if !watch.contains(parent) { watch.append(parent) }
            if path != parent { fallback.insert(parent.lowercased() + "/") }
        }
        paths = watch
        parents = Array(fallback)
        requested = directories.map { $0.lowercased() + "/" }
    }

    func needsScan(_ changes: [String], mustRescan: Bool = false) -> Bool {
        guard !mustRescan, !changes.isEmpty, !parents.isEmpty else { return true }
        return changes.contains { change in
            let item = change.lowercased() + (change.hasSuffix("/") ? "" : "/")
            // Keep events for direct watches, root-level recovery and changes
            // outside a fallback parent (including noncanonical system paths).
            guard parents.contains(where: { item.hasPrefix($0) }) else { return true }
            if requested.contains(where: { item.hasPrefix($0) || $0.hasPrefix(item) }) { return true }
            return item.hasSuffix("/session_index.jsonl/") || item.hasSuffix("/auth.json/")
                || item.hasSuffix("/config.toml/")
        }
    }
}

/// FSEvents on the transcript folders, so new requests show up within seconds without polling.
final class DirectoryWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    // FSEvents may have a callback enqueued while a window is closing. The stream owns
    // the callback independently from the watcher's lifetime.
    private final class Handler {
        let receive: @Sendable ([String]) -> Void
        let plan: LedgerWatchPlan?
        init(_ receive: @escaping @Sendable ([String]) -> Void, plan: LedgerWatchPlan?) {
            self.receive = receive
            self.plan = plan
        }
    }

    init(paths: [String], latency: TimeInterval = 2.0, fileEvents: Bool = false,
         plan: LedgerWatchPlan? = nil, onChange: @escaping @Sendable ([String]) -> Void) {
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        let handler = Handler(onChange, plan: plan)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                return UnsafeRawPointer(Unmanaged<Handler>.fromOpaque(pointer).retain().toOpaque())
            }, release: { pointer in
                if let pointer { Unmanaged<Handler>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let changes = Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            if let plan = handler.plan {
                let mask = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs |
                    kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
                let dropped = (0..<count).contains { flags[$0] & mask != 0 }
                guard plan.needsScan(changes, mustRescan: dropped) else { return }
            }
            handler.receive(changes)
        }
        var flags = kFSEventStreamCreateFlagUseCFTypes
        flags |= fileEvents ? kFSEventStreamCreateFlagFileEvents : kFSEventStreamCreateFlagNoDefer
        stream = withExtendedLifetime(handler) {
            FSEventStreamCreate(nil, callback, &context, existing as CFArray,
                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags))
        }
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "local.tokenlens.file-events", qos: .utility))
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
