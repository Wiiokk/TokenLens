import Foundation
import Testing
@testable import TokenLens

struct HUDRefreshTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func signal(_ phase: AgentSignal.Phase, age: TimeInterval = 0) -> AgentSignal {
        AgentSignal(client: .codex, session: "demo", project: "Project", phase: phase,
                    agents: 0, observed: now.addingTimeInterval(-age), since: now.addingTimeInterval(-120))
    }

    @Test func heartbeatSkipsUnchangedProjectionWithoutPostponingWaitOrCompletion() {
        let before = [signal(.working, age: 1)]
        #expect(!HUDSessionIndex.needsProjection([signal(.working)], since: before, at: now))
        #expect(HUDSessionIndex.needsProjection([signal(.waiting)], since: before, at: now))
        #expect(HUDSessionIndex.needsProjection([], since: before, at: now))
        #expect(HUDSessionIndex.needsProjection([signal(.working)], since: [signal(.working, age: 65)], at: now))
    }

    @Test func liveUpdatesDoNotAccumulateOrDiscardReceipts() throws {
        let event = UsageEvent(turnID: "turn", date: now, sessionId: "demo", project: "Project",
                               model: "Demo", vendor: .openai, client: .codex, input: 10, output: 5,
                               write5m: 0, write1h: 0, cacheRead: 1, fast: false)
        let ledger = ExecutionLedger()
        let indexed = HUDSessionIndex.index(events: [event], costs: [.complete(1)], ledger: ledger, now: now)
        for phase in [AgentSignal.Phase.working, .waiting, .idle] {
            let live = LiveTaskProjection.build(signals: [signal(phase)], ledger: ledger, events: [event],
                                                costs: [.complete(1)], now: now)
            let rows = HUDSessionIndex.merge(indexed, live: live, ledger: ledger,
                                             archives: [], metadata: [:], cacheShelfIDs: false)
            let row = try #require(rows.first)
            #expect(rows.count == 1 && row.turnCount == 1 && row.totals.total == 16)
            #expect(row.live?.signal.phase == (phase == .idle ? nil : phase))
        }
    }

    @Test func burnUsesAllWindowsAndCannotCrossAccountOrReplenishment() {
        func reading(_ id: String, remaining: Double = 25, age: Double = 0, reset: Double = 600) -> PetStats.Allowance {
            .init(id: id, pool: "Codex", label: id, remaining: remaining, reset: now.addingTimeInterval(reset),
                  observed: now.addingTimeInterval(-age), direct: true, stale: false, codex: true)
        }
        let short = reading("codex/short")
        let week = reading("codex/week")
        let prior = HUDBurnKey(provider: .chatgpt, account: "a", readings: [short, reading(week.id, age: 10)])
        let current = HUDBurnKey(provider: .chatgpt, account: "a", readings: [short, week])
        #expect(current != prior)
        #expect(current.canDisplay(week, from: prior))
        #expect(!current.canDisplay(reading(week.id, remaining: 97), from: prior))
        #expect(!current.canDisplay(reading(week.id, reset: 800), from: prior))
        #expect(!current.canDisplay(reading(week.id, age: 30), from: prior))
        let changed = HUDBurnKey(provider: .chatgpt, account: "b", readings: [short, week])
        #expect(!changed.canDisplay(week, from: prior))
    }
}
