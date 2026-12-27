import Foundation

/// Only structured execution metadata lives here. Commands, prompts, patches and tool results are discarded.
enum ExecutionActivityKind: String, CaseIterable, Sendable, Identifiable, Codable {
    case model, command, edit, search, connector, agent, compaction, image, plan, other
    case retry, question, auxiliary
    var countsAsTool: Bool { self != .model && self != .retry && self != .question && self != .auxiliary }
    var id: String { rawValue }
    var label: String {
        switch self {
        case .model: tr("模型响应")
        case .command: tr("命令 / 测试")
        case .edit: tr("文件编辑")
        case .search: tr("搜索")
        case .connector: tr("连接器")
        case .agent: tr("子代理")
        case .compaction: tr("上下文压缩")
        case .image: tr("图像")
        case .plan: tr("计划")
        case .retry: tr("重试等待")
        case .question: tr("用户提问")
        case .auxiliary: tr("辅助请求")
        case .other: tr("其他工具")
        }
    }
    static func parse(_ type: String) -> Self? {
        switch type {
        case "Reasoning", "AgentMessage": .model
        case "CommandExecution": .command
        case "FileChange": .edit
        case "WebSearch", "Extension": .search
        case "McpToolCall": .connector
        case "SubAgentActivity", "CollabAgentToolCall": .agent
        case "ContextCompaction": .compaction
        case "ImageView", "ImageGeneration": .image
        case "Plan": .plan
        case "FunctionCall": .other
        default: nil // UserMessage / FunctionCallOutput are not additional operations.
        }
    }
}

struct ExecutionActivity: Identifiable, Sendable, Codable {
    var id: String
    var threadID: String
    var turnID: String
    var kind: ExecutionActivityKind
    var startedAt: Date?
    var endedAt: Date
    var durationMs: Double?
    var status: String = "recorded"
    var exitCode: Int?
    var fileChanges = 0
    var isPartial = false
}

struct ExecutionCompaction: Identifiable, Sendable, Codable {
    var id: String
    var threadID: String
    var turnID: String?
    var date: Date
    var sessionID: String { threadID }
}

struct ExecutionThread: Identifiable, Sendable, Codable {
    var id: String
    var parentID: String?
    var forkParentID: String?
    /// Threads saved before multi-client recording belong to Codex.
    var client: Client? = nil
    var label = tr("主会话")
    var model = ""
}

/// A plan snapshot contains counts only. Step text and tool arguments never enter the index.
struct ExecutionPlanProgress: Hashable, Sendable, Codable {
    let completed: Int
    let total: Int
    let observedAt: Date

    init?(_ value: Any?, at date: Date) {
        guard let steps = value as? [[String: Any]], !steps.isEmpty else { return nil }
        let states = steps.compactMap { $0["status"] as? String }
        guard states.count == steps.count, states.allSatisfy({ ["pending", "in_progress", "completed"].contains($0) })
        else { return nil }
        completed = states.filter { $0 == "completed" }.count
        total = steps.count
        observedAt = date
    }
}

struct ExecutionTurnRecord: Identifiable, Sendable, Codable {
    var id: String
    var threadID: String
    var ownerIsExplicit = false
    var rootTurnID: String?
    var startedAt: Date?
    var endedAt: Date?
    var observedAt: Date
    var durationMs: Double?
    var firstTokenMs: Double?
    var model = ""
    var effort = "unknown"
    var effortDate: Date?
    var requestedSpeed: String?
    var collaboration: String?
    var contextLimit: Int?
    var status = "inProgress"
    var plan: ExecutionPlanProgress?
    var streamErrorAt: Date?

    mutating func updatePlan(_ steps: Any?, at date: Date) {
        guard date >= (plan?.observedAt ?? .distantPast) else { return }
        if let next = ExecutionPlanProgress(steps, at: date) { plan = next }
        else if let empty = steps as? [Any], empty.isEmpty { plan = nil }
    }
}

struct ExecutionLedger: Sendable, Codable {
    var turns: [String: ExecutionTurnRecord] = [:]
    var activities: [String: ExecutionActivity] = [:]
    var threads: [String: ExecutionThread] = [:]
    var compactions: [String: ExecutionCompaction] = [:]

