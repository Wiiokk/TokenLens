import Foundation

enum ReplayKind: String, Sendable {
    case request = "请求", activity = "工具活动", compaction = "压缩", switchModel = "模型切换"
}

struct ReplayMark: Identifiable, Sendable {
    let id: String
    let session: String
    let project: String
    let date: Date
    var end: Date?
    let kind: ReplayKind
    let detail: String
    var recordID: String?
}

struct ReplayLane: Identifiable, Sendable {
    let project: String
    let marks: [ReplayMark]
    var id: String { project }
    var label: String { project.isEmpty ? tr("未归属项目") : project }
}

struct DayReplay: Sendable {
    let interval: DateInterval
    let marks: [ReplayMark]
    let lanes: [ReplayLane]
    let requests: Int
    private let activities: [ReplayMark]
    private let latestEnds: [Date]

    func activeTools(at date: Date) -> [ReplayMark] {
        var lo = 0
        var hi = activities.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if activities[mid].date <= date { lo = mid + 1 } else { hi = mid }
        }
        var active: [ReplayMark] = []
        var i = lo - 1
        while i >= 0 && latestEnds[i] > date {
            let item = activities[i]
            if let end = item.end, end > date { active.append(item) }
            i -= 1
        }
        return active
    }


    private struct TurnKey: Hashable {
        let session: String
        let turn: String
    }

    // The ledger arrives in chronological order. Session attribution may span midnight.
    static func build(day: Date, calendar: Calendar = .current, events: [UsageEvent],
                      ledger: ExecutionLedger, compactions: [Compaction], vendor: Vendor?,
                      projectID: String? = nil, catalog: ProjectCatalog = .init()) -> Self {
        let interval = calendar.dateInterval(of: .day, for: day)!
        func inside(_ date: Date) -> Bool { date >= interval.start && date < interval.end }

        var marks: [ReplayMark] = []
        var sessions: [String: Attribution] = [:]
        var turns: [TurnKey: Attribution] = [:]
        var previous: [String: (Date, String)] = [:]
        var requests = 0
        for event in events where event.kind == .request && event.client != .chat {
            let root = projectID == nil ? nil : (event.sourceProjectID.map(catalog.rootID) ?? event.project)
            sessions[event.sessionId, default: Attribution()].include(event, root: root)
            if let turn = event.turnID {
                turns[TurnKey(session: event.sessionId, turn: turn), default: Attribution()].include(event, root: root)
            }
            guard root == projectID, event.date < interval.end else { continue }
            let last = previous.updateValue((event.date, event.model), forKey: event.sessionId)
            guard inside(event.date), vendor == nil || event.vendor == vendor else { continue }
            let name = Pricing.displayName(event.model)
            marks.append(ReplayMark(id: "r|" + event.recordID, session: event.sessionId, project: event.project,
                                    date: event.date, kind: .request, detail: name + " · " + Fmt.tokens(event.total) + " Token",
                                    recordID: event.recordID))
            requests += 1
            if let last, last.0 < event.date, last.1 != event.model,
               !last.1.hasSuffix("-unknown"), !event.model.hasSuffix("-unknown") {
                marks.append(ReplayMark(id: "m|" + event.recordID, session: event.sessionId, project: event.project,
                    date: event.date, kind: .switchModel, detail: Pricing.displayName(last.1) + " → " + name,
                    recordID: event.recordID))
            }
        }

        func project(session: String, turn: String?, model: String?) -> String? {
            let owner = turn.flatMap { turns[TurnKey(session: session, turn: $0)] } ?? sessions[session]
            if let projectID, owner?.roots != [projectID] { return nil }
            if let vendor {
                if let owner {
                    guard owner.vendors == [vendor] else { return nil }
                } else {
                    guard let model, !model.isEmpty, !model.hasSuffix("-unknown"),
                          Vendor.detect(model: model) == vendor else { return nil }
                }
            }
            guard let names = owner?.projects, names.count == 1 else { return "" }
            return names.first
        }

        for item in ledger.activities.values where item.kind != .model {
            guard let start = item.startedAt, item.endedAt > start,
                  start < interval.end, item.endedAt > interval.start,
                  let lane = project(session: item.threadID, turn: item.turnID, model: ledger.turns[item.turnID]?.model)
            else { continue }
            marks.append(ReplayMark(id: "a|" + item.id, session: item.threadID, project: lane,
                date: max(start, interval.start), end: min(item.endedAt, interval.end),
                kind: .activity, detail: item.kind.label))
        }
        let detailedMarkIDs = Set(compactions.map(\.id))
        for mark in ledger.compactions.values where inside(mark.date) && !detailedMarkIDs.contains(mark.id) {
            let model = mark.turnID.flatMap { ledger.turns[$0]?.model } ?? ledger.threads[mark.threadID]?.model
            if let lane = project(session: mark.threadID, turn: mark.turnID, model: model) {
                marks.append(ReplayMark(id: "c|" + mark.id, session: mark.threadID, project: lane,
                    date: mark.date, kind: .compaction, detail: tr("上下文压缩")))
            }
        }
        for mark in compactions where inside(mark.date) {
            if let lane = project(session: mark.sessionId, turn: nil, model: mark.model) {
                marks.append(ReplayMark(id: "cc|" + mark.id, session: mark.sessionId, project: lane,
                    date: mark.date, kind: .compaction, detail: mark.trigger == "manual" ? tr("手动压缩") : tr("会话压缩")))
            }
        }
        marks.sort { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        let groups = Dictionary(grouping: marks, by: \.project)
        var lanes = groups.map { ReplayLane(project: $0.key, marks: $0.value) }
        lanes.sort { left, right in
            if left.marks.count == right.marks.count { return left.project < right.project }
            return left.marks.count > right.marks.count
        }
        let activities = marks.filter { $0.end != nil }
        var latest = interval.start
        let latestEnds = activities.map { item in
            latest = max(latest, item.end ?? item.date)
            return latest
        }
        return Self(interval: interval, marks: marks, lanes: lanes, requests: requests,
                    activities: activities, latestEnds: latestEnds)
    }

    /// Last mark at or before the cursor; nil during the empty portion before the first mark.
    func index(at cursor: Date) -> Int? {
        var lo = 0
        var hi = marks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if marks[mid].date <= cursor { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lo - 1 : nil
    }

    private struct Attribution {
        var vendors: Set<Vendor> = []
        var projects: Set<String> = []
        var roots: Set<String> = []
        mutating func include(_ event: UsageEvent, root: String?) {
            if let root { roots.insert(root) }
            vendors.insert(event.vendor)
            projects.insert(event.project)
        }
    }
}
