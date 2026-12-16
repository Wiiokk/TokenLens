import Foundation

struct CompactionKey: Hashable, Sendable {
    let session: String
    let date: Date
}

extension UsageEvent {
    /// Parser IDs survive filtering and refresh. Synthetic rows need their original ledger index.
    func ledgerID(at index: Int) -> String {
        recordID.isEmpty ? "fixture:\(sessionId):\(date.timeIntervalSince1970):\(index)" : recordID
    }
}

struct AnalysisRecord: Identifiable, Sendable {
    let id: String
    let event: UsageEvent
    let charge: LedgerCharge
    var cost: Double? { charge.known }
    let parts: [CostPart]
    let title: String

    var modelKey: String { event.vendor.rawValue + "|" + event.model }
    var feed: FeedItem { feed(saved: 0) }
    func feed(saved: Double) -> FeedItem { UsageStore.feedItem(event, id: id, cost: charge, saved: saved) }
}

enum FlowMetric: String, CaseIterable, Identifiable, Sendable {
    case tokens, cost
    var id: String { rawValue }
    var label: String { self == .tokens ? "Token" : tr("API 等价金额") }
}

struct FlowFilter: Equatable, Sendable {
    var projects: Set<String>?
    var models: Set<String>?
    var category: CostCategory?
    var label = ""
    func matches(_ r: AnalysisRecord) -> Bool {
        (projects == nil || projects!.contains(r.event.project))
            && (models == nil || models!.contains(r.modelKey))
            && (category == nil || category!.tokens(r.event) > 0
                || r.parts.contains { $0.category == category && $0.amount > 0 })
    }
}

/// Keeps positions in the immutable analysis snapshot so paging copies only visible records.
struct FlowRecordIndex: Sendable {
    private let records: [AnalysisRecord]
    private let positions: [Int]?
    let totalTokens: Int
    var count: Int { positions?.count ?? records.count }

    init(records: [AnalysisRecord], totalTokens: Int) {
        self.records = records
        self.totalTokens = totalTokens
        positions = nil
    }

    init?(records: [AnalysisRecord], matching filter: FlowFilter, metric: FlowMetric? = nil) {
        var matches: [Int] = []
        var tokens = 0
        for index in records.indices {
            if index.isMultiple(of: 512), Task.isCancelled { return nil }
            let record = records[index]
            if filter.matches(record), filter.contributes(record, to: metric) {
                matches.append(index)
                tokens += record.event.total
            }
        }
        self.records = records
        positions = matches
        totalTokens = tokens
    }

    func page(offset: Int, limit: Int = 100) -> [AnalysisRecord] {
        let end = count - min(max(0, offset), count)
        let start = max(0, end - max(0, limit))
        if let positions { return positions[start..<end].reversed().map { records[$0] } }
        return Array(records[start..<end].reversed())
    }
}

struct FlowNode: Identifiable, Sendable {
    let id: String
    let column: Int
    let label: String
    let value: Double
    let filter: FlowFilter
    let category: CostCategory?
    let members: [String]
}

struct FlowLink: Identifiable, Sendable {
    let source: String
    let target: String
    var value: Double
    let filter: FlowFilter
    var id: String { source + "→" + target }
}

struct FlowGraph: Sendable {
    var nodes: [FlowNode] = []
    var links: [FlowLink] = []
    var routes: [FlowPair: FlowRoute] = [:]
    var total = 0.0
    var unpriced = 0
    var recordCount = 0