    /// During a multi-file refresh, resolve owners once after the last file.
    /// An explicit owner can arrive either before or after the compaction.
    mutating func merge(_ other: ExecutionLedger, resolveOwners: Bool = true) {
        for (id, thread) in other.threads where threads[id] == nil { threads[id] = thread }
        for (id, activity) in other.activities { activities[id] = activity }
        for (id, mark) in other.compactions { compactions[id] = mark }
        for (id, incoming) in other.turns {
            guard var old = turns[id] else { turns[id] = incoming; continue }
            if threads[old.threadID]?.client == .claudeCode {
                var latest = incoming.observedAt > old.observedAt ||
                    (incoming.observedAt == old.observedAt && incoming.endedAt != nil) ? incoming : old
                if old.status == "branched" || incoming.status == "branched" {
                    latest.status = "branched"
                    latest.startedAt = nil
                    latest.endedAt = nil
                    latest.durationMs = nil
                }
                turns[id] = latest
                continue
            }
            if incoming.ownerIsExplicit { old.threadID = incoming.threadID; old.ownerIsExplicit = true }
            old.rootTurnID = incoming.rootTurnID ?? old.rootTurnID
            if let start = incoming.startedAt { old.startedAt = min(old.startedAt ?? start, start) }
            if let end = incoming.endedAt, old.endedAt.map({ end >= $0 }) ?? true {
                // Retain timing and terminal state from the same lifecycle observation.
                old.durationMs = incoming.durationMs ?? (old.endedAt == end ? old.durationMs : nil)
                old.endedAt = end
                old.status = incoming.status
            } else if old.endedAt == nil {
                old.durationMs = incoming.durationMs ?? old.durationMs
            }
            old.firstTokenMs = incoming.firstTokenMs ?? old.firstTokenMs
            if !incoming.model.isEmpty { old.model = incoming.model }
            if incoming.effort != "unknown" { old.effort = incoming.effort; old.effortDate = incoming.effortDate }
            old.requestedSpeed = incoming.requestedSpeed ?? old.requestedSpeed
            old.collaboration = incoming.collaboration ?? old.collaboration
            old.contextLimit = incoming.contextLimit ?? old.contextLimit
            if let plan = incoming.plan, plan.observedAt > (old.plan?.observedAt ?? .distantPast) { old.plan = plan }
            if let fault = incoming.streamErrorAt { old.streamErrorAt = max(old.streamErrorAt ?? fault, fault) }
            old.observedAt = max(old.observedAt, incoming.observedAt)
            turns[id] = old
        }
        if resolveOwners { resolveCompactionOwners() }
    }

    mutating func resolveCompactionOwners() {
        // Lifecycle rows often omit thread_id. An explicit response/item
        // owner supersedes copied history. Do not copy the entire dictionary
        // on each pass by mutating it while an iterator is alive.
        var changes: [(id: String, thread: String)] = []
        for (id, mark) in compactions {
            guard let turnID = mark.turnID, let owner = turns[turnID],
                  owner.ownerIsExplicit, owner.threadID != mark.threadID else { continue }
            changes.append((id, owner.threadID))
        }
        for change in changes { compactions[change.id]?.threadID = change.thread }
    }

    func scoped(to client: Client) -> Self {
        func includes(_ id: String) -> Bool { (threads[id]?.client ?? .codex) == client }
        return Self(turns: turns.filter { includes($0.value.threadID) },
                    activities: activities.filter { includes($0.value.threadID) },
                    threads: threads.filter { includes($0.key) },
                    compactions: compactions.filter { includes($0.value.threadID) })
    }

    var fingerprint: String {
        var h = Hasher()
        for t in turns.values.sorted(by: { $0.id < $1.id }) {
            h.combine(t.id); h.combine(t.threadID); h.combine(t.startedAt); h.combine(t.endedAt)
            h.combine(t.durationMs); h.combine(t.firstTokenMs); h.combine(t.model); h.combine(t.effort); h.combine(t.rootTurnID); h.combine(t.ownerIsExplicit)
            h.combine(t.contextLimit); h.combine(t.status); h.combine(t.requestedSpeed); h.combine(t.collaboration)
            h.combine(t.plan); h.combine(t.streamErrorAt)
        }
        for a in activities.values.sorted(by: { $0.id < $1.id }) {
            h.combine(a.id); h.combine(a.startedAt); h.combine(a.endedAt); h.combine(a.status); h.combine(a.durationMs)
            h.combine(a.threadID); h.combine(a.turnID); h.combine(a.kind); h.combine(a.exitCode); h.combine(a.fileChanges)
        }
        for t in threads.values.sorted(by: { $0.id < $1.id }) { h.combine(t.id); h.combine(t.parentID); h.combine(t.forkParentID); h.combine(t.label); h.combine(t.model); h.combine(t.client) }
        for c in compactions.values.sorted(by: { $0.id < $1.id }) { h.combine(c.id); h.combine(c.threadID); h.combine(c.date); h.combine(c.turnID) }
        return String(h.finalize())
    }
}

