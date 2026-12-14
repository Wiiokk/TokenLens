import Foundation

/// The full ledger supplies restart checkpoints. File notifications use just the changed
/// suffix so a question can appear while the ordinary usage scan is still running.
actor CodexWaitFeed {
    struct Report: Sendable {
        let version: Int
        var waiting: [AgentSignal] = []
        var working: [AgentSignal] = []
        var sessions: [AgentSignal] { waiting + working }
        var spans: [ConsentSpan] = []
    }
    private struct Cursor {
        let file: LedgerFileIdentity
        let offset: Int
        let state: CodexState
        let witness: Data
        var partial = false
        var skipsFragment = false
    }
    private static let readLimit = 2 * 1024 * 1024
    nonisolated let source: BoostTail.Root
    private var cursors: [String: Cursor] = [:]
    private var version = 0

    init(root: String) {
        source = BoostTail.Root(path: URL(fileURLWithPath: root).appending(path: "sessions").path, client: .codex)
    }

    /// A resumed conversation keeps the creation-day directory even when it was last
    /// written today. Discover it by file mtime once when connecting the source.
    func recentPaths(now: Date = .now) -> [String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: URL(fileURLWithPath: source.path),
                includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        var recent: [(String, Date)] = []
        for case let file as URL in files where file.pathExtension == "jsonl" {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let stamp = values.contentModificationDate,
                  now.timeIntervalSince(stamp) < CodexWaitState.unansweredLifetime else { continue }
            recent.append((file.path, stamp))
        }
        return recent.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func checkpoints(_ files: [String: FileParse], now: Date = .now) -> Report {
        cursors = cursors.filter { source.cachedFile($0.key, in: files) != nil || FileManager.default.fileExists(atPath: $0.key) }
        for (raw, file) in files where source.accepts(raw) {
            guard let waits = file.codex?.waits,
                  now.timeIntervalSince(file.modified) < CodexWaitState.unansweredLifetime || !waits.spans.isEmpty else { continue }
            update(source.canonical(raw), baseline: file, restoring: true)
        }
        return report(now: now)
    }

    func changed(_ paths: [String], cache: [String: FileParse], now: Date = .now) -> Report {
        for path in Set(paths.filter(source.accepts).map(source.canonical)) {
            update(path, baseline: source.cachedFile(path, in: cache))
        }
        return report(now: now)
    }

    private func update(_ path: String, baseline: FileParse?, restoring: Bool = false) {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let identity = LedgerFileIdentity(url)
        else { cursors[path] = nil; return }
        var cursor = cursors[path]
        if let existing = cursor, existing.file != identity {
            let samePrefix = existing.file.device == identity.device && existing.file.inode == identity.inode &&
                existing.offset <= identity.bytes &&
                existing.witness == UsageLoader.appendWitness(url: url, through: existing.offset)
            if !samePrefix { cursor = nil; cursors[path] = nil }
        }
        // A complete ledger can add the history preceding a provisional tail. When
        // its writer stayed busy the full reader may have a verified prefix but no stable EOF identity.
        var adopted = false
        if let file = baseline, var state = file.codex, let waits = state.waits, !waits.needsQuestionReplay, file.offset > 0,
           file.offset <= identity.bytes, cursor.map({ file.offset > $0.offset ||
               (restoring && $0.partial && (!file.fromIndex || file.offset >= $0.offset - Self.readLimit)) }) ?? true {
            let indexed = file.indexIdentity
            let sameFile = indexed == nil || (indexed?.device == identity.device && indexed?.inode == identity.inode)
            if sameFile {
                let witness = UsageLoader.appendWitness(url: url, through: file.offset)
                // Older disk entries omitted the digest. Seed it only if the entire file
                // still has the recorded identity; never trust a rewritten prefix.
                if let witness, indexed == identity || file.appendWitness == witness {
                    if state.waits?.runningTurn == nil, let id = state.sessionId {
                        state.waits?.runningTurn = CodexRunningTurn.restore(file.execution, session: id, ownerStart: waits.ownerStart)
                    }
                    cursor = Cursor(file: identity, offset: file.offset, state: state, witness: witness)
                    adopted = true
                }
            }
        }
        if let cursor, cursor.file == identity && (!adopted || cursor.offset == identity.bytes) {
            cursors[path] = cursor
            return
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        let limit = Self.readLimit
        let size = Int(identity.bytes)
        var offset = cursor?.offset ?? 0, state = cursor?.state ?? CodexState()
        var partial = cursor?.partial ?? false
        var skipFragment = cursor?.skipsFragment ?? false
        do {
            if cursor == nil && size > limit {
                guard let header = try handle.read(upToCount: 256 * 1024), let end = header.firstIndex(of: 10) else { return }
                CodexWaitState.scan(header[...end], state: &state)
                guard state.sessionId != nil else { return }
                offset = size - limit
                partial = true
                try handle.seek(toOffset: UInt64(offset - 1))
                skipFragment = try handle.read(upToCount: 1)?.first != 10
            }
            try handle.seek(toOffset: UInt64(offset))
            var through = offset, remainder = Data()
            while through < size, var bytes = try handle.read(upToCount: min(size - through, limit)), !bytes.isEmpty {
                through += bytes.count
                if skipFragment {
                    offset = through
                    guard let end = bytes.firstIndex(of: 10) else { continue }
                    bytes = bytes.suffix(from: end + 1)
                    skipFragment = false
                }
                remainder.append(bytes)
                if let end = remainder.lastIndex(of: 10), let first = remainder.firstIndex(of: 10) {
                    // Only the first row can span two chunks. A huge media/message row
                    // stays with the normal ledger reader; keep following later prompts.
                    let oversized = first - remainder.startIndex > limit
                    let start = oversized ? first + 1 : remainder.startIndex
                    if oversized { partial = true }
                    if start <= end { CodexWaitState.scan(remainder[start...end], state: &state) }
                    remainder = Data(remainder[(end + 1)...])
                }
                if remainder.count > limit {
                    remainder = Data()
                    partial = true
                    skipFragment = true
                }
                // A partial small row is reread on the next write. A discarded
                // oversized fragment advances the cursor without retaining its bytes.
                offset = through - remainder.count
            }
            guard let after = LedgerFileIdentity(url), after == identity ||
                  (after.device == identity.device && after.inode == identity.inode && after.bytes > identity.bytes),
                  offset > 0, let witness = UsageLoader.appendWitness(url: url, through: offset) else { return }
            cursors[path] = Cursor(file: identity, offset: offset, state: state, witness: witness,
                                   partial: partial, skipsFragment: skipFragment)
        } catch { return }
    }

    private func report(now: Date) -> Report {
        version += 1
        var report = Report(version: version)
        var spans: [String: ConsentSpan] = [:], sessions: [String: AgentSignal] = [:]
        var seen: [String: Date] = [:]
        // A bounded tail can supersede the same call in a resumed copy without claiming
        // that the whole session ended or contributing a fabricated duration to history.
        var superseded: [String: [String: Date]] = [:]
        for cursor in cursors.values {
            guard let state = cursor.state.waits, let session = cursor.state.sessionId else { continue }
            guard let dismissals = state.dismissals else { continue }
            for (id, since) in dismissals where now.timeIntervalSince(since) < CodexWaitState.unansweredLifetime {
                superseded[session, default: [:]][id] = since
            }
        }
        for cursor in cursors.values {
            guard let state = cursor.state.waits, let id = cursor.state.sessionId else { continue }
            for span in state.spans where now.timeIntervalSince(span.end) < ConsentLedger.retention { spans[span.id] = span }
            // Resumed copies can describe the same thread. A newer answer/abort
            // must outrank an older file that still ends at the question.
            guard let observed = state.observed, observed <= now, observed >= (seen[id] ?? .distantPast) else { continue }
            let signal = state.signal(session: id, project: UsageLoader.projectName(cwd: cursor.state.cwd), at: now,
                                      superseded: superseded[id] ?? [:])
            // A provisional tail can prove a specific episode ended (its span
            // carries the start and end), but cannot negate an unseen older question.
            if cursor.partial && signal == nil { continue }
            if observed == seen[id], sessions[id] == nil { continue }
            seen[id] = observed
            sessions[id] = signal
        }
        for span in spans.values {
            if let live = sessions[span.signal.session], live.since == span.signal.since, live.observed <= span.end {
                sessions[live.session] = nil
            }
        }
        report.waiting = sessions.values.sorted { $0.id < $1.id }
        var copies: [String: [(turn: CodexRunningTurn, project: String)]] = [:]
        for cursor in cursors.values {
            guard let id = cursor.state.sessionId, let run = cursor.state.waits?.runningTurn,
                  sessions[id] == nil, run.observed <= now else { continue }
            copies[id, default: []].append((run, UsageLoader.projectName(cwd: cursor.state.cwd)))
        }
        report.working = copies.compactMap { id, candidates in
            guard let latest = CodexRunningTurn.latest(in: candidates.map(\.turn)) else { return nil }
            let project = candidates.filter { $0.turn.id == latest.id && !$0.project.isEmpty }
                .max { ($0.turn.observed, $0.project) < ($1.turn.observed, $1.project) }?.project ?? ""
            return latest.signal(session: id, project: project, at: now)
        }.sorted { $0.id < $1.id }
        report.spans = Array(spans.values.sorted { $0.end < $1.end }.suffix(512))
        return report
    }
}

extension UsageStore {
    func startCodexWaitMonitoring() {
        let root = settings.codexEnabled && !isDemo ? SourceLocator.resolved(settings.codexPath) : nil
        guard root != codexWaitRoot else { return }
        codexWaitRoot = root
        readingCodexSessions = root != nil
        consent.setPermissionRoot(root)
        codexWaitFeed = root.map { CodexWaitFeed(root: $0) }
        codexWaitVersion = 0
        consent.replaceCodex(sessions: [], spans: [])
        guard let feed = codexWaitFeed else { return }
        let files = cache
        Task {
            acceptCodexWait(await feed.checkpoints(files), from: feed)
            let paths = await feed.recentPaths()
            // Publish recent writers first so a large collection cannot delay an open prompt.
            for start in stride(from: 0, to: paths.count, by: 4) {
                guard codexWaitFeed === feed else { return }
                let batch = Array(paths[start..<min(start + 4, paths.count)])
                acceptCodexWait(await feed.changed(batch, cache: files), from: feed)
            }
            if codexWaitFeed === feed { readingCodexSessions = false }
        }
    }

    func restoreCodexWaitFiles() {
        guard let feed = codexWaitFeed else { return }
        let files = cache
        Task { acceptCodexWait(await feed.checkpoints(files), from: feed) }
    }

    func updateCodexWaitFiles(_ paths: [String]) {
        guard let feed = codexWaitFeed else { return }
        let paths = paths.filter(feed.source.accepts)
        guard !paths.isEmpty else { return }
        let files = cache
        Task { acceptCodexWait(await feed.changed(paths, cache: files), from: feed) }
    }

    private func acceptCodexWait(_ report: CodexWaitFeed.Report, from feed: CodexWaitFeed) {
        guard codexWaitFeed === feed, report.version > codexWaitVersion else { return }
        codexWaitVersion = report.version
        consent.replaceCodex(sessions: report.sessions, spans: report.spans)
    }
}
