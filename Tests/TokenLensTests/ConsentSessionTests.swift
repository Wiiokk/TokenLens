import Foundation
import Testing
@testable import TokenLens

struct ConsentSessionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let uuid = "F01607CD-9388-4095-9F9B-AEFB7907D037"

    private func row(_ client: Client, _ id: String, _ model: String, offset: Double = -2) -> UsageEvent {
        UsageEvent(date: now.addingTimeInterval(offset), sessionId: id, project: "Fixture", model: model,
                   vendor: Vendor.detect(model: model), client: client, input: 100, output: 20,
                   write5m: 0, write1h: 0, cacheRead: 0, fast: false)
    }

    private func wait(_ client: Client, _ id: String) -> ConsentSpan {
        let signal = AgentSignal(client: client, session: id, project: "Fixture", phase: .waiting,
                                 agents: 0, observed: now, since: now)
        return ConsentSpan(signal: signal, end: now.addingTimeInterval(20))
    }

    @Test func stableWindowIdentityAndClientQualifiedTimeline() {
        let clicked = wait(.antigravity, uuid).signal.destination
        #expect(clicked.ledgerID == "antigravity:" + uuid.lowercased())
        let records = [row(.antigravity, clicked.ledgerID, "gemini"), row(.claudeCode, clicked.ledgerID, "deepseek-v4-pro")]
        let view = SessionTimeline.build(events: records, costs: [.complete(0.1), .complete(1)], metas: [:], compactions: [],
                                         sessionID: clicked.ledgerID, interval: nil, vendor: nil,
                                         book: PriceBook(rules: [], usdToCny: 7, display: .cny), client: clicked.client)
        #expect(view.records.count == 1)
        #expect(view.records.first?.event.model == "gemini")
        #expect(view.totals.cost == 0.1)
    }

    @Test func scopeUsesSessionAndTimeInsteadOfClientBrand() {
        let claude = wait(.claudeCode, "session"), ag = wait(.antigravity, uuid)
        let interval = DateInterval(start: now.addingTimeInterval(5), end: now.addingTimeInterval(12))
        func query(_ scope: UsageScope, _ events: [UsageEvent]) -> [ConsentSpan] {
            ConsentHistoryQuery(spans: [claude, ag], scope: scope, interval: interval, sessionID: nil,
                                revision: 1).resolve(events: events)
        }
        let deepseek = row(.claudeCode, "session", "deepseek-v4-pro")
        let google = row(.antigravity, ag.signal.destination.ledgerID, "gemini")
        #expect(query(.vendor(.deepseek), [deepseek, google]).first?.signal.session == "session")
        #expect(query(.vendor(.anthropic), [deepseek, google]).isEmpty)
        #expect(query(.vendor(.google), [deepseek, google]).first?.signal.client == .antigravity)
        #expect(query(.vendor(.deepseek), [deepseek, row(.claudeCode, "session", "claude-opus", offset: 2)]).isEmpty)
        #expect(query(.vendor(.deepseek), [row(.claudeCode, "session", "deepseek-v4-pro", offset: -3600)]).isEmpty)
        #expect(query(.antigravity, []).count == 1)
        #expect(query(.all, []).count == 2)
        #expect(query(.all, []).allSatisfy { $0.signal.since == interval.start && $0.end == interval.end })
    }
}