struct ExecutionTurn: Identifiable, Sendable {
    var id: String
    var threadID: String
    var rootTurnID: String?
    var project = ""
    var model = ""
    var effort = "unknown"
    var measuredThinkingMs: Double?
    var measuredThinkingCount = 0
    var actualSpeeds: Set<String> = []
    var startedAt: Date?
    var endedAt: Date?
    var date: Date
    var durationMs: Double?
    var firstTokenMs: Double?
    var contextLimit: Int?
    var totals = Totals()
    var activities: [ExecutionActivity] = []
    /// Union of observed tool intervals. Never a sum of parallel operations.
    var toolBusyMs: Double?
    /// Wall-clock interval not covered by observed tool intervals; not model thinking time.
    var unassignedMs: Double?
    var status = "recorded"
    var isPartial = false
    var responseIDs: [String] = []
    var fullyPricedResponses = 0
}

struct ExecutionHealthPoint: Identifiable, Sendable {
    var id: String
    var threadID: String
    var turnID: String?
    var date: Date
    var promptTokens: Int
    var contextLimit: Int?
    var cacheShare: Double
    var occupancy: Double? { contextLimit.flatMap { $0 > 0 ? Double(promptTokens) / Double($0) : nil } }
}

struct ExecutionAgent: Identifiable, Sendable {
    var id: String
    var parentID: String?
    var forkParentID: String?
    var label: String
    var model: String
    var depth = 0
    var directTokens = 0
    var directCost = 0.0
    var subtreeTokens = 0
    var subtreeCost = 0.0
    var unpriced = 0
    var subtreeUnpriced = 0
    var childrenIDs: [String] = []
}

struct ExecutionMatrixCell: Identifiable, Sendable {
    var model: String
    var effort: String
    var turns = 0
    var tokens = 0
    var cost = 0.0
    var unpriced = 0
    var usageSamples = 0
    var pricedSamples = 0
    var entirelyUnpriced = false
    var durationSamples = 0
    var firstTokenSamples = 0
    var medianDurationMs: Double?
    var medianFirstTokenMs: Double?
    var id: String { model + "|" + effort }
}

struct ExecutionToolSummary: Identifiable, Sendable {
    var kind: ExecutionActivityKind
    var count = 0
    var timedCount = 0
    /// Per-operation sum for ranking only; may overlap, never displayed as total wall-clock duration.
    var summedDurationMs = 0.0
    var nonzeroExits = 0
    var fileChanges = 0
    var id: String { kind.rawValue }
}

struct ExecutionCoverage: Sendable {
    var turns = 0
    var timedTurns = 0
    var firstTokenTurns = 0
    var responses = 0
    var linkedResponses = 0
    var contextResponses = 0
    var pricedResponses = 0
    var activities = 0
    var positionedActivities = 0
    var unpriced: Int { responses - pricedResponses }
}

struct ExecutionSnapshot: Sendable {
    var interval = DateInterval() { didSet { initialHealthSeries = nil } }
    var turns: [ExecutionTurn] = []
    var activities: [ExecutionActivity] = []
    var agents: [ExecutionAgent] = []
    var matrix: [ExecutionMatrixCell] = []
    var tools: [ExecutionToolSummary] = []
    var slowestTools: [ExecutionActivity] = []
    var partners = ToolPartners()
    var compactions: [ExecutionCompaction] = [] { didSet { initialHealthSeries = nil } }
    var health: [ExecutionHealthPoint] = [] { didSet { initialHealthSeries = nil } }
    var coverage = ExecutionCoverage()
    private(set) var initialHealthSeries: ExecutionHealthSeries?

    func healthSeries(for sessionID: String?) -> ExecutionHealthSeries {
        let threadID = sessionID ?? health.last?.threadID
        if let initialHealthSeries, initialHealthSeries.threadID == threadID { return initialHealthSeries }
        return ExecutionHealthSeries(snapshot: self, sessionID: sessionID)
    }

    func scoped(to sessionID: String) -> ExecutionSnapshot {
        var copy = self
        copy.turns = turns.filter { $0.threadID == sessionID }
        copy.activities = activities.filter { $0.threadID == sessionID }
        copy.compactions = compactions.filter { $0.threadID == sessionID }
        copy.health = health.filter { $0.threadID == sessionID }
        var related: Set<String> = [sessionID]
        var cursor = agents.first { $0.id == sessionID }?.parentID
        while let id = cursor, related.insert(id).inserted { cursor = agents.first { $0.id == id }?.parentID }
        var children = agents.first { $0.id == sessionID }?.childrenIDs ?? []
        while let id = children.popLast(), related.insert(id).inserted { children += agents.first { $0.id == id }?.childrenIDs ?? [] }
        copy.agents = agents.filter { related.contains($0.id) }
        copy.coverage = Self.coverage(turns: copy.turns, activities: copy.activities, health: copy.health)
        copy.matrix = Self.matrix(copy.turns)
        (copy.tools, copy.slowestTools) = Self.tools(copy.activities)
        copy.partners = ToolPartners(turns: copy.turns)
        // Scoping retains precisely this session's requests and compression marks.
        if let threadID = copy.turns.first?.threadID {
            copy.initialHealthSeries = initialHealthSeries?.threadID == threadID
                ? initialHealthSeries : copy.healthSeries(for: threadID)
        }
        return copy
    }