    static func build(records: [AnalysisRecord], metric: FlowMetric) -> FlowGraph {
        var graph = FlowGraph()
        graph.recordCount = records.count
        // Aggregate the joint distribution before ranking. Splitting by a model’s global
        // category mix loses the actual contribution of each project that used it.
        var raw: [FlowPair: [CostCategory: Double]] = [:]
        var projectWeights: [String: Double] = [:], modelWeights: [String: Double] = [:]
        var modelNames: [String: String] = [:]
        for (index, record) in records.enumerated() {
            if index.isMultiple(of: 256), Task.isCancelled { return FlowGraph() }
            if record.charge.incomplete { graph.unpriced += 1 }
            let key = FlowPair(project: record.event.project, model: record.modelKey)
            var total = 0.0
            func add(_ category: CostCategory, _ amount: Double) {
                guard amount.isFinite, amount > 0 else { return }
                raw[key, default: [:]][category, default: 0] += amount
                total += amount
            }
            switch metric {
            case .tokens:
                for category in CostCategory.allCases { add(category, Double(category.tokens(record.event))) }
            case .cost:
                for part in record.parts { add(part.category, part.amount) }
            }
            guard total > 0 else { continue }
            projectWeights[key.project, default: 0] += total
            if modelWeights[key.model] == nil { modelNames[key.model] = record.event.model }
            modelWeights[key.model, default: 0] += total
            graph.total += total
        }
        func ranking(_ values: [String: Double]) -> [String] {
            values.keys.filter { values[$0, default: 0] > 0 }.sorted {
                values[$0] == values[$1] ? $0 < $1 : values[$0, default: 0] > values[$1, default: 0]
            }
        }
        let projects = ranking(projectWeights), models = ranking(modelWeights)
        let topProjects = Set(projects.prefix(6)), topModels = Set(models.prefix(6))
        let otherProjects = Set(projects.dropFirst(6)), otherModels = Set(models.dropFirst(6))
        func projectID(_ key: String) -> String { topProjects.contains(key) ? "p:\(key.utf8.count):" + key : "p:other" }
        func modelID(_ key: String) -> String { topModels.contains(key) ? "m:" + key : "m:other" }
        var edgeValues: [String: FlowLink] = [:]
        var categoryValues: [CostCategory: Double] = [:]
        func add(_ source: String, _ target: String, _ value: Double, _ filter: FlowFilter) {
            let key = source + "→" + target
            if var old = edgeValues[key] { old.value += value; edgeValues[key] = old }
            else { edgeValues[key] = FlowLink(source: source, target: target, value: value, filter: filter) }
        }
        for (pair, parts) in raw {
            let p = projectID(pair.project), m = modelID(pair.model)
            let route = FlowPair(project: p, model: m)
            graph.routes[route, default: FlowRoute()].members[pair] = parts
            for (category, amount) in parts {
                graph.routes[route, default: FlowRoute()].totals[category, default: 0] += amount
            }
        }
        for (pair, route) in graph.routes {
            let ps = pair.project == "p:other" ? otherProjects : Set(route.members.keys.map(\.project))
            let ms = pair.model == "m:other" ? otherModels : Set(route.members.keys.map(\.model))
            add(pair.project, pair.model, route.totals.values.reduce(0, +),
                FlowFilter(projects: ps, models: ms, label: tr("项目 → 模型")))
            for (category, value) in route.totals {
                categoryValues[category, default: 0] += value
                add(pair.model, "c:" + category.rawValue, value,
                    FlowFilter(models: ms, category: category, label: tr("模型 → ") + category.label))
            }
        }
        for p in projects.prefix(6) {
            graph.nodes.append(FlowNode(id: projectID(p), column: 0, label: p.isEmpty ? tr("未归属项目") : p,
                                        value: projectWeights[p]!, filter: FlowFilter(projects: [p], label: p),
                                        category: nil, members: [p]))
        }
        if !otherProjects.isEmpty {
            graph.nodes.append(FlowNode(id: "p:other", column: 0, label: tr("其他项目 · \(otherProjects.count)"),
                value: otherProjects.reduce(0) { $0 + projectWeights[$1, default: 0] },
                filter: FlowFilter(projects: otherProjects, label: tr("其他项目")), category: nil,
                members: otherProjects.sorted()))
        }
        for m in models.prefix(6) {
            let label = Pricing.displayName(modelNames[m] ?? m)
            graph.nodes.append(FlowNode(id: modelID(m), column: 1, label: label, value: modelWeights[m]!,
                filter: FlowFilter(models: [m], label: label), category: nil, members: [m]))
        }
        if !otherModels.isEmpty {
            graph.nodes.append(FlowNode(id: "m:other", column: 1, label: tr("其他模型 · \(otherModels.count)"),
                value: otherModels.reduce(0) { $0 + modelWeights[$1, default: 0] },
                filter: FlowFilter(models: otherModels, label: tr("其他模型")), category: nil,
                members: otherModels.sorted()))
        }
        for c in CostCategory.allCases where categoryValues[c, default: 0] > 0 {
            graph.nodes.append(FlowNode(id: "c:" + c.rawValue, column: 2, label: c.label,
                value: categoryValues[c]!, filter: FlowFilter(category: c, label: c.label), category: c, members: []))
        }
        graph.links = edgeValues.values.sorted { $0.id < $1.id }
        return graph
    }
}

