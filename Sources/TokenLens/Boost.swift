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
    let provider: HomeProvider
    let cost: LedgerCharge
    let pricingRevision: Int

    init?(_ event: UsageEvent, scope: UsageScope, since: Date, cost: LedgerCharge = .unknown, pricingRevision: Int = 0) {
        guard event.date >= since, event.kind == .request, event.client != .chat,
              !event.recordID.isEmpty, event.total > 0,
              scope.client == nil || scope.client == event.client,
              scope.vendor == nil || scope.vendor == event.vendor else { return nil }
        self.cost = cost
        self.pricingRevision = pricingRevision
        id = event.recordID
        date = event.date
        tokens = event.total
        project = event.project
        model = event.model
        self.scope = scope
        self.provider = .hudProvider(event.client)
    }
}

struct BoostCounter {
    struct Readout: Equatable {
        var tokens = 0
        var requests = 0
        var latest: BoostReading?

        mutating func include(_ row: BoostReading, replacing prior: BoostReading? = nil) {
            tokens += row.tokens - (prior?.tokens ?? 0)
            if prior == nil { requests += 1 }
            if let last = latest, last.date > row.date || (last.date == row.date && last.id > row.id) { return }
            latest = row
        }
    }

    let start: Date
    let scope: UsageScope
    private var confirmed: [String: BoostReading] = [:]
    private var pending: [String: (reading: BoostReading, arrived: Date)] = [:]
    private var all = Readout()
    private var byProject: [String: Readout] = [:]
    private var byProvider: [HomeProvider: Readout] = [:]
    private var byProviderProject: [HomeProvider: [String: Readout]] = [:]

    init(start: Date, scope: UsageScope) {
        self.start = start
        self.scope = scope
    }

    @discardableResult
    mutating func append(_ readings: [BoostReading], at now: Date) -> Bool {
        var rebuild = false, changed = false
        for row in readings where row.scope == scope && row.date >= start {
            let previous = pending[row.id]?.reading ?? confirmed[row.id]
            guard row.tokens > (previous?.tokens ?? 0) else { continue }
            pending[row.id] = (row, now)
            changed = true
            // A renamed project or a corrected earlier timestamp can change the previous leader.
            if let previous, previous.project != row.project || previous.provider != row.provider || previous.date > row.date { rebuild = true }
            if !rebuild { include(row, replacing: previous) }
        }
        if rebuild { rebuildReadouts() }
        return changed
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
        rebuildReadouts()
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

    private mutating func include(_ row: BoostReading, replacing previous: BoostReading? = nil) {
        all.include(row, replacing: previous)
        byProvider[row.provider, default: Readout()].include(row, replacing: previous)
        byProviderProject[row.provider, default: [:]][row.project, default: Readout()].include(row, replacing: previous)
        byProject[row.project, default: Readout()].include(row, replacing: previous)
    }

    private mutating func rebuildReadouts() {
        all = Readout()
        byProject.removeAll(keepingCapacity: true)
        byProvider.removeAll(keepingCapacity: true)
        byProviderProject.removeAll(keepingCapacity: true)
        for row in confirmed.values where pending[row.id] == nil { include(row) }
        for item in pending.values { include(item.reading) }
    }

    func providerReadouts(project: String?) -> [HomeProvider: Readout] {
        guard let project else { return byProvider }
        return byProviderProject.compactMapValues { $0[project] }
    }

    func readout(project: String?) -> Readout {
        guard let project else { return all }
        return byProject[project] ?? Readout()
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
            guard file.hasPrefix(path + "/") || aliases.contains(where: { file.hasPrefix($0 + "/") })
            else { return false }
            guard client == .harness || file.hasSuffix(".jsonl") else { return false }
            switch client {
            case .codex: return true
            case .claudeCode:
                return (path != SourceLocator.coworkRoot && !aliases.contains(SourceLocator.coworkRoot)) || file.contains("/.claude/projects/")
            case .antigravity:
                return file.hasSuffix("/.system_generated/logs/transcript.jsonl") ||
                    file.hasSuffix("/.system_generated/logs/transcript_full.jsonl") || AntigravityFiles.isCapture(file)
            case .harness: return HarnessParser.acceptsFile(file)
            case .chat: return false
            }
        }
    }

