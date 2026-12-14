import Darwin
import SwiftUI

/// The live readout keeps only counters and disambiguated project names. Full accounting,
/// including historical estimates, continues to use the regular ledger.
struct BoostReading: Equatable, Sendable {
    let id: String
    let date: Date
    let tokens: Int
    let project: String
    let model: String
    let scope: UsageScope
    let cost: Double?

    init?(_ event: UsageEvent, scope: UsageScope, since: Date, cost: Double? = nil) {
        guard event.date >= since, event.kind == .request, event.client != .chat,
              !event.recordID.isEmpty, event.total > 0,
              scope.client == nil || scope.client == event.client,
              scope.vendor == nil || scope.vendor == event.vendor else { return nil }
        self.cost = cost
        id = event.recordID
        date = event.date
        tokens = event.total
        project = event.project
        model = event.model
        self.scope = scope
    }
}

struct BoostCounter {
    struct Readout: Equatable {
        var tokens = 0
        var requests = 0
        var latest: BoostReading?
    }

    let start: Date
    let scope: UsageScope
    private var confirmed: [String: BoostReading] = [:]
    private var pending: [String: (reading: BoostReading, arrived: Date)] = [:]

    init(start: Date, scope: UsageScope) {
        self.start = start
        self.scope = scope
    }

    mutating func append(_ readings: [BoostReading], at now: Date) {
        for row in readings where row.scope == scope {
            let previous = pending[row.id]?.reading.tokens ?? confirmed[row.id]?.tokens ?? 0
            if row.tokens > previous { pending[row.id] = (row, now) }
        }
    }

    /// A scan can race an append. Keep observations made after the scan began until
    /// the next confirmed snapshot, and count each response ID only once.
    mutating func reconcile(sorted events: [UsageEvent], scannedFrom cutoff: Date) {
        let first = events.partitioningIndex { $0.date >= start }
        confirmed.removeAll(keepingCapacity: true)
        for event in events[first...] {
            if let row = BoostReading(event, scope: scope, since: start) { confirmed[row.id] = row }
        }
        pending = pending.filter { key, item in
            item.arrived > cutoff && item.reading.tokens > (confirmed[key]?.tokens ?? 0)
        }
    }

    var outstanding: [String: BoostReading] { pending.mapValues(\.reading) }

    /// A newer dashboard build may supersede the one started by a scan. Keep the
    /// observed value on screen until a snapshot containing that response is installed.
    func projection(over snapshot: Snapshot, retaining previous: [String: BoostReading]) -> [String: BoostReading] {
        var result = outstanding
        for (id, item) in previous where result[id] == nil && (confirmed[id]?.tokens ?? 0) >= item.tokens &&
            snapshot.includesBoost(item) && (snapshot.boostBasis[id]?.tokens ?? 0) < item.tokens {
            result[id] = item
        }
        return result
    }

    func readout(project: String?) -> Readout {
        var result = Readout()
        func include(_ row: BoostReading) {
            guard project == nil || row.project == project else { return }
            result.tokens += row.tokens
            result.requests += 1
            if let last = result.latest, last.date > row.date || (last.date == row.date && last.id >= row.id) { return }
            result.latest = row
        }
        for row in confirmed.values where pending[row.id] == nil { include(row) }
        for item in pending.values { include(item.reading) }
        return result
    }
}