    static func build(ledger source: ExecutionLedger, events: [UsageEvent], costs: [LedgerCharge], interval: DateInterval,
                      vendor: Vendor?, client: Client? = nil) -> ExecutionSnapshot {
        let ledger = client.map { source.scoped(to: $0) } ?? source
        func includes(_ e: UsageEvent) -> Bool {
            e.client != .chat && e.kind == .request && (client == nil || e.client == client)
        }
        func executionThread(_ e: UsageEvent) -> String {
            if let id = e.turnID, let owner = ledger.turns[id], owner.ownerIsExplicit { return owner.threadID }
            return e.sessionId
        }
        var result = ExecutionSnapshot(interval: interval)
        var byTurn: [String: ExecutionTurn] = [:]
        var allowedThreads = Set<String>()
        var direct: [String: Totals] = [:]
        var threadVendors: [String: Set<Vendor>] = [:]
        var modelsByTurn: [String: Set<String>] = [:]
        var vendorsByTurn: [String: Set<Vendor>] = [:]
        for (index, e) in events.enumerated() {
            if index.isMultiple(of: 512), Task.isCancelled { return result }
            guard includes(e) else { continue }
            threadVendors[executionThread(e), default: []].insert(e.vendor)
            if let turnID = e.turnID { modelsByTurn[turnID, default: []].insert(e.model); vendorsByTurn[turnID, default: []].insert(e.vendor) }
        }
        func inside(_ date: Date) -> Bool { date >= interval.start && date < interval.end }
        for (index, e) in events.enumerated() {
            if index.isMultiple(of: 512), Task.isCancelled { return result }
            guard includes(e), inside(e.date), vendor == nil || e.vendor == vendor else { continue }
            let thread = executionThread(e)
            allowedThreads.insert(thread)
            let cost = costs.indices.contains(index) ? costs[index] : .unknown
            direct[thread, default: Totals()].add(e, cost: cost)
            let key = e.turnID ?? "unlinked:" + e.client.rawValue + ":" + (e.recordID.isEmpty ? String(index) : e.recordID)
            var turn = byTurn[key] ?? ExecutionTurn(id: key, threadID: thread, date: e.date)
            turn.totals.add(e, cost: cost); turn.responseIDs.append(e.recordID)
            if let effort = e.mode.effort {
                turn.effort = turn.effort == "unknown" || turn.effort == effort ? effort : "mixed"
            }
            if let speed = e.mode.speed { turn.actualSpeeds.insert(speed) }
            if let ms = e.mode.thinkingMs {
                turn.measuredThinkingMs = (turn.measuredThinkingMs ?? 0) + Double(ms)
                turn.measuredThinkingCount += 1
            }
            if e.kind == .request, !cost.incomplete { turn.fullyPricedResponses += 1 }
            turn.project = e.project
            turn.model = (modelsByTurn[key]?.count ?? 0) > 1 ? tr("多模型") : e.model
            turn.rootTurnID = e.rootTurnID; turn.contextLimit = e.contextWindow
            if e.turnID == nil { turn.status = "unlinked" }
            byTurn[key] = turn
            if e.kind == .request {
                result.health.append(ExecutionHealthPoint(id: e.recordID, threadID: thread, turnID: e.turnID, date: e.date,
                    promptTokens: e.promptSize, contextLimit: e.contextWindow,
                    cacheShare: e.promptSize > 0 ? Double(e.cacheRead) / Double(e.promptSize) : 0))
            }
        }
        func allowed(_ thread: String, model: String) -> Bool {
            guard let vendor else { return true }
            if !model.isEmpty && model != "gpt-unknown" { return Vendor.detect(model: model, hint: .openai) == vendor }
            // A mixed-vendor thread is not evidence for an unlabelled turn's provider.
            return threadVendors[thread] == Set([vendor])
        }
        for row in ledger.turns.values {
            if Task.isCancelled { return result }
            let overlaps: Bool
            if let start = row.startedAt {
                overlaps = start < interval.end && (row.endedAt.map { $0 >= interval.start } ?? true)
            } else { overlaps = inside(row.endedAt ?? row.observedAt) }
            guard byTurn[row.id] != nil || (allowed(row.threadID, model: row.model) && overlaps) else { continue }
            var turn = byTurn[row.id] ?? ExecutionTurn(id: row.id, threadID: row.threadID, date: row.endedAt ?? row.startedAt ?? row.observedAt)
            turn.threadID = row.threadID
            turn.rootTurnID = row.rootTurnID ?? turn.rootTurnID
            turn.startedAt = row.startedAt; turn.endedAt = row.endedAt
            turn.date = row.endedAt ?? row.startedAt ?? row.observedAt
            let knownStart = row.startedAt ?? row.endedAt.flatMap { end in row.durationMs.map { end.addingTimeInterval(-$0 / 1000) } }
            turn.isPartial = knownStart.map { $0 < interval.start } ?? false
            if let vendor, let providers = vendorsByTurn[row.id], providers != Set([vendor]) { turn.isPartial = true }
            if let end = row.endedAt, end >= interval.end { turn.isPartial = true }
            turn.durationMs = turn.isPartial ? nil : row.durationMs
            turn.firstTokenMs = turn.isPartial ? nil : row.firstTokenMs
            if turn.model.isEmpty { turn.model = row.model }
            if turn.effort == "unknown" { turn.effort = row.effort }
            turn.contextLimit = row.contextLimit ?? turn.contextLimit
            turn.status = row.status
            byTurn[row.id] = turn; allowedThreads.insert(row.threadID)
        }
        for original in ledger.activities.values {
            if Task.isCancelled { return result }
            let overlaps = original.startedAt.map { $0 < interval.end && original.endedAt >= interval.start } ?? inside(original.endedAt)
            guard overlaps, allowed(original.threadID, model: ledger.turns[original.turnID]?.model ?? "") else { continue }
            var item = original
            if let start = original.startedAt {
                item.isPartial = start < interval.start || original.endedAt >= interval.end
                item.startedAt = max(start, interval.start)
                item.endedAt = min(original.endedAt, interval.end)
                if item.isPartial { item.durationMs = nil }
            }
            var turn = byTurn[item.turnID] ?? ExecutionTurn(id: item.turnID, threadID: item.threadID, date: item.endedAt)
            if let row = ledger.turns[item.turnID] {
                if turn.model.isEmpty { turn.model = row.model }
                if turn.effort == "unknown" { turn.effort = row.effort }
            }
            turn.activities.append(item); byTurn[item.turnID] = turn
            result.activities.append(item); allowedThreads.insert(item.threadID)
        }
        result.compactions = ledger.compactions.values.filter { mark in
            inside(mark.date) && allowed(mark.threadID, model: mark.turnID.flatMap { ledger.turns[$0]?.model } ?? ledger.threads[mark.threadID]?.model ?? "")
        }.sorted { $0.date < $1.date }
        for (id, var turn) in byTurn {
            if Task.isCancelled { return result }
            turn.activities.sort { ($0.startedAt ?? $0.endedAt) < ($1.startedAt ?? $1.endedAt) }
            let timed = turn.activities.filter { $0.kind.countsAsTool }.compactMap { activity -> DateInterval? in
                guard let start = activity.startedAt, activity.endedAt >= start else { return nil }
                let a = max(max(start, interval.start), turn.startedAt ?? start)
                let b = min(min(activity.endedAt, interval.end), turn.endedAt ?? activity.endedAt)
                return b >= a ? DateInterval(start: a, end: b) : nil
            }
            if !timed.isEmpty { turn.toolBusyMs = unionDuration(timed) * 1000 }
            if let total = turn.durationMs, let busy = turn.toolBusyMs { turn.unassignedMs = max(0, total - busy) }
            byTurn[id] = turn
        }
        result.turns = byTurn.values.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        result.activities.sort { $0.endedAt > $1.endedAt }
        result.health.sort { $0.date < $1.date }
        guard !Task.isCancelled else { return result }
        result.coverage = coverage(turns: result.turns, activities: result.activities, health: result.health)
        result.matrix = matrix(result.turns)
        (result.tools, result.slowestTools) = tools(result.activities)
        guard !Task.isCancelled else { return result }
        result.partners = ToolPartners(turns: result.turns)
        result.agents = agents(ledger.threads, direct: direct, active: allowedThreads)
        // Compute the first visible chart alongside the snapshot, before publication on the main actor.
        if !Task.isCancelled, let thread = result.turns.first?.threadID {
            result.initialHealthSeries = ExecutionHealthSeries(snapshot: result, sessionID: thread)
        }
        return result
    }