    /// Preparing a subscription can touch network volumes and thousands of cached paths.
    /// Keep that work and the FSEvents stream's lifecycle off the main actor.
    private var watcher: DirectoryWatcher?

    func prepare(sources: [SourceStatus], scope: UsageScope, cache: [String: FileParse]) -> (roots: [Root], recent: [String]) {
        var roots: [Root] = []
        for source in sources where source.enabled && source.client != .chat &&
            (scope.client == nil || scope.client == source.client) {
            for location in source.locations where location.exists {
                guard !Task.isCancelled else { return ([], []) }
                roots.append(Root(path: location.path, client: source.client))
            }
        }
        guard !roots.isEmpty else { return ([], []) }
        // Keep only the newest six distinct files. An alias must not use two of the six slots.
        var recent: [(path: String, date: Date)] = []
        for (path, file) in cache {
            if Task.isCancelled { return ([], []) }
            if recent.count == 6, let last = recent.last, file.modified < last.date { continue }
            guard let root = roots.first(where: { $0.accepts(path) }) else { continue }
            let physical = root.canonical(path)
            if let index = recent.firstIndex(where: { $0.path == physical }) {
                guard file.modified > recent[index].date else { continue }
                recent.remove(at: index)
            }
            let index = recent.firstIndex {
                file.modified > $0.date || (file.modified == $0.date && physical < $0.path)
            } ?? recent.endIndex
            recent.insert((physical, file.modified), at: index)
            if recent.count > 6 { recent.removeLast() }
        }
        return (roots, recent.map(\.path))
    }

    func subscribe(roots: [Root], onChange: @escaping @Sendable ([String]) -> Void) {
        guard !Task.isCancelled else { return }
        watcher = DirectoryWatcher(paths: roots.map(\.path), latency: 0.18, fileEvents: true, onChange: onChange)
    }

    func unsubscribe() { watcher = nil }

    private struct Cursor {
        var identity: LedgerFileIdentity
        var offset: Int
        var codex: CodexState?
        var witness: Data?
        var harness: HarnessState?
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
              scope: UsageScope, since: Date, book: PriceBook, pricingRevision: Int = 0) -> Batch {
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
            let compressed = root.client == .harness && url.pathExtension != "jsonl"
            let baseline = compressed ? cached?.size : cached?.offset
            var cursor = cursors[path]
            if let parsed = cached, let previous = parsed.indexIdentity, let baseline,
               cursor == nil || previous.inode != cursor?.identity.inode || previous.device != cursor?.identity.device ||
                baseline >= (cursor?.offset ?? 0) || previous == identity {
                cursor = Cursor(identity: previous, offset: baseline, codex: parsed.codex,
                                witness: parsed.appendWitness, harness: parsed.harness, hasRecords: parsed.hasRecords)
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
            if root.client == .harness, !HarnessParser.isCurrentGeneration(url) { continue }
            let data: Data
            if compressed {
                guard let binary = Zstd.binary, let frames = HarnessParser.decodeFrames(at: url, from: position.offset,
                        identity: identity, limit: 6 * 1024 * 1024, binary: binary) else {
                    result.requiresScan = true
                    continue
                }
                data = frames
            } else {
                guard let input = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? input.close() }
                do { try input.seek(toOffset: UInt64(position.offset)) } catch { continue }
                guard let bytes = try? input.read(upToCount: size - position.offset), bytes.contains(0x0a) else { continue }
                data = bytes
            }
            var chunk = FileParse(modified: .now, size: size)
            chunk.offset = position.offset
            if root.client == .harness {
                chunk.harness = position.harness ?? HarnessState()
                chunk.harness?.lastResponse = nil // Indexes into the regular ledger do not address this tail chunk.
            }
            if root.client == .codex { chunk.codex = position.codex ?? CodexState() }
            if root.client == .antigravity { chunk.antigravitySession = AntigravityFiles.session(for: url) }
            UsageLoader.consume(data, into: &chunk, kind: root.client)
            position.identity = identity
            position.offset = compressed ? size : chunk.offset
            position.harness = chunk.harness
            position.codex = chunk.codex
            position.hasRecords = position.hasRecords || chunk.hasRecords
            if !position.hasRecords && !chunk.fallback.isEmpty { result.requiresScan = true }
            position.witness = UsageLoader.appendWitness(url: url, through: position.offset)
            // Restored entries omit ClaudeState. Look up all missing IDs in one pass
            // instead of searching the same historical file once per new block.
            var restored: [String: UsageEvent] = [:]
            if root.client == .claudeCode, let cached, cached.fromIndex, !chunk.events.isEmpty {
                var wanted = Set(chunk.events.compactMap { position.claude[$0.key] == nil ? $0.key : nil })
                for entry in cached.events.reversed() {
                    if wanted.isEmpty || Task.isCancelled { break }
                    if wanted.remove(entry.key) != nil { restored[entry.key] = entry.event }
                }
            }
            for (key, raw) in chunk.events {
                guard !Task.isCancelled else { return result }
                var event = raw
                if root.client == .claudeCode {
                    var previous = position.claude[key] ?? restored[key]
                    if previous == nil, let cached, let index = cached.claude?.responses[key]?.index {
                        previous = cached.events[index].event
                    }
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
                if let reading = BoostReading(event, scope: scope, since: since, cost: book.charge(event), pricingRevision: pricingRevision) {
                    result.rows.append(reading)
                }
            }
            cursors[path] = position
        }
        return result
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
        event.mode = new.mode
        event.mode.speed = new.mode.speed ?? old?.mode.speed
        event.searches = max(old?.searches ?? 0, new.searches)
        event.webCalls = max(old?.webCalls ?? 0, new.webCalls)
        if event.vendor == .deepseek && event.webCalls > 0 {
            var web = DeepSeekWebUsage()
            web.modelSearches = event.searches
            web.modelFetches = event.webCalls - event.searches
            event.deepSeekWeb = web
        }
        return event
    }
}

