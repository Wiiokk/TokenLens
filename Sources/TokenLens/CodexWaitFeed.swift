import Foundation

/// The full ledger supplies restart checkpoints. File notifications use just the changed
/// suffix so a question can appear while the ordinary usage scan is still running.
actor CodexWaitFeed {
    struct Report: Sendable {
        let version: Int
        var sessions: [AgentSignal] = []
        var spans: [ConsentSpan] = []
    }
    private struct Cursor {
        let file: LedgerFileIdentity
        let offset: Int
        let state: CodexState
        let witness: Data?
    }
    nonisolated let source: BoostTail.Root
    private var cursors: [String: Cursor] = [:]
    private var version = 0

    init(root: String) {
        source = BoostTail.Root(path: URL(fileURLWithPath: root).appending(path: "sessions").path, client: .codex)
    }

    func checkpoints(_ files: [String: FileParse], now: Date = .now) -> Report {
        cursors = cursors.filter { source.cachedFile($0.key, in: files) != nil || FileManager.default.fileExists(atPath: $0.key) }
        for (raw, file) in files where source.accepts(raw) {
            let path = source.canonical(raw)
            guard let state = file.codex, let identity = file.indexIdentity,
                  state.waits != nil,
                  now.timeIntervalSince(file.modified) <= CodexWaitState.unansweredLifetime || state.waits?.spans.isEmpty == false
            else { continue }
            if let previous = cursors[path], previous.file.device == identity.device, previous.file.inode == identity.inode,
               previous.offset > file.offset { continue }
            cursors[path] = Cursor(file: identity, offset: file.offset, state: state, witness: file.appendWitness)
        }
        return report(now: now)
    }

    func changed(_ paths: [String], cache: [String: FileParse], now: Date = .now) -> Report {
        for path in Set(paths.filter(source.accepts).map(source.canonical)) {
            let url = URL(fileURLWithPath: path)
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                $0.isRegularFile == true && $0.isSymbolicLink != true
            }) == true, let identity = LedgerFileIdentity(url) else { cursors[path] = nil; continue }
            var cursor = cursors[path]
            if let baseline = source.cachedFile(path, in: cache), let state = baseline.codex, state.waits != nil, let file = baseline.indexIdentity,
               file.device == identity.device, file.inode == identity.inode, baseline.offset > (cursor?.offset ?? -1) {
                cursor = Cursor(file: file, offset: baseline.offset, state: state, witness: baseline.appendWitness)
            }
            if let c = cursor, c.file == identity { cursors[path] = c; continue }
            if let c = cursor, c.file.device != identity.device || c.file.inode != identity.inode ||
                identity.bytes <= c.offset || c.witness != UsageLoader.appendWitness(url: url, through: c.offset) {
                cursor = nil
                cursors[path] = nil
            }
            // Heavy bursts use the full ledger reader, which calls checkpoints after catching up.
            let start = cursor?.offset ?? 0, length = Int(identity.bytes) - start
            guard length > 0, length <= 2 * 1024 * 1024, let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            do {
                try handle.seek(toOffset: UInt64(start))
                var parsed = FileParse(modified: now, size: Int(identity.bytes))
                parsed.codex = cursor?.state
                parsed.offset = start
                if let data = try handle.read(upToCount: length) { UsageLoader.consume(data, into: &parsed, kind: .codex) }
                if parsed.offset > start, let state = parsed.codex {
                    cursors[path] = Cursor(file: identity, offset: parsed.offset, state: state,
                                           witness: UsageLoader.appendWitness(url: url, through: parsed.offset))
                }
            } catch { continue }
        }
        return report(now: now)
    }

    private func report(now: Date) -> Report {
        version += 1
        var report = Report(version: version)
        var spans: [String: ConsentSpan] = [:], sessions: [String: AgentSignal] = [:]
        for cursor in cursors.values {
            guard let state = cursor.state.waits, let id = cursor.state.sessionId else { continue }
            if let signal = state.signal(session: id, project: UsageLoader.projectName(cwd: cursor.state.cwd), at: now),
               sessions[id].map({ $0.observed < signal.observed }) ?? true { sessions[id] = signal }
            for span in state.spans where now.timeIntervalSince(span.end) < ConsentLedger.retention { spans[span.id] = span }
        }
        report.sessions = Array(sessions.values)
        report.spans = Array(spans.values.sorted { $0.end < $1.end }.suffix(512))
        return report
    }
}

extension UsageStore {
    func startCodexWaitMonitoring() {
        let root = settings.codexEnabled && !isDemo ? SourceLocator.resolved(settings.codexPath) : nil
        guard root != codexWaitRoot else { return }
        codexWaitRoot = root
        consent.setPermissionRoot(root)
        codexWaitFeed = root.map { CodexWaitFeed(root: $0) }
        codexWaitVersion = 0
        consent.replaceCodex(sessions: [], spans: [])
        restoreCodexWaitFiles()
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
