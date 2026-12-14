import Foundation

/// Daily contributions are grouped once from the full, source-filtered ledger.
struct ProjectDayFacts: Sendable {
    var tokens = 0
    var models: [String: Int] = [:]
    var sessions = Set<String>()
}

struct ProjectDays: Sendable {
    let interval: DateInterval
    var rows: [String: [Date: ProjectDayFacts]] = [:]
    var names: [String: String] = [:]

    static func build<Events: Sequence>(events: Events, catalog: ProjectCatalog, interval: DateInterval,
                      vendor: Vendor?, projectID: String? = nil, calendar: Calendar = .current) -> Self where Events.Element == UsageEvent {
        var result = Self(interval: interval)
        var dayInterval: DateInterval?
        for e in events {
            if Task.isCancelled { break }
            guard e.date >= interval.start, e.date < interval.end, vendor == nil || e.vendor == vendor else { continue }
            let id = e.sourceProjectID.map(catalog.rootID) ?? e.project
            if let projectID, id != projectID { continue }
            if dayInterval == nil || e.date < dayInterval!.start || e.date >= dayInterval!.end {
                dayInterval = calendar.dateInterval(of: .day, for: e.date)
            }
            guard let day = dayInterval?.start else { continue }
            result.rows[id, default: [:]][day, default: ProjectDayFacts()].tokens += e.total
            result.rows[id]![day]!.models[e.model, default: 0] += e.total
            result.rows[id]![day]!.sessions.insert(e.sessionId)
            result.names[id] = e.project
        }
        return result
    }

    static func build(sortedEvents: [UsageEvent], catalog: ProjectCatalog, interval: DateInterval,
                      vendor: Vendor?, projectID: String? = nil, calendar: Calendar = .current) -> Self {
        let lower = sortedEvents.partitioningIndex { $0.date >= interval.start }
        let upper = sortedEvents.partitioningIndex { $0.date >= interval.end }
        return build(events: sortedEvents[lower..<upper], catalog: catalog, interval: interval,
                     vendor: vendor, projectID: projectID, calendar: calendar)
    }

}

/// The month has at most 31 distinct dates. Unchanged stars and their date sets
/// share storage between frames; moving the scrubber only selects a finished frame.
struct MonthlyAtlas: Sendable {
    private var frames: [(date: Date, stars: [AtlasStar])] = []
    let modelIDs: [String]
    let names: [String: String]
    let ranking: [String]
    var full: [AtlasStar] { frames.last?.stars ?? [] }

    init(_ facts: ProjectDays) {
        names = facts.names
        var contributions: [Date: [(String, ProjectDayFacts)]] = [:]
        for (id, days) in facts.rows {
            for (day, fact) in days { contributions[day, default: []].append((id, fact)) }
        }
        var stars: [String: AtlasStar] = [:]
        var models: [String: [String: Int]] = [:]
        var modelIDs = Set<String>()
        for date in contributions.keys.sorted() {
            if Task.isCancelled { break }
            for (id, fact) in contributions[date]! {
                for (model, count) in fact.models {
                    models[id, default: [:]][model, default: 0] += count
                    modelIDs.insert(model)
                }
                let leader = models[id]?.min { a, b in
                    a.value == b.value ? a.key < b.key : a.value > b.value
                }?.key ?? ""
                var dates = stars[id]?.days ?? []
                dates.insert(date)
                stars[id] = AtlasStar(id: id, name: facts.names[id] ?? "", tokens: (stars[id]?.tokens ?? 0) + fact.tokens,
                                      model: leader, days: dates)
            }
            let ranked = stars.values.filter { $0.tokens > 0 }.sorted {
                $0.tokens == $1.tokens ? $0.id < $1.id : $0.tokens > $1.tokens
            }
            frames.append((date, ranked))
        }
        self.modelIDs = modelIDs.sorted()
        ranking = frames.last?.stars.map(\.id) ?? []
    }

    func stars(through date: Date) -> [AtlasStar] {
        frames.last { $0.date <= date }?.stars ?? []
    }
}

struct AtlasStar: Identifiable, Sendable {
    let id: String
    let name: String
    let tokens: Int
    let model: String
    let days: Set<Date>
}

struct AtlasLink: Hashable, Identifiable, Sendable {
    let a: String
    let b: String
    let days: [Date]
    var id: [String] { [a, b] }

    static func between(_ first: AtlasStar, _ second: AtlasStar) -> Self? {
        let shared = first.days.intersection(second.days).sorted()
        guard !shared.isEmpty, first.id != second.id else { return nil }
        return Self(a: min(first.id, second.id), b: max(first.id, second.id), days: shared)
    }
}