@MainActor @Observable
final class BoostMonitor {
    private(set) var started: Date?
    private(set) var project: String?
    private(set) var readout = BoostCounter.Readout()
    private(set) var providerReadouts: [HomeProvider: BoostCounter.Readout] = [:]
    private(set) var outstanding: [String: BoostReading] = [:]
    private(set) var conserving = false
    var enabled: Bool { started != nil }
    var acceptsRapidUpdates: Bool { enabled && visible && !conserving }
    @ObservationIgnored private var counter: BoostCounter?
    @ObservationIgnored private weak var store: UsageStore?
    enum Surface { case dashboard, hud }
    private var visibleSurfaces: Set<Surface> = []
    private var visible: Bool { !visibleSurfaces.isEmpty }
    var hudVisible: Bool { visibleSurfaces.contains(.hud) && !conserving }
    @ObservationIgnored private var roots: [BoostTail.Root] = []
    @ObservationIgnored private var connection: Task<Void, Never>?
    @ObservationIgnored private var refreshAfterConnection = false
    @ObservationIgnored private var activeFiles: BoostFileWatch?
    @ObservationIgnored private var tail: BoostTail?
    @ObservationIgnored private var paths = Set<String>()
    @ObservationIgnored private var worker: Task<Void, Never>?

    func toggle(in owner: UsageStore) {
        store = owner
        reset(scope: enabled ? nil : owner.scope)
    }

    // A local update may supply the start of the run it is replacing.
    // Rebuild totals from the scoped ledger instead of trusting saved counts.
    func begin(in owner: UsageStore, since requested: Date?, now: Date = .now) {
        store = owner
        let start = requested.flatMap { (0...86_400).contains(now.timeIntervalSince($0)) ? $0 : nil }
        reset(scope: owner.scope, since: start ?? now)
    }

    func reset(scope: UsageScope?, since: Date = .now) {
        disconnect()
        started = scope == nil ? nil : since
        counter = scope.map { BoostCounter(start: started ?? .now, scope: $0) }
        project = nil
        readout = .init()
        providerReadouts = [:]
        outstanding = [:]
        connect()
    }

    func select(_ selection: String?) {
        project = selection
        publish()
    }

