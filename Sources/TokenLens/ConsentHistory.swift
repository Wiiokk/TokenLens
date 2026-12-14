import Foundation

struct ConsentHistoryQuery: Equatable {
    let spans: [ConsentSpan]
    let scope: UsageScope
    let interval: DateInterval
    let sessionID: String?
    let revision: Int

    func resolve(events: [UsageEvent]) -> [ConsentSpan] {
        let candidates = spans.filter { span in
            (sessionID == nil || span.signal.destination.ledgerID == sessionID)
                && (scope.client == nil || span.signal.client == scope.client)
                && span.end > interval.start && span.signal.since < interval.end
        }
        guard !candidates.isEmpty else { return [] }
        if Task.isCancelled { return [] }
        var bySession: [Client: [String: [(date: Date, vendor: Vendor)]]] = [:]
        if scope.vendor != nil {
            for span in candidates { bySession[span.signal.client, default: [:]][span.signal.destination.ledgerID] = [] }
            // The ledger is chronological. Keep the client in the key even when two clients share a raw ID.
            for event in events {
                if Task.isCancelled { return [] }
                guard event.kind == .request, bySession[event.client]?[event.sessionId] != nil else { continue }
                bySession[event.client]?[event.sessionId]?.append((event.date, Vendor.detect(model: event.model)))
            }
        }
        return candidates.compactMap { span in
            if let vendor = scope.vendor {
                guard let evidence = bySession[span.signal.client]?[span.signal.destination.ledgerID] else { return nil }
                let first = evidence.partitioningIndex { $0.date >= span.signal.since }
                let end = evidence.partitioningIndex { $0.date > span.end }
                // An earlier model is relevant only while its session is fresh. Conflicting models
                // during a wait leave it available in the all/client views without inventing attribution.
                var start = first
                if start > 0, span.signal.since.timeIntervalSince(evidence[start - 1].date) < ConsentLedger.freshness {
                    start -= 1
                    while start > 0 && evidence[start - 1].date == evidence[start].date { start -= 1 }
                }
                guard start < end, vendor != .other, evidence[start..<end].allSatisfy({ $0.vendor == vendor })
                else { return nil }
            }
            var signal = span.signal
            signal.since = max(signal.since, interval.start)
            return ConsentSpan(signal: signal, end: min(span.end, interval.end), episodeID: span.episodeID)
        }
    }
}