/// File notifications are coalesced; the fast path never walks directories or inflates archives.
/// Read at most 2 MiB per changed file. Larger writes, rotations and legacy cumulative-only
/// logs are reconciled by the usual background scan.
actor BoostTail {
    struct Root: Equatable, Sendable {
        let path: String
        private let aliases: [String]
        let client: Client

        init(path: String, client: Client) {
            self.client = client
            // FSEvents, directory enumeration and the configured source can disagree
            // on /tmp vs /private/tmp. Resolve once per root, never per changed file.
            if let resolved = Darwin.realpath(path, nil) {
                defer { free(resolved) }
                self.path = String(cString: resolved)
            } else {
                self.path = path
            }
            let standardized = (self.path as NSString).standardizingPath
            aliases = Array(Set([path, standardized]).subtracting([self.path])).sorted()
        }

        func canonical(_ file: String) -> String {
            guard !file.hasPrefix(path + "/"), let alias = aliases.first(where: { file.hasPrefix($0 + "/") }) else { return file }
            return path + file.dropFirst(alias.count)
        }

        func cachedFile(_ physical: String, in cache: [String: FileParse]) -> FileParse? {
            if let found = cache[physical] { return found }
            for alias in aliases {
                if let found = cache[alias + physical.dropFirst(path.count)] { return found }
            }
            return nil
        }

        func accepts(_ file: String) -> Bool {
            guard file.hasSuffix(".jsonl"), file.hasPrefix(path + "/") || aliases.contains(where: { file.hasPrefix($0 + "/") })
            else { return false }
            switch client {
            case .codex: return true
            case .claudeCode:
                return (path != SourceLocator.coworkRoot && !aliases.contains(SourceLocator.coworkRoot)) || file.contains("/.claude/projects/")
            case .antigravity:
                return file.hasSuffix("/.system_generated/logs/transcript.jsonl") ||
                    file.hasSuffix("/.system_generated/logs/transcript_full.jsonl") || AntigravityFiles.isCapture(file)
            case .chat, .harness: return false
            }
        }
    }

    private struct Cursor {
        var identity: LedgerFileIdentity
        var offset: Int
        var codex: CodexState?
        var witness: Data?
        var hasRecords = false
        // Only counters from blocks newer than the last ledger scan. Never retain raw messages.
        var claude: [String: UsageEvent] = [:]
    }

    struct Batch: Sendable {
        var rows: [BoostReading] = []
        var requiresScan = false
    }

    private var cursors: [String: Cursor] = [:]

    func read(paths: Set<String>, roots: [Root], cache: [String: FileParse], catalog: ProjectCatalog,
              scope: UsageScope, since: Date, book: PriceBook) -> Batch {
        var result = Batch()
        var allowance = 6 * 1024 * 1024
        var names: [String: String] = [:]
        for changed in paths {
            guard !Task.isCancelled else { break }
            guard let root = roots.first(where: { $0.accepts(changed) }) else { continue }
            let path = root.canonical(changed)
            let cached = root.cachedFile(path, in: cache)
            let url = URL(fileURLWithPath: path)
            guard let info = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
                  info.isSymbolicLink == false, info.isRegularFile == true, let identity = LedgerFileIdentity(url) else { continue }
            var cursor = cursors[path]
            if let parsed = cached, let previous = parsed.indexIdentity,
               cursor == nil || previous.inode != cursor?.identity.inode || previous.device != cursor?.identity.device ||
                parsed.offset >= (cursor?.offset ?? 0) || previous == identity {
                cursor = Cursor(identity: previous, offset: parsed.offset, codex: parsed.codex,
                                witness: parsed.appendWitness, hasRecords: parsed.hasRecords)
            }
            var position = cursor ?? Cursor(identity: identity, offset: 0)
            let size = Int(identity.bytes)
            guard position.identity.inode == identity.inode, position.identity.device == identity.device,
                  size >= position.offset, size - position.offset <= min(allowance, 2 * 1024 * 1024) else {
                cursors[path] = nil
                result.requiresScan = true
                continue
            }
            if size == position.offset && position.identity == identity { continue }
            allowance -= size - position.offset
            if let witness = position.witness, witness != UsageLoader.appendWitness(url: url, through: position.offset) {
                cursors[path] = nil
                result.requiresScan = true
                continue
            }
            guard size > position.offset else {
                // A same-size rewrite has no append to consume. Re-anchor on the next regular scan.
                cursors[path] = nil
                result.requiresScan = true
                continue
            }
            guard let input = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? input.close() }
            do { try input.seek(toOffset: UInt64(position.offset)) } catch { continue }
            guard let data = try? input.read(upToCount: size - position.offset), data.contains(0x0a) else { continue }
            var chunk = FileParse(modified: .now, size: size)
            chunk.offset = position.offset
            if root.client == .codex { chunk.codex = position.codex ?? CodexState() }
            if root.client == .antigravity { chunk.antigravitySession = AntigravityFiles.session(for: url) }
            UsageLoader.consume(data, into: &chunk, kind: root.client)
            position.identity = identity
            position.offset = chunk.offset
            position.codex = chunk.codex
            position.hasRecords = position.hasRecords || chunk.hasRecords
            if !position.hasRecords && !chunk.fallback.isEmpty { result.requiresScan = true }
            position.witness = UsageLoader.appendWitness(url: url, through: chunk.offset)
            for (key, raw) in chunk.events {
                var event = raw
                if root.client == .claudeCode {
                    let previous = position.claude[key] ?? Self.claudeResponse(key, in: cached)
                    event = Self.mergedBlock(raw, previous: previous)
                    position.claude[key] = event
                }
                guard event.date >= since else { continue }
                event.recordID = key
                let key = event.projectDirectory ?? event.project
                if let name = names[key] {
                    event.project = name
                } else {
                    let ref = ProjectCatalog.resolve(directory: event.projectDirectory, fallback: event.project)
                    event.project = catalog.projects[ref.id] == nil ? ref.name : catalog.label(ref.id)
                    names[key] = event.project
                }
                if let reading = BoostReading(event, scope: scope, since: since, cost: book.cost(event)) {
                    result.rows.append(reading)
                }
            }
            cursors[path] = position
        }
        return result
    }

    private static func claudeResponse(_ key: String, in file: FileParse?) -> UsageEvent? {
        guard let file else { return nil }
        if let i = file.claude?.responses[key]?.index { return file.events[i].event }
        // Restored disk entries omit the in-memory parser state. This lookup is off the UI thread.
        return file.fromIndex ? file.events.last(where: { $0.key == key })?.event : nil
    }

    /// Match ClaudeParser's first timestamp and per-field high-water marks across tail reads.
    private static func mergedBlock(_ new: UsageEvent, previous old: UsageEvent?) -> UsageEvent {
        let write = max(old?.cacheWrite ?? 0, new.cacheWrite)
        let hour = max(old?.write1h ?? 0, new.write1h)
        var event = UsageEvent(date: old?.date ?? new.date, sessionId: old?.sessionId ?? new.sessionId,
                               project: old?.project ?? new.project, model: new.model, vendor: new.vendor, client: new.client,
                               input: max(old?.input ?? 0, new.input), output: max(old?.output ?? 0, new.output),
                               write5m: write - hour, write1h: hour, cacheRead: max(old?.cacheRead ?? 0, new.cacheRead),
                               fast: old?.fast == true || new.fast)
        event.projectDirectory = old?.projectDirectory ?? new.projectDirectory
        event.searches = max(old?.searches ?? 0, new.searches)
        return event
    }
}