    static func unionDuration(_ spans: [DateInterval]) -> Double {
        let sorted = spans.sorted { $0.start < $1.start }
        guard var current = sorted.first else { return 0 }
        var seconds = 0.0
        for span in sorted.dropFirst() {
            if span.start <= current.end { current = DateInterval(start: current.start, end: max(current.end, span.end)) }
            else { seconds += current.duration; current = span }
        }
        return seconds + current.duration
    }

    static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter { $0.isFinite && $0 >= 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let i = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[i - 1] + sorted[i]) / 2 : sorted[i]
    }

    private static func coverage(turns: [ExecutionTurn], activities: [ExecutionActivity], health: [ExecutionHealthPoint]) -> ExecutionCoverage {
        let realTurns = turns.filter { $0.status != "unlinked" }
        return ExecutionCoverage(turns: realTurns.count, timedTurns: realTurns.filter { $0.durationMs != nil }.count,
            firstTokenTurns: realTurns.filter { $0.firstTokenMs != nil }.count,
            responses: turns.reduce(0) { $0 + $1.totals.requests },
            linkedResponses: realTurns.reduce(0) { $0 + $1.totals.requests },
            contextResponses: health.filter { $0.occupancy != nil }.count,
            pricedResponses: turns.reduce(0) { $0 + $1.fullyPricedResponses },
            activities: activities.count, positionedActivities: activities.filter { $0.startedAt != nil }.count)
    }

    private static func matrix(_ turns: [ExecutionTurn]) -> [ExecutionMatrixCell] {
        let grouped = Dictionary(grouping: turns) { $0.model + "|" + $0.effort }
        return grouped.values.compactMap { matches -> ExecutionMatrixCell? in
            // Preserve the matrix's existing distinction: totals and timings
            // require linked turns, while sample coverage uses all matching rows.
            let rows = matches.filter { $0.status != "unlinked" }
            guard let first = rows.first else { return nil }
            let durations = rows.compactMap(\.durationMs), firstTokens = rows.compactMap(\.firstTokenMs)
            var usage = 0, priced = 0
            for row in matches {
                let totals = row.totals
                if totals.requests > 0 { usage += 1 }
                if totals.pricedRecords > 0 { priced += 1 }
            }
            return ExecutionMatrixCell(model: first.model, effort: first.effort, turns: rows.count,
                tokens: rows.reduce(0) { $0 + $1.totals.total }, cost: rows.reduce(0) { $0 + $1.totals.cost },
                unpriced: rows.reduce(0) { $0 + $1.totals.unpriced }, usageSamples: usage, pricedSamples: priced,
                entirelyUnpriced: usage > 0 && priced == 0, durationSamples: durations.count,
                firstTokenSamples: firstTokens.count, medianDurationMs: median(durations), medianFirstTokenMs: median(firstTokens))
        }.sorted { $0.model == $1.model ? $0.effort < $1.effort : $0.model < $1.model }
    }

    private static func tools(_ activities: [ExecutionActivity]) -> ([ExecutionToolSummary], [ExecutionActivity]) {
        var grouped: [ExecutionActivityKind: ExecutionToolSummary] = [:]
        var slowest: [ExecutionActivity] = []
        for activity in activities where activity.kind.countsAsTool && activity.status != "requested" {
            var summary = grouped[activity.kind] ?? ExecutionToolSummary(kind: activity.kind)
            summary.count += 1
            if let code = activity.exitCode, code != 0 { summary.nonzeroExits += 1 }
            summary.fileChanges += activity.fileChanges
            if let duration = activity.durationMs {
                summary.timedCount += 1
                summary.summedDurationMs += duration
                // Keep a bounded, stable top 12 across all tool kinds. Equal
                // durations retain the snapshot's most-recent-first order.
                let index = slowest.firstIndex { ($0.durationMs ?? 0) < duration } ?? slowest.count
                if index < 12 {
                    slowest.insert(activity, at: index)
                    if slowest.count > 12 { slowest.removeLast() }
                }
            }
            grouped[activity.kind] = summary
        }
        let tools = grouped.values.sorted { $0.count == $1.count ? $0.kind.rawValue < $1.kind.rawValue : $0.count > $1.count }
        return (tools, slowest)
    }

    private static func agents(_ threads: [String: ExecutionThread], direct: [String: Totals], active: Set<String>) -> [ExecutionAgent] {
        var included = active
        for id in active {
            var cursor = threads[id]?.parentID, seen: Set<String> = [id]
            while let parent = cursor, seen.insert(parent).inserted {
                included.insert(parent); cursor = threads[parent]?.parentID
            }
        }
        var nodes: [String: ExecutionAgent] = [:]
        for id in included.sorted() {
            let raw = threads[id], totals = direct[id] ?? Totals()
            var parent = raw?.parentID
            var cursor = parent, seen: Set<String> = [id]
            while let next = cursor {
                if !seen.insert(next).inserted { parent = nil; break }
                cursor = threads[next]?.parentID
            }
            nodes[id] = ExecutionAgent(id: id, parentID: parent, forkParentID: raw?.forkParentID,
                label: raw?.label ?? tr("未关联会话"), model: raw?.model ?? "", directTokens: totals.total,
                directCost: totals.cost, subtreeTokens: totals.total, subtreeCost: totals.cost,
                unpriced: totals.unpriced, subtreeUnpriced: totals.unpriced)
        }
        for id in nodes.keys.sorted() {
            if let parent = nodes[id]?.parentID { nodes[parent]?.childrenIDs.append(id) }
        }
        func descendants(_ id: String) -> [String] {
            var output: [String] = [], pending = [id], seen = Set<String>()
            while let next = pending.popLast(), seen.insert(next).inserted {
                output.append(next); pending += nodes[next]?.childrenIDs ?? []
            }
            return output
        }
        for id in nodes.keys.sorted() {
            let members = descendants(id)
            nodes[id]?.subtreeTokens = members.reduce(0) { $0 + (direct[$1]?.total ?? 0) }
            nodes[id]?.subtreeCost = members.reduce(0) { $0 + (direct[$1]?.cost ?? 0) }
            nodes[id]?.subtreeUnpriced = members.reduce(0) { $0 + (direct[$1]?.unpriced ?? 0) }
            var cursor = nodes[id]?.parentID, depth = 0
            while let parent = cursor { depth += 1; cursor = nodes[parent]?.parentID }
            nodes[id]?.depth = depth
        }
        var ordered: [ExecutionAgent] = []
        func visit(_ id: String) { guard let node = nodes[id] else { return }; ordered.append(node); for child in node.childrenIDs.sorted() { visit(child) } }
        for root in nodes.keys.sorted() where nodes[root]?.parentID == nil { visit(root) }
        return ordered
    }
}

