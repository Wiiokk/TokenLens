import Foundation

/// The two amounts always cover exactly the same measured requests.
struct ModelSimulation: Sendable {
    struct Column: Sendable {
        var missing = 0
        var longRequests = 0
        var amounts: [CostCategory: Double] = [:]
        var total: Double { ModelSimulation.categories.reduce(0) { $0 + (amounts[$1] ?? 0) } }
    }

    var first = Column()
    var second = Column()
    var measured = 0
    var comparable = 0
    var estimatedOrHidden = 0
    var tokens: [CostCategory: Int] = [:]
    static let categories: [CostCategory] = [.input, .cacheRead, .cacheWrite, .output]

    static func compare(records: [AnalysisRecord], first firstID: String, second secondID: String,
                        book: PriceBook) -> Self {
        var result = Self()
        let firstThreshold = book.rule(for: firstID)?.longThreshold
        let secondThreshold = book.rule(for: secondID)?.longThreshold
        for record in records {
            if Task.isCancelled { break }
            let e = record.event
            guard e.kind == .request, e.client != .chat else {
                result.estimatedOrHidden += 1
                continue
            }
            result.measured += 1
            // A standard-token quotation. Source-specific search charges and speed premiums
            // would confound the model comparison. PriceBook still uses date, TTL and prompt size.
            var query = UsageEvent(date: e.date, sessionId: e.sessionId, project: e.project,
                                   model: firstID, vendor: e.vendor, client: e.client, input: e.input,
                                   output: e.output, write5m: e.write5m, write1h: e.write1h,
                                   cacheRead: e.cacheRead, fast: false)
            query.openAIWrites = e.openAIWrites
            query.vendor = book.rule(for: firstID)?.vendor ?? e.vendor
            let a = book.components(query)
            query.model = secondID
            query.vendor = book.rule(for: secondID)?.vendor ?? e.vendor
            let b = book.components(query)
            if a == nil { result.first.missing += 1 }
            if b == nil { result.second.missing += 1 }
            guard let a, let b else { continue }
            result.comparable += 1
            if let firstThreshold, e.promptSize > firstThreshold { result.first.longRequests += 1 }
            if let secondThreshold, e.promptSize > secondThreshold { result.second.longRequests += 1 }
            for category in categories { result.tokens[category, default: 0] += category.tokens(e) }
            for part in a { result.first.amounts[part.category, default: 0] += part.amount }
            for part in b { result.second.amounts[part.category, default: 0] += part.amount }
        }
        return result
    }
}
