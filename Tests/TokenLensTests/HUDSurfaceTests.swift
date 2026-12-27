import Foundation
import Testing
@testable import TokenLens

struct HUDSurfaceTests {
    @Test func dismissedWaitStaysDismissedUntilNextEpisode() {
        let start = Date(timeIntervalSince1970: 123)
        func signal(_ offset: TimeInterval) -> HUDNotice {
            HUDNotice(AgentSignal(client: .codex, session: "test", project: "Demo", phase: .waiting,
                                  agents: 0, observed: start.addingTimeInterval(100),
                                  since: start.addingTimeInterval(offset)))
        }
        var queue = HUDNoticeQueue()
        let first = signal(0), second = signal(60)
        queue.reconcile([first, first])
        #expect(queue.queued == [first])
        queue.dismiss(first.id)
        queue.reconcile([first])
        #expect(queue.current == nil)
        queue.reconcile([second])
        queue.dismiss(first.id)
        #expect(queue.current == second)
        queue.reconcile([])
        #expect(queue.current == nil)
    }

    @Test func noticeBurstIsBoundedAndResolvedEntriesRetireImmediately() {
        var queue = HUDNoticeQueue()
        let burst = (0..<20).map { index in
            HUDNotice(WorkReply(client: .harness, session: "s\(index)", turn: "t", project: "Demo",
                                date: .now, outcome: index == 0 ? .failed : .completed))
        }
        queue.reconcile(burst)
        #expect(queue.queued.count == 6)
        #expect(queue.current?.kind == .issue)
        #expect(queue.current?.provider == .deepseek)
        queue.reconcile(Array(burst.dropFirst()))
        #expect(queue.current?.kind == .completion)
        #expect(queue.current == burst[1])
        #expect(queue.queued.count == 5)
        queue.reconcile([])
        #expect(queue.queued.isEmpty)
    }

    @Test func atMostSixRecentThreadsPerProviderWithExactTotalsAndNoBackgroundUsage() {
        func event(_ client: Client, _ id: String, _ stamp: Int, _ kind: EventKind = .request) -> UsageEvent {
            UsageEvent(date: Date(timeIntervalSince1970: Double(stamp)), sessionId: id, project: "Demo",
                       model: "test", vendor: .openai, client: client, input: 20, output: 5, write5m: 0,
                       write1h: 0, cacheRead: 10, fast: false, kind: kind)
        }
        let first = [event(.codex, "shared", 1), event(.antigravity, "antigravity:shared", 2)]
        let many = (3..<13).map { event(.codex, String($0), $0) }
        let last = [event(.codex, "shared", 14), event(.claudeCode, "shared", 15),
                    event(.chat, "desktop", 16), event(.codex, "shared", 17, .background)]
        let summary = HUDRecentSession.build(first + many + last, now: Date(timeIntervalSince1970: 17))
        let threads = summary.recent
        #expect(summary.today[.claude] == 70)
        #expect(threads[.chatgpt]?.count == 6)
        #expect(threads[.chatgpt]?.first?.tokens == 70)
        #expect(threads[.antigravity]?.first?.destination.session == "shared")
        #expect(threads[.claude]?.map(\.destination.client) == [.chat, .claudeCode])
        #expect(threads[.claude]?.last?.tokens == 35)
        #expect(threads[.deepseek] == nil)
    }

    @Test func notchAndCompactDisplayNeverMoveRailOffScreen() {
        let screen = CGRect(x: -1340, y: -740, width: 520, height: 399)
        let notch = CGRect(x: screen.midX - 90, y: screen.maxY, width: 180, height: 28)
        for edge in HUDPosition.allCases {
            let rail = edge.frame(visible: screen, notch: notch, expanded: false)
            let open = edge.frame(visible: screen, notch: notch, expanded: true)
            #expect(screen.contains(open))
            #expect(open.contains(rail))
            if edge == .notch {
                #expect(rail.maxY == screen.maxY)
                #expect(open.midX == notch.midX)
            }
        }
    }
}