@MainActor @Observable
final class BoostMonitor {
    private(set) var started: Date?
    private(set) var project: String?
    private(set) var readout = BoostCounter.Readout()
    private(set) var outstanding: [String: BoostReading] = [:]
    private(set) var conserving = false
    var enabled: Bool { started != nil }
    var acceptsRapidUpdates: Bool { enabled && visible && !conserving }
    @ObservationIgnored private var counter: BoostCounter?
    @ObservationIgnored private weak var store: UsageStore?
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var roots: [BoostTail.Root] = []
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var activeFiles: BoostFileWatch?
    @ObservationIgnored private var tail: BoostTail?
    @ObservationIgnored private var paths = Set<String>()
    @ObservationIgnored private var worker: Task<Void, Never>?

    func toggle(in owner: UsageStore) {
        store = owner
        reset(scope: enabled ? nil : owner.scope)
    }

    func reset(scope: UsageScope?) {
        disconnect()
        started = scope == nil ? nil : .now
        counter = scope.map { BoostCounter(start: started ?? .now, scope: $0) }
        project = nil
        readout = .init()
        outstanding = [:]
        connect()
    }

    func select(_ selection: String?) {
        project = selection
        publish()
    }

    func setVisibility(_ isVisible: Bool, conserving energySaving: Bool) {
        guard visible != isVisible || conserving != energySaving else { return }
        visible = isVisible
        conserving = energySaving
        connect()
    }

    func reconcile(_ events: [UsageEvent], scannedFrom cutoff: Date) {
        guard enabled else { return }
        counter?.reconcile(sorted: events, scannedFrom: cutoff)
        publish()
        connect()
    }

