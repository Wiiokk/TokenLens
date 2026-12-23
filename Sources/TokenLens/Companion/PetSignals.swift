import Foundation

/// The desktop only needs the same live, unacknowledged sessions visible in
/// Token Lens. No second log reader or notification permission is required.
struct PetSignalSnapshot: Equatable {
    let waits: [AgentSignal]
    let working: [AgentSignal]
    let newWait: AgentSignal?

    var agents: [AgentSignal] { waits + working }
    var count: Int { waits.count + working.count }
    var recentID: String? {
        agents.first { $0.destination.codexURL != nil }?.session
    }
}

@MainActor
final class PetSignals {
    private struct Watermark {
        let stamp: Date
        let expires: Date
    }

    private var announced: [String: Watermark] = [:]
    private var nextPrune = Date.distantPast

    func poll(_ store: UsageStore, now: Date = .now) -> PetSignalSnapshot {
        // activeAgents applies source enablement and the user's “已处理” marks.
        // A dashboard filter must not hide a prompt in another active project.
        poll(store.activeAgents, now: now)
    }

    func poll(_ agents: [AgentSignal], now: Date = .now) -> PetSignalSnapshot {
        if now >= nextPrune {
            announced = announced.filter { $0.value.expires > now }
            nextPrune = now.addingTimeInterval(60)
        }
        // ConsentMonitor has already merged permissions and questions per
        // session. Check deadlines again in case its expiry timer is delayed.
        let live = agents.filter {
            $0.phase != .idle && $0.observed <= now && now < $0.validThrough
        }.sorted {
            if $0.observed != $1.observed { return $0.observed > $1.observed }
            return $0.id < $1.id
        }
        let waits = live.filter { $0.phase == .waiting }
        var newest: AgentSignal?
        for signal in waits {
            // A Codex session may receive a second question without leaving
            // .waiting. Other clients can repeat heartbeats on the same wait.
            let stamp = signal.client == .codex ? signal.observed : signal.since
            if let previous = announced[signal.id], stamp <= previous.stamp {
                if signal.validThrough > previous.expires {
                    announced[signal.id] = Watermark(stamp: previous.stamp, expires: signal.validThrough)
                }
                continue
            }
            announced[signal.id] = Watermark(stamp: stamp, expires: signal.validThrough)
            // One visible alert per batch. Every open session stays in waits.
            if newest == nil { newest = signal }
        }
        return PetSignalSnapshot(waits: waits, working: live.filter { $0.phase != .waiting }, newWait: newest)
    }
}