struct ChangeInsight: Sendable {
    let project: String
    let current: Int
    let previous: Int
    var delta: Int { current - previous }
    var comparison: String {
        guard previous > 0 else { return tr("新增") }
        return String(format: "%@%.1f%%", delta >= 0 ? "+" : "", Double(delta) / Double(previous) * 100)
    }
}

struct WeeklyReport: Sendable {
    var interval = DateInterval()
    var generatedAt = Date()
    var scope = tr("全部来源")
    var currency: Currency = .cny
    var totals = Totals()
    var previous = Totals()
    var projects: [(name: String, tokens: Int)] = []
    var models: [(name: String, tokens: Int)] = []
    var sessions: [(name: String, tokens: Int)] = []
    var days: [(date: Date, tokens: Int)] = []
    var busiestHour: Int?
    var directWebCalls = 0
    var projectIDs = Set<String>()
    var milestoneCount = 0
    var hasPrevious = false

    var comparison: String {
        if !hasPrevious { return tr("上一时段暂无记录") }
        guard previous.total > 0 else { return totals.total > 0 ? tr("新增用量") : tr("与上一时段持平") }
        let delta = Double(totals.total - previous.total) / Double(previous.total) * 100
        return String(format: tr("较上一等长时段 %@%.1f%%"), locale: AppLanguage.displayLocale, delta >= 0 ? "+" : "", delta)
    }

    static func build(events: [UsageEvent], costs: [LedgerCharge], metas: [String: SessionMeta],
                      vendor: Vendor?, book: PriceBook, now: Date, calendar: Calendar = .current) -> WeeklyReport {
        var report = WeeklyReport()
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))!
        report.interval = DateInterval(start: start, end: now)
        report.generatedAt = now
        report.scope = vendor?.label ?? tr("全部来源")
        report.currency = book.display
        let previousStart = start.addingTimeInterval(-report.interval.duration)
        var projects: [String: Int] = [:], models: [String: Int] = [:], sessions: [String: Int] = [:]
        var days: [Date: Int] = [:], hours: [Int: Int] = [:]
        for (i, e) in events.enumerated() {
            if i.isMultiple(of: 512), Task.isCancelled { return WeeklyReport() }
            guard vendor == nil || e.vendor == vendor else { continue }
            if e.date >= previousStart && e.date < start {
                report.previous.add(e, cost: costs[i]); report.hasPrevious = true
            }
            guard e.date >= start && e.date < now else { continue }
            report.totals.add(e, cost: costs[i])
            report.directWebCalls += e.deepSeekWeb?.directCalls ?? 0
            if e.kind == .request { report.projectIDs.insert(e.sourceProjectID ?? e.project) }
            projects[e.project, default: 0] += e.total
            models[Pricing.displayName(e.model), default: 0] += e.total
            sessions[e.sessionId, default: 0] += e.total
            days[calendar.startOfDay(for: e.date), default: 0] += e.total
            if !e.kind.isHidden { hours[calendar.component(.hour, from: e.date), default: 0] += 1 }
        }
        func ranked(_ values: [String: Int]) -> [(name: String, tokens: Int)] {
            values.map { (name: $0.key, tokens: $0.value) }.sorted {
                $0.tokens == $1.tokens ? $0.name < $1.name : $0.tokens > $1.tokens
            }
        }
        report.projects = Array(ranked(projects).prefix(3))
        report.models = Array(ranked(models).prefix(3))
        report.sessions = Array(ranked(sessions).prefix(3)).map {
            (name: metas[$0.name]?.title ?? tr("未命名会话"), tokens: $0.tokens)
        }
        report.days = (0..<7).map {
            let date = calendar.date(byAdding: .day, value: $0, to: start)!
            return (date, days[date, default: 0])
        }
        report.busiestHour = hours.keys.sorted { hours[$0] == hours[$1] ? $0 < $1 : hours[$0]! > hours[$1]! }.first
        return report
    }
}

struct ReportPrivacy: Equatable {
    var projects = false
    var sessions = false
    var amounts = false
}