    func setVisibility(_ isVisible: Bool, conserving energySaving: Bool, surface: Surface = .dashboard) {
        let wasActive = acceptsRapidUpdates
        if visibleSurfaces.contains(surface) != isVisible {
            if isVisible { visibleSurfaces.insert(surface) } else { visibleSurfaces.remove(surface) }
        }
        if conserving != energySaving { conserving = energySaving }
        // A second visible surface shares the current descriptors and cursor.
        if wasActive != acceptsRapidUpdates { connect() }
    }

    func reconcile(_ events: [UsageEvent], scannedFrom cutoff: Date) {
        guard enabled else { return }
        counter?.reconcile(sorted: events, scannedFrom: cutoff)
        publish()
        connect()
    }

    /// The rapid path is shared by the header and by the provider readout.
    /// Repeated file notifications for an unchanged request must not replay
    /// a counter, rebuild projections or invalidate the visible dashboard.
    func ingestTail(_ readings: [BoostReading], at now: Date = .now) {
        if counter?.append(readings, at: now) == true { publish() }
    }

    private func publish() {
        let next = counter?.readout(project: project) ?? .init()
        if next != readout { readout = next }
        let split = counter?.providerReadouts(project: project) ?? [:]
        if providerReadouts != split { providerReadouts = split }
        if let snapshot = store?.snapshot { updateProjection(over: snapshot) }
    }

    func updateProjection(over snapshot: Snapshot) {
        guard let counter else { return }
        let pending = counter.projection(over: snapshot, retaining: outstanding)
        if pending != outstanding { outstanding = pending }
    }

    private func connect() {
        guard acceptsRapidUpdates, let store, !store.isDemo else { disconnect(); return }
        // A slow volume can take longer to resolve than the next ledger scan.
        // Coalesce refreshes instead of repeatedly cancelling a subscription before it starts.
        guard connection == nil else { refreshAfterConnection = true; return }
        let sources = store.sources, scope = store.scope, cache = store.cache
        connection = Task { [weak self] in
            let reader = BoostTail()
            let plan = await reader.prepare(sources: sources, scope: scope, cache: cache)
            guard !Task.isCancelled, let self else { return }
            defer {
                if !Task.isCancelled {
                    self.connection = nil
                    if self.refreshAfterConnection {
                        self.refreshAfterConnection = false
                        self.connect()
                    }
                }
            }
            if self.roots == plan.roots {
                self.activeFiles?.track(plan.recent)
                return
            }
            guard !plan.roots.isEmpty else { self.detachReader(); return }
            let changes: @Sendable ([String]) -> Void = { [weak self, weak reader] changed in
                Task { @MainActor in
                    guard let self, let reader, self.tail === reader else { return }
                    self.enqueue(changed)
                }
            }
            await reader.subscribe(roots: plan.roots, onChange: changes)
            guard !Task.isCancelled else { await reader.unsubscribe(); return }
            self.detachReader()
            self.roots = plan.roots
            self.tail = reader
            self.activeFiles = BoostFileWatch(onChange: changes)
            self.enqueue(plan.recent)
        }
    }

    private func disconnect() {
        connection?.cancel()
        connection = nil
        refreshAfterConnection = false
        detachReader()
    }

    private func detachReader() {
        worker?.cancel()
        worker = nil
        activeFiles = nil
        if let previous = tail { Task { await previous.unsubscribe() } }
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
                                             scope: store.scope, since: since, book: store.settings.displayBook,
                                             pricingRevision: store.snapshot.pricingRevision)
                guard self.tail === reader, !Task.isCancelled else { return }
                guard update.requiresScan || !update.rows.isEmpty else { continue }
                self.ingestTail(update.rows)
                // Successful tail reads already reached the live counter above.
                // Re-reading the entire ledger for every ID defeats the tail.
                store.requestReload(boostWrite: update.requiresScan, ambient: !update.requiresScan)
            }
        }
    }
}

/// Built alongside the selected totals, only for response IDs in the current Boost run.
struct BoostBasis: Sendable {
    let tokens: Int
    let cost: LedgerCharge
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
                amount.remove(prior.cost)
            }
            tokens += item.tokens
            // The next ledger refresh prices old pending readings with the new book.
            amount.add(item.pricingRevision == snapshot.pricingRevision ? item.cost : .unknown)
        }
    }
}