    private func publish() {
        let next = counter?.readout(project: project) ?? .init()
        if next != readout { readout = next }
        if let snapshot = store?.snapshot { updateProjection(over: snapshot) }
    }

    func updateProjection(over snapshot: Snapshot) {
        guard let counter else { return }
        let pending = counter.projection(over: snapshot, retaining: outstanding)
        if pending != outstanding { outstanding = pending }
    }

    private func connect() {
        guard acceptsRapidUpdates, let store, !store.isDemo else { disconnect(); return }
        let candidates: [BoostTail.Root] = store.sources.filter {
            $0.enabled && $0.client != .chat && $0.client != .harness &&
            (store.scope.client == nil || store.scope.client == $0.client)
        }.flatMap { source in
            source.locations.filter(\.exists).map { BoostTail.Root(path: $0.path, client: source.client) }
        }
        guard !candidates.isEmpty else { disconnect(); return }
        let recent = store.cache.compactMap { path, file -> (String, Date)? in
            guard let root = candidates.first(where: { $0.accepts(path) }) else { return nil }
            return (root.canonical(path), file.modified)
        }.sorted { $0.1 > $1.1 }.prefix(6).map(\.0)
        if roots == candidates {
            activeFiles?.track(recent)
            return
        }
        disconnect()
        roots = candidates
        let reader = BoostTail()
        tail = reader
        let changes: @Sendable ([String]) -> Void = { [weak self] changed in
            Task { @MainActor in
                guard let self, self.tail === reader else { return }
                self.enqueue(changed)
            }
        }
        watcher = DirectoryWatcher(paths: roots.map(\.path), latency: 0.18, fileEvents: true, onChange: changes)
        activeFiles = BoostFileWatch(onChange: changes)
        enqueue(recent)
    }

    private func disconnect() {
        worker?.cancel()
        worker = nil
        activeFiles = nil
        watcher = nil
        tail = nil
        roots = []
        paths.removeAll()
    }

    private func enqueue(_ changed: [String]) {
        let affected = changed.compactMap { path in roots.first(where: { $0.accepts(path) })?.canonical(path) }
        guard !affected.isEmpty, let reader = tail, let since = started else { return }
        activeFiles?.track(affected)
        for path in affected.prefix(12) where paths.count < 12 { paths.insert(path) }
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, self.tail === reader, let store = self.store, !Task.isCancelled {
                guard !self.paths.isEmpty else { self.worker = nil; return }
                let batch = self.paths
                self.paths.removeAll()
                let update = await reader.read(paths: batch, roots: self.roots, cache: store.cache, catalog: store.projectCatalog,
                                             scope: store.scope, since: since, book: store.settings.priceBook)
                guard self.tail === reader, !Task.isCancelled else { return }
                if !update.rows.isEmpty {
                    self.counter?.append(update.rows, at: .now)
                    self.publish()
                }
                if update.requiresScan || !update.rows.isEmpty { store.requestReload(boostWrite: true) }
            }
        }
    }
}

/// Built alongside the selected totals, only for response IDs in the current Boost run.
struct BoostBasis: Sendable {
    let tokens: Int
    let cost: Double?
}

private extension Snapshot {
    func includesBoost(_ item: BoostReading) -> Bool {
        vendor == item.scope.vendor && client == item.scope.client &&
            item.date >= interval.start && item.date < interval.end
    }
}

struct BoostProjection {
    var tokens: Int
    var amount: PricedAmount

    init(snapshot: Snapshot, pending: [String: BoostReading]) {
        tokens = snapshot.totals.total
        amount = snapshot.totals.amount
        for item in pending.values where snapshot.includesBoost(item) {
            // Claude can append another cumulative block after the request timestamp.
            // Replace the already-priced contribution by ID, preserving coverage counts.
            if let prior = snapshot.boostBasis[item.id] {
                guard item.tokens > prior.tokens else { continue }
                tokens -= prior.tokens
                if let cost = prior.cost {
                    amount.value = max(0, amount.value - cost)
                    amount.pricedRecords -= 1
                } else {
                    amount.unpriced -= 1
                }
            }
            tokens += item.tokens
            amount.add(item.cost)
        }
    }
}