/// Only presentation-safe strings leave this projection. Raw prompts, IDs and paths are never exported.
struct ReportPresentation {
    let report: WeeklyReport
    let privacy: ReportPrivacy
    var projectLines: [String] {
        report.projects.enumerated().map { i, p in
            "\(privacy.projects ? Self.safeName(p.name) : tr("项目 \(i + 1)")) · \(Fmt.tokens(p.tokens)) tok"
        }
    }
    var sessionLines: [String] {
        report.sessions.enumerated().map { i, s in
            "\(privacy.sessions ? Self.safeName(s.name) : tr("会话 \(i + 1)")) · \(Fmt.tokens(s.tokens)) tok"
        }
    }
    var money: String? {
        privacy.amounts ? Fmt.coveredMoney(report.totals, digits: 2, currency: report.currency) : nil
    }
    static func safeName(_ text: String) -> String {
        let name = text.contains("/") || text.contains("\\") ? (text.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent : text
        return String(name.replacingOccurrences(of: "\n", with: " ").prefix(72))
    }
}

struct ExplorationSnapshot: Sendable {
    var records: [AnalysisRecord] = []
    private(set) var recordTokens = 0
    private(set) var newestRequests = RequestLogResult()
    var allFlowRecords: FlowRecordIndex { FlowRecordIndex(records: records, totalTokens: recordTokens) }
    var tokenFlow = FlowGraph()
    var costFlow = FlowGraph()
    var insight: ChangeInsight?
    var weekly = WeeklyReport()

    /// The request list needs detail rows. Date changes on the dashboard only need a small project comparison.
    static func recordIndex(events: [UsageEvent], costs: [LedgerCharge], metas: [String: SessionMeta],
                            interval: DateInterval, vendor: Vendor?, book: PriceBook, now: Date, client: Client?) -> Self {
        var result = Self()
        var amount = PricedAmount()
        let lo = events.partitioningIndex { $0.date >= interval.start }
        let hi = events.partitioningIndex { $0.date >= min(interval.end, now) }
        for i in lo..<max(lo, hi) {
            if i.isMultiple(of: 256), Task.isCancelled { return Self() }
            let event = events[i]
            guard vendor == nil || event.vendor == vendor else { continue }
            amount.add(costs[i])
            result.recordTokens += event.total
            result.records.append(record(event, index: i, cost: costs[i], metas: metas, book: book))
        }
        result.newestRequests = .newestFirst(records: result.records, tokens: result.recordTokens, amount: amount,
                                              book: book, scope: .init(interval: interval, vendor: vendor, client: client, currency: book.display))
        return result
    }

    static func changeInsight(events: [UsageEvent], interval: DateInterval, vendor: Vendor?, now: Date) -> ChangeInsight? {
        let elapsedEnd = min(interval.end, now)
        let duration = max(0, elapsedEnd.timeIntervalSince(interval.start))
        let start = interval.start.addingTimeInterval(-duration)
        let lo = events.partitioningIndex { $0.date >= start }
        let hi = events.partitioningIndex { $0.date >= elapsedEnd }
        var current: [String: Int] = [:], previous: [String: Int] = [:]
        for i in lo..<max(lo, hi) {
            if i.isMultiple(of: 512), Task.isCancelled { return nil }
            let event = events[i]
            guard vendor == nil || event.vendor == vendor else { continue }
            if event.date < interval.start { previous[event.project, default: 0] += event.total }
            else { current[event.project, default: 0] += event.total }
        }
        return Set(current.keys).union(previous.keys).lazy.map {
            ChangeInsight(project: $0, current: current[$0, default: 0], previous: previous[$0, default: 0])
        }.filter { $0.delta != 0 }.min {
            abs($0.delta) == abs($1.delta) ? $0.project < $1.project : abs($0.delta) > abs($1.delta)
        }
    }

    static func build(events: [UsageEvent], costs: [LedgerCharge], metas: [String: SessionMeta],
                      interval: DateInterval, vendor: Vendor?, book: PriceBook, now: Date, client: Client? = nil) -> ExplorationSnapshot {
        var result = recordIndex(events: events, costs: costs, metas: metas, interval: interval, vendor: vendor,
                                 book: book, now: now, client: client)
        result.insight = changeInsight(events: events, interval: interval, vendor: vendor, now: now)
        result.tokenFlow = FlowGraph.build(records: result.records, metric: .tokens)
        result.costFlow = FlowGraph.build(records: result.records, metric: .cost)
        result.weekly = WeeklyReport.build(events: events, costs: costs, metas: metas, vendor: vendor, book: book, now: now)
        if let client { result.weekly.scope = localizedLabel(client.rawValue) }
        return result
    }

