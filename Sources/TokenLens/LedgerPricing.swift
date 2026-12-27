import Foundation

/// Prices are aligned with the date-sorted ledger. Check every billing input rather
/// than assuming an unchanged record ID guarantees an unchanged receipt or amount.
struct LedgerPricing: Sendable {
    var costs: [LedgerCharge] = []
    var savings: [Double] = []
    var antigravity: (events: [UsageEvent], costs: [LedgerCharge], savings: [Double]) = ([], [], [])
    var repricedClaude = 0.0
    var recalculated = 0
    /// Kept local. Only recent, actually used models can advance a scheduled download.
    var missingOpenAI: [String: Date] = [:]

    static func build(events: [UsageEvent], book: PriceBook, reconciliation: Reconciliation,
                      previous: (events: [UsageEvent], costs: [LedgerCharge], savings: [Double])? = nil) -> Self {
        var result = Self()
        result.costs.reserveCapacity(events.count)
        result.savings.reserveCapacity(events.count)
        var writes: [String: (all: Int, hour: Int)] = [:]
        var cursor = 0
        for (index, event) in events.enumerated() {
            if index.isMultiple(of: 512), Task.isCancelled { return result }
            let charge: LedgerCharge, saved: Double
            if let previous {
                while cursor < previous.events.count, previous.events[cursor].date < event.date { cursor += 1 }
            }
            if let previous, cursor < previous.events.count, event.hasSameBillingInputs(as: previous.events[cursor]) {
                charge = previous.costs[cursor]
                saved = previous.savings[cursor]
                cursor += 1
            } else {
                charge = book.charge(event)
                saved = book.savings(event)
                result.recalculated += 1
                if let previous, cursor < previous.events.count, previous.events[cursor].date == event.date,
                   previous.events[cursor].recordID == event.recordID { cursor += 1 }
            }
            if charge.incomplete, event.vendor == .openai, event.kind == .request,
               !event.model.isEmpty, event.total > 0 {
                result.missingOpenAI[event.model] = event.date
            }
            result.costs.append(charge)
            result.savings.append(saved)
            if event.client == .antigravity {
                result.antigravity.events.append(event)
                result.antigravity.costs.append(charge)
                result.antigravity.savings.append(saved)
            }
            if event.client == .claudeCode, event.cacheWrite > 0 {
                writes[event.model, default: (0, 0)].all += event.cacheWrite
                writes[event.model, default: (0, 0)].hour += event.write1h
            }
        }
        // A missing cache component or an unverified search receipt is not
        // evidence of a new model. Check each unique ID once, off the main actor.
        result.missingOpenAI = result.missingOpenAI.filter { book.rule(for: $0.key) == nil }
        // Claude's reconciliation totals have no per-request TTL. Use the recorded
        // proportion of one-hour writes for this model, as in the original view.
        for (model, totals) in reconciliation.models {
            let share = writes[model].map { Double($0.hour) / Double(max(1, $0.all)) } ?? 1
            let hour = Int(Double(totals.tokens[3]) * share)
            var event = UsageEvent(date: .now, sessionId: "", project: "", model: model, vendor: .anthropic, client: .claudeCode,
                                   input: totals.tokens[0], output: totals.tokens[1], write5m: totals.tokens[3] - hour,
                                   write1h: hour, cacheRead: totals.tokens[2], fast: false)
            event.searches = totals.searches
            result.repricedClaude += book.cost(event) ?? book.convert(totals.reportedUSD, from: .usd)
        }
        return result
    }
}

private extension UsageEvent {
    func hasSameBillingInputs(as other: Self) -> Bool {
        date == other.date && vendor == other.vendor && model == other.model && client == other.client
            && input == other.input && output == other.output && fast == other.fast && mode.speed == other.mode.speed
            && cacheRead == other.cacheRead && write5m == other.write5m && write1h == other.write1h
            && openAIWrites == other.openAIWrites && deepSeekWeb == other.deepSeekWeb
            && searches == other.searches && webCalls == other.webCalls
    }
}
