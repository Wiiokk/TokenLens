import Foundation

/// An unordered pair of distinct tool categories. A turn appears only once per pair.
struct ToolPair: Hashable, Identifiable, Sendable {
    let first: ExecutionActivityKind
    let second: ExecutionActivityKind
    var id: String { first.rawValue + "|" + second.rawValue }

    init?(_ a: ExecutionActivityKind, _ b: ExecutionActivityKind) {
        guard a != b else { return nil }
        (first, second) = a.rawValue < b.rawValue ? (a, b) : (b, a)
    }
}

struct ToolPartners: Sendable {
    var kinds: [ExecutionActivityKind] = []
    var together: [ToolPair: [Int]] = [:]
    var overlapping: [ToolPair: [Int]] = [:]
    var toolTurns = 0
    var timedTurns = 0

    init(turns: [ExecutionTurn] = []) {
        var observed = Set<ExecutionActivityKind>()
        for (index, turn) in turns.enumerated() {
            let tools = turn.activities.filter {
                $0.threadID == turn.threadID && $0.turnID == turn.id && $0.kind.countsAsTool && $0.kind != .compaction && $0.status != "requested"
            }
            let types = Array(Set(tools.map(\.kind)))
            guard !types.isEmpty else { continue }
            toolTurns += 1
            observed.formUnion(types)
            for (position, kind) in types.enumerated() {
                for other in types.dropFirst(position + 1) {
                    if let pair = ToolPair(kind, other) { together[pair, default: []].append(index) }
                }
            }

            // A reported duration cannot establish concurrency. Use recorded, scoped start/end pairs.
            let spans = tools.compactMap { activity -> (Date, Date, ExecutionActivityKind)? in
                guard let start = activity.startedAt, start < activity.endedAt else { return nil }
                return (start, activity.endedAt, activity.kind)
            }.sorted { $0.0 < $1.0 }
            var latestEnd: [ExecutionActivityKind: Date] = [:]
            var matches = Set<ToolPair>()
            for (start, end, kind) in spans {
                for (other, until) in latestEnd where until > start {
                    if let pair = ToolPair(kind, other) { matches.insert(pair) }
                }
                latestEnd[kind] = max(latestEnd[kind] ?? end, end)
            }
            if latestEnd.count >= 2 { timedTurns += 1 }
            for pair in matches { overlapping[pair, default: []].append(index) }
        }
        kinds = ExecutionActivityKind.allCases.filter(observed.contains)
    }
}
