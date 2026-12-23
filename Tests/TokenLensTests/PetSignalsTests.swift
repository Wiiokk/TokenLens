import Foundation
import Testing

@testable import TokenLens

@MainActor
struct PetSignalsTests {
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)
    private let thread = "0a395745-04cc-40a3-ab0d-341831af9922"
    private let other = "6097ad7b-3b12-4ee7-a41e-c47f0337c7c3"

    private func signal(
        _ session: String, _ phase: AgentSignal.Phase, age: Double,
        client: Client = .codex
    ) -> AgentSignal {
        let stamp = clock.addingTimeInterval(-age)
        return AgentSignal(
            client: client, session: session, project: "Studio", phase: phase,
            agents: 0, observed: stamp, since: stamp)
    }

    @Test func concurrentThreadsPreferWaitingAndRetireStaleSignals() {
        let pet = PetSignals()
        let wait = signal(thread, .waiting, age: 12)
        let tool = signal(other, .tool, age: 1)
        let expired = signal("old", .waiting, age: ConsentLedger.freshness)
        let future = signal("future", .working, age: -1)
        let idle = signal("done", .idle, age: 1)
        let snapshot = pet.poll([tool, expired, wait, future, idle], now: clock)
        #expect(snapshot.agents == [wait, tool])
        #expect(snapshot.newWait == wait && snapshot.recentID == thread && snapshot.count == 2)
        #expect(pet.poll([wait, tool], now: clock).newWait == nil)
        let next = pet.poll([tool], now: clock)
        #expect(next.waits.isEmpty && next.recentID == other && next.count == 1)
        #expect(pet.poll([tool], now: tool.validThrough).count == 0)
    }

    @Test func newQuestionInSameEpisodeNotifiesOnceAndOlderUnansweredQuestionStaysVisible() {
        let pet = PetSignals()
        let first = signal(thread, .waiting, age: 10)
        var newer = signal(thread, .waiting, age: 2)
        newer.since = first.since
        let secondThread = signal(other, .waiting, age: 20)
        let batch = pet.poll([secondThread, first], now: clock)
        #expect(batch.waits == [first, secondThread] && batch.newWait == first)
        #expect(pet.poll([secondThread, first], now: clock).newWait == nil)
        #expect(pet.poll([newer], now: clock).newWait == newer)
        #expect(pet.poll([first], now: clock).newWait == nil)
        #expect(pet.poll([], now: clock).waits.isEmpty)
        #expect(pet.poll([newer], now: clock).newWait == nil)
    }

    @Test func unrelatedClientsAndMalformedIDsNeverBecomeThreadURLs() {
        let pet = PetSignals()
        let prompt = signal(thread, .waiting, age: 8, client: .claudeCode)
        let broken = signal("../new", .waiting, age: 4)
        #expect(pet.poll([prompt, broken], now: clock).recentID == nil)
        var heartbeat = signal(thread, .waiting, age: 0, client: .claudeCode)
        heartbeat.since = prompt.since
        #expect(pet.poll([heartbeat], now: clock).newWait == nil)
    }

    @Test func asyncReceiptAndLateReplyAreDistinctWhileBlockingReturnAndAbortRetireTheWait() throws {
        let pet = PetSignals()
        var state = CodexWaitState()
        func event(_ type: String, _ payload: [String: Any]) {
            state.consume(type: type, payload: payload, date: clock, turn: "t", session: thread, project: "Demo")
        }
        func pending() -> Bool {
            let signal = state.signal(session: thread, project: "Demo", at: clock)
            return !pet.poll([signal].compactMap { $0 }, now: clock).waits.isEmpty
        }
        event(
            "response_item",
            [
                "type": "function_call", "name": "request_user_input_async",
                "arguments": #"{"questions":[{"title":"A"}]}"#, "call_id": "a",
            ])
        event("response_item", ["type": "function_call_output", "output": #"{"accepted":true}"#, "call_id": "a"])
        event("event_msg", ["type": "task_complete", "turn_id": "t"])
        #expect(pending())
        let answer =
            #"<send_user_message_question_reply>[{"questionItemId":"[\"request_user_input_async\",\"a\",0]","answer":"B"}]</send_user_message_question_reply>"#
        event("response_item", ["type": "message", "role": "user", "content": [["text": answer]]])
        #expect(!pending())
        event("response_item", ["type": "function_call", "name": "request_user_input", "call_id": "b"])
        #expect(pending())
        event("response_item", ["type": "function_call_output", "call_id": "b"])
        #expect(!pending())
        event("event_msg", ["type": "exec_approval_request", "call_id": "c"])
        #expect(pending())
        event("event_msg", ["type": "turn_aborted", "turn_id": "t"])
        #expect(!pending())
    }

    @Test func followsDashboardAcknowledgementsAndSourceSettings() throws {
        let suite = "local.tokenlens.pet.signals.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let store = UsageStore(settings: settings, demo: true)
        let now = Date()
        let stamp = now.addingTimeInterval(-15)
        let wait = AgentSignal(
            client: .codex, session: thread, project: "Demo", phase: .waiting,
            agents: 0, observed: stamp, since: stamp)
        store.consent.replaceCodex(sessions: [wait], spans: [])
        let pet = PetSignals()
        #expect(pet.poll(store, now: now).waits.contains(wait))
        store.acknowledgeCodexWait(wait)
        #expect(!pet.poll(store, now: now).waits.contains(wait))
        let followup = AgentSignal(
            client: .codex, session: thread, project: "Demo", phase: .waiting,
            agents: 0, observed: now, since: stamp)
        store.consent.replaceCodex(sessions: [followup], spans: [])
        #expect(pet.poll(store, now: now).newWait == followup)
        settings.codexEnabled = false
        #expect(!pet.poll(store, now: now).waits.contains(followup))
    }
}