/// Consumes the existing decoded JSONL rows; it never performs another file scan.
enum ExecutionParser {
    static func consume(type: String, payload p: [String: Any], date: Date, state st: inout CodexState,
                        ledger: inout ExecutionLedger) {
        func number(_ value: Any?) -> Double? {
            guard let n = value as? NSNumber, String(cString: n.objCType) != "c", n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
            return n.doubleValue
        }
        func milliseconds(_ value: Any?) -> Date? { number(value).map { Date(timeIntervalSince1970: $0 / 1000) } }
        func seconds(_ value: Any?) -> Date? { number(value).map { Date(timeIntervalSince1970: $0) } }
        func touch(_ turnID: String, thread: String?, explicit: Bool = false) -> ExecutionTurnRecord {
            var row = ledger.turns[turnID] ?? ExecutionTurnRecord(id: turnID, threadID: thread ?? st.sessionId ?? "", observedAt: date)
            if let thread, explicit { row.threadID = thread; row.ownerIsExplicit = true }
            row.observedAt = max(row.observedAt, date)
            return row
        }
        if type == "session_meta", st.sessionId == nil,
           let id = p["id"] as? String ?? p["session_id"] as? String {
            let source = p["source"] as? [String: Any]
            let subagent = source?["subagent"] as? [String: Any]
            let spawn = subagent?["thread_spawn"] as? [String: Any]
            let parent = p["parent_thread_id"] as? String ?? spawn?["parent_thread_id"] as? String
            let nickname = p["agent_nickname"] as? String ?? spawn?["agent_nickname"] as? String
            // Nicknames are short labels; never retain filesystem/agent paths or instructions.
            let label = nickname.map { String($0.replacingOccurrences(of: "\n", with: " ").prefix(48)) } ?? (parent == nil ? tr("主会话") : tr("子代理"))
            ledger.threads[id] = ExecutionThread(id: id, parentID: parent, forkParentID: p["forked_from_id"] as? String, label: label)
            return
        }
        let subtype = p["type"] as? String ?? ""
        let turnID = p["turn_id"] as? String
        if let turnID, turnID != st.currentTurnID {
            st.currentTurnID = turnID
            st.currentContextWindow = ledger.turns[turnID]?.contextLimit
        }
        if type == "response_item", subtype == "function_call", p["name"] as? String == "update_plan",
           let id = turnID ?? st.currentTurnID, let raw = p["arguments"] as? String, raw.utf8.count <= 262_144,
           let args = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
            ledger.turns[id]?.updatePlan(args["plan"], at: date)
        } else if type == "event_msg", subtype == "stream_error", let id = turnID ?? st.currentTurnID,
                  var row = ledger.turns[id] {
            row.streamErrorAt = max(row.streamErrorAt ?? date, date)
            ledger.turns[id] = row
            if p["will_retry"] as? Bool == true || number(p["retry_delay_ms"]) != nil {
                let key = row.threadID + "|" + id + "|retry|" + String(date.timeIntervalSince1970)
                ledger.activities[key] = ExecutionActivity(id: key, threadID: row.threadID, turnID: id, kind: .retry,
                                                          endedAt: date, status: "retrying")
            }
        } else if type == "turn_context", let id = turnID {
            st.currentTurnID = id
            var row = touch(id, thread: st.sessionId)
            row.model = p["model"] as? String ?? row.model
            let mode = p["collaboration_mode"] as? [String: Any]
            let settings = mode?["settings"] as? [String: Any]
            if let effort = RequestMode.level(p["effort"] ?? p["reasoning_effort"] ?? settings?["reasoning_effort"]) {
                row.effort = effort
                row.effortDate = date
            }
            row.requestedSpeed = RequestMode.tier(p["service_tier"] ?? settings?["service_tier"])
            if let collaboration = mode?["mode"] as? String, ["default", "plan", "execute", "pair_programming"].contains(collaboration) {
                row.collaboration = collaboration
            }
            if let limit = p["model_context_window"] as? Int, limit > 0 { row.contextLimit = limit; st.currentContextWindow = limit }
            ledger.turns[id] = row
            if let sid = st.sessionId { ledger.threads[sid]?.model = row.model }
        } else if type == "token_usage_record", let id = turnID {
            let thread = p["thread_id"] as? String ?? p["session_id"] as? String
            if let thread { st.currentThreadID = thread }
            st.currentTurnID = id
            var row = touch(id, thread: thread, explicit: thread != nil)
            row.rootTurnID = p["root_turn_id"] as? String ?? row.rootTurnID
            if row.model.isEmpty { row.model = st.model }
            row.contextLimit = row.contextLimit ?? st.currentContextWindow
            ledger.turns[id] = row
        } else if type == "event_msg", ["task_started", "task_complete", "turn_aborted"].contains(subtype), let id = turnID {
            st.currentTurnID = id
            let thread = p["thread_id"] as? String
            var row = touch(id, thread: thread ?? st.sessionId, explicit: thread != nil)
            if subtype == "task_started" {
                st.currentContextWindow = nil
                row.startedAt = seconds(p["started_at"]) ?? date
                if row.endedAt == nil { row.status = "inProgress" }
                if let limit = p["model_context_window"] as? Int, limit > 0 { row.contextLimit = limit; st.currentContextWindow = limit }
            } else {
                row.endedAt = seconds(p["completed_at"]) ?? date
                row.durationMs = number(p["duration_ms"])
                row.firstTokenMs = number(p["time_to_first_token_ms"])
                row.status = subtype == "turn_aborted" ? "interrupted" : "completed"
            }
            ledger.turns[id] = row
        } else if type == "event_msg", subtype == "token_count", let info = p["info"] as? [String: Any],
                  let limit = info["model_context_window"] as? Int, limit > 0 {
            st.currentContextWindow = limit
            if let id = st.currentTurnID { ledger.turns[id]?.contextLimit = limit }
        } else if type == "event_msg", subtype == "item_completed", let item = p["item"] as? [String: Any],
                  let type = item["type"] as? String, let kind = ExecutionActivityKind.parse(type),
                  let itemID = item["id"] as? String, let id = turnID,
                  let thread = p["thread_id"] as? String ?? st.sessionId {
            st.currentThreadID = thread; st.currentTurnID = id
            var row = touch(id, thread: thread, explicit: p["thread_id"] != nil)
            if row.model.isEmpty { row.model = st.model }
            if kind == .plan { row.updatePlan(item["steps"] ?? item["plan"], at: date) }
            ledger.turns[id] = row
            let end = milliseconds(p["completed_at_ms"]) ?? date
            let candidateStart = milliseconds(p["started_at_ms"])
            let start = candidateStart.flatMap { $0 <= end ? $0 : nil }
            let duration = item["duration"] as? [String: Any]
            let measuredDuration = duration.flatMap { d -> Double? in
                guard let sec = number(d["secs"]) else { return nil }
                return sec * 1000 + (number(d["nanos"]) ?? 0) / 1_000_000
            }
            let elapsed = start.map { end.timeIntervalSince($0) * 1000 }
            let changes = (item["changes"] as? [String: Any])?.count ?? (item["changes"] as? [[String: Any]])?.count ?? 0
            let key = thread + "|" + id + "|" + itemID
            ledger.activities[key] = ExecutionActivity(id: key, threadID: thread, turnID: id, kind: kind,
                startedAt: start, endedAt: end, durationMs: measuredDuration ?? elapsed,
                status: item["status"] as? String ?? "recorded", exitCode: item["exit_code"] as? Int, fileChanges: changes)
        } else if type == "compacted" {
            let latest = p["latest_token_usage_record"] as? [String: Any]
            // Embedded usage can belong to inherited parent history. Current turn ownership takes precedence.
            let turn = p["turn_id"] as? String ?? st.currentTurnID ?? latest?["turn_id"] as? String
            let owner = turn.flatMap { ledger.turns[$0]?.threadID }
            let thread = p["thread_id"] as? String ?? p["session_id"] as? String ?? owner
                ?? st.currentThreadID ?? st.sessionId ?? latest?["thread_id"] as? String ?? latest?["session_id"] as? String
            guard let thread else { return }
            let responseID = p["compaction_response_id"] as? String
            let id = responseID.map { "cxcompact:" + $0 } ?? "cxcompact:\(turn ?? thread)|\(date.timeIntervalSince1970)"
            ledger.compactions[id] = ExecutionCompaction(id: id, threadID: thread, turnID: turn, date: date)
            // latest_token_usage_record is historical context, never another chargeable event.
        }
    }
}