struct HUDCustomizationTests {
    @Test func orderIsStableAndFiltersNeverCreateAnEmptyDock() throws {
        var options = HUDOptions()
        options.order = ["deepseek", "unknown", "deepseek", "antigravity"]
        options.move(.chatgpt, by: -1)
        #expect(options.ordered == [.deepseek, .chatgpt, .antigravity, .claude])
        options.pinnedSource = "deepseek"
        options.show(.deepseek, false)
        #expect(options.preferred == nil)
        #expect(!options.accepts(.deepseek))
        options.muted.insert("chatgpt")
        #expect(!options.accepts(.chatgpt))
        #expect(options.providers.first == .chatgpt)
        options.show(.claude, false)
        options.show(.antigravity, false)
        options.show(.chatgpt, false)
        #expect(options.providers == [.chatgpt])
        options.hidden = Set(HomeProvider.allCases.map(\.rawValue))
        let restored = HUDOptions.decode(try JSONEncoder().encode(options))
        #expect(restored.providers == restored.ordered)
        #expect(HUDOptions.decode(Data("invalid".utf8)) == HUDOptions())
    }

    @Test func settingsClampWindowBoundsAndRespectMeterSemantics() throws {
        var options = HUDOptions()
        options.panelWidth = 9000
        options.size = -3
        options.fadeSeconds = -1
        options.slots = 200
        options.numbers = false
        options.meter = .numbers
        var restored = HUDOptions.decode(try JSONEncoder().encode(options))
        #expect(restored.panelWidth == 760)
        #expect(restored.size == 16)
        #expect(restored.slots == 20)
        #expect(restored.fadeSeconds == 0)
        #expect(restored.writesNumbers)
        restored.numbers = true
        restored.meter = .logos
        #expect(!restored.writesNumbers)
        restored.used = true
        #expect(restored.percent(73.5) == 26.5)
    }

    @Test func foldingLeavesAnEdgeTargetAndPanelContainsEveryDock() {
        let screen = CGRect(x: -2000, y: -250, width: 1680, height: 900)
        var options = HUDOptions()
        for style in HUDOptions.Meter.allCases {
            options.meter = style
            options.size = 36
            options.spacing = 14
            for edge in HUDPosition.allCases {
                options.rest = .hidden
                let target = edge.frame(visible: screen, notch: nil, expanded: false, options: options, folded: true)
                let full = edge.frame(visible: screen, notch: nil, expanded: false, options: options)
                let panel = edge.frame(visible: screen, notch: nil, expanded: true, options: options)
                #expect(min(target.width, target.height) == 4)
                #expect(full.contains(target))
                #expect(panel.contains(full))
                #expect(screen.contains(panel))
            }
        }
    }

    @Test func lowQuotaOnlyUsesFreshRecordedPercentAndWaitsTakePriority() throws {
        let now = Date(timeIntervalSince1970: 123)
        var short = PetStats.Allowance(id: "short", pool: "Demo", label: "5 小时", remaining: 6,
            reset: now.addingTimeInterval(240), observed: now, direct: true, stale: false, codex: true)
        let week = PetStats.Allowance(id: "week", pool: "Demo", label: "每周", remaining: 2,
            reset: now.addingTimeInterval(5), observed: now, direct: true, stale: false, codex: true)
        #expect(HUDItem.pick([week, short], now: now, shortest: false)?.id == "week")
        #expect(HUDItem.pick([week, short], now: now, shortest: true)?.id == "short")
        #expect(HUDNotice(provider: .chatgpt, reading: short, threshold: 6, now: now) == nil)
        #expect(HUDNotice(provider: .chatgpt, reading: week, threshold: 10, now: now.addingTimeInterval(5)) == nil)
        let warning = try #require(HUDNotice(provider: .chatgpt, reading: short, threshold: 10, now: now))
        short.estimated = true
        #expect(HUDNotice(provider: .chatgpt, reading: short, threshold: 10, now: now) == nil)
        var queue = HUDNoticeQueue()
        queue.reconcile([warning])
        let wait = HUDNotice(AgentSignal(client: .codex, session: "id", project: "Demo", phase: .waiting,
                                         agents: 0, observed: now, since: now))
        queue.reconcile([warning, wait])
        #expect(queue.current == wait)
        queue.dismiss(wait.id)
        #expect(queue.current == warning)
        #expect(queue.current?.destination == nil)
    }
}