    static func record(_ e: UsageEvent, index: Int, cost: LedgerCharge, metas: [String: SessionMeta], book: PriceBook) -> AnalysisRecord {
        AnalysisRecord(id: e.ledgerID(at: index),
                       event: e, charge: cost, parts: book.knownComponents(e, charge: cost), title: metas[e.sessionId]?.title ?? tr("未命名会话"))
    }
}

struct SessionTimeline: Sendable {
    var records: [AnalysisRecord] = []
    var compactions: [Compaction] = []
    var totals = Totals()
    var interval = DateInterval()
    var estimatedReplies = 0
    var estimatedReplyTokens = 0
    var requests: [AnalysisRecord] { records.filter { !$0.event.kind.isHidden && $0.event.client != .chat } }
    var measuredRequests: Int { totals.requests - estimatedReplies }

    static func build(events: [UsageEvent], costs: [LedgerCharge], metas: [String: SessionMeta], compactions: [Compaction],
                      sessionID: String, interval: DateInterval?, vendor: Vendor?, book: PriceBook,
                      client: Client? = nil) -> SessionTimeline {
        var result = SessionTimeline()
        for (i, e) in events.enumerated() {
            if i.isMultiple(of: 512), Task.isCancelled { return SessionTimeline() }
            guard e.sessionId == sessionID, client == nil || e.client == client, vendor == nil || e.vendor == vendor,
                  interval.map({ e.date >= $0.start && e.date < $0.end }) ?? true else { continue }
            result.records.append(ExplorationSnapshot.record(e, index: i, cost: costs[i], metas: metas, book: book))
            result.totals.add(e, cost: costs[i])
            if e.client == .chat && !e.kind.isHidden {
                result.estimatedReplies += 1
                result.estimatedReplyTokens += e.total
            }
        }
        if let interval {
            result.interval = interval
            result.compactions = compactions.filter {
                $0.sessionId == sessionID && $0.date >= interval.start && $0.date < interval.end
            }
        } else {
            result.compactions = compactions.filter { $0.sessionId == sessionID }
            let dates = result.records.map { $0.event.date } + result.compactions.map(\.date)
            let start = dates.min() ?? Date()
            result.interval = DateInterval(start: start, end: (dates.max() ?? start).addingTimeInterval(1))
        }
        return result
    }

    /// Keep bucket endpoints and extrema, so peaks and troughs survive drawing reduction.
    static func sampled(_ records: [AnalysisRecord], limit: Int = 800) -> [AnalysisRecord] {
        guard records.count > limit, limit >= 6 else { return records }
        let bucketSize = Int(ceil(Double(records.count) / Double(limit / 6)))
        var output: [AnalysisRecord] = []
        for start in stride(from: 0, to: records.count, by: bucketSize) {
            let end = min(records.count, start + bucketSize)
            let indices = start..<end
            let low = indices.min { records[$0].event.promptSize < records[$1].event.promptSize }!
            let high = indices.max { records[$0].event.promptSize < records[$1].event.promptSize }!
            let outputPeak = indices.max { records[$0].event.output < records[$1].event.output }!
            let costPeak = indices.max { (records[$0].cost ?? 0) < (records[$1].cost ?? 0) }!
            for i in Set([start, low, high, outputPeak, costPeak, end - 1]).sorted() { output.append(records[i]) }
        }
        return output
    }
}


/// Shared by pointer gestures and keyboard zoom controls.
enum TimelineViewport {
    static func selection(start: Date, end: Date, dragWidth: Double) -> ClosedRange<Date>? {
        guard abs(dragWidth) > 8, abs(end.timeIntervalSince(start)) > 0.1 else { return nil }
        return min(start, end)...max(start, end)
    }
    static func zoom(_ domain: ClosedRange<Date>, around date: Date) -> ClosedRange<Date> {
        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard duration > 0.2 else { return domain }
        let span = duration / 2
        let start = max(domain.lowerBound, min(date.addingTimeInterval(-span / 2), domain.upperBound.addingTimeInterval(-span)))
        return start...start.addingTimeInterval(span)
    }
}
