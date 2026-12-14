import Foundation
import Testing
@testable import TokenLens

struct ExplorationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let book = PriceBook(rules: [PriceRule(pattern: "test", vendor: .anthropic, input: 2, output: 10, cacheRead: 0.2)],
                         usdToCny: 7, display: .cny)
    func event(_ index: Int, project: String = "Atlas", vendor: Vendor = .anthropic, model: String = "test",
               session: String = "session", at: Date? = nil) -> UsageEvent {
        var e = UsageEvent(date: at ?? now.addingTimeInterval(Double(index)), sessionId: session, project: project,
                          model: model, vendor: vendor, client: .claudeCode, input: 100, output: 30,
                          write5m: 20, write1h: 10, cacheRead: 200, fast: false)
        e.recordID = "response:\(index)"
        e.thinking = 20
        return e
    }
    func snapshot(_ events: [UsageEvent], vendor: Vendor? = nil, interval: DateInterval? = nil) -> ExplorationSnapshot {
        ExplorationSnapshot.build(events: events, costs: events.map { book.cost($0) }, metas: [:],
                                  interval: interval ?? DateInterval(start: now, duration: 100_000),
                                  vendor: vendor, book: book, now: now.addingTimeInterval(100_000))
    }

    @Test func tokenAndCostFlowsConserveEveryColumnAndLink() throws {
        var events = (0..<24).map { event($0, project: $0 == 23 ? "other" : "Project \($0 % 9)") }
        events[0].searches = 5
        let result = snapshot(events)
        #expect(result.tokenFlow.total == Double(events.reduce(0) { $0 + $1.total }))
        let expectedCost = events.reduce(0) { $0 + book.cost($1)! }
        #expect(abs(result.costFlow.total - expectedCost) < 0.0000001)
        for graph in [result.tokenFlow, result.costFlow] {
            #expect(Set(graph.nodes.map(\.id)).count == graph.nodes.count)
            for column in 0...2 {
                #expect(abs(graph.nodes.filter { $0.column == column }.reduce(0) { $0 + $1.value } - graph.total) < 0.0000001)
            }
            for node in graph.nodes {
                if node.column > 0 { #expect(abs(graph.links.filter { $0.target == node.id }.reduce(0) { $0 + $1.value } - node.value) < 0.0000001) }
                if node.column < 2 { #expect(abs(graph.links.filter { $0.source == node.id }.reduce(0) { $0 + $1.value } - node.value) < 0.0000001) }
            }
        }
        #expect(result.costFlow.nodes.contains { $0.category == .search })
        #expect(!result.tokenFlow.nodes.contains { $0.category == .search })
        let other = try #require(result.tokenFlow.nodes.first { $0.id == "p:other" })
        #expect(other.members.count == 4)
        #expect(result.records.filter(other.filter.matches).reduce(0) { $0 + Double($1.event.total) } == other.value)
    }

    @Test func unknownPricesAndZeroUsageRemainDistinct() {
        let unknown = event(0, model: "unknown")
        let result = snapshot([unknown])
        #expect(result.tokenFlow.total > 0)
        #expect(result.costFlow.total == 0)
        #expect(result.costFlow.unpriced == 1)
        #expect(result.records.first?.cost == nil)
        let empty = snapshot([])
        #expect(empty.costFlow.unpriced == 0)
        #expect(empty.tokenFlow.nodes.isEmpty)
    }

    @Test func entireLedgerPagingAndHalfOpenSourceFiltering() {
        var events = (0..<3501).map { event($0) }
        events.append(event(4000, vendor: .openai))
        events.append(event(3501))
        let result = snapshot(events, vendor: .anthropic, interval: DateInterval(start: now, duration: 3501))
        #expect(result.records.count == 3501)
        #expect(result.page(filter: nil, offset: 3500).count == 1)
        #expect(result.page(filter: nil, offset: 3500).first?.id == "response:0")
        #expect(result.tokenFlow.total == Double(3501 * events[0].total))
    }

    @Test func stableRecordIDsSurviveEarlierInsertions() {
        let old = snapshot([event(10), event(20)])
        let newer = snapshot([event(0), event(10), event(20)])
        #expect(old.records.map(\.id) == Array(newer.records.dropFirst()).map(\.id))
    }

    @Test func reasoningIsAnOutputSubsetInFlows() {
        let e = event(0)
        let graph = snapshot([e]).tokenFlow
        #expect(graph.nodes.first { $0.category == .output }?.value == 30)
        #expect(graph.total == 360)
    }

    @Test func timelineScopeAndHiddenUsageDoNotContaminateContext() {
        var hidden = event(2)
        hidden.kind = .compactionEstimate
        let events = [event(0), event(1, vendor: .openai), hidden, event(3)]
        let costs = events.map { book.cost($0) }
        let scoped = SessionTimeline.build(events: events, costs: costs, metas: [:], compactions: [], sessionID: "session",
                                            interval: DateInterval(start: now, duration: 3), vendor: .anthropic, book: book)
        #expect(scoped.records.count == 2)
        #expect(scoped.requests.count == 1)
        #expect(scoped.totals.total == 720)
        #expect(scoped.totals.hiddenTokens == 360)
        let all = SessionTimeline.build(events: events, costs: costs, metas: [:], compactions: [], sessionID: "session",
                                       interval: nil, vendor: .anthropic, book: book)
        #expect(all.records.count == 3)
        #expect(all.requests.count == 2)
    }

    @Test func simultaneousCompactionsStayWithTheirOwnSession() throws {
        var a = event(0, session: "a"), b = event(1, session: "b", at: now)
        a.kind = .compaction; b.kind = .compactionEstimate
        let ca = Compaction(date: now, sessionId: "a", trigger: "manual", preTokens: 8000, postTokens: 1000, durationMs: 100)
        let cb = Compaction(date: now, sessionId: "b", trigger: "auto", preTokens: 9000, postTokens: 2000, durationMs: 200)
        #expect(ca.id != cb.id)
        var snap = Snapshot()
        snap.interval = DateInterval(start: now, duration: 10)
        UsageStore.annotate(&snap, events: [a, b], costs: [1, 2], compactions: [ca, cb], errors: [], metas: [:], vendor: nil)
        #expect(snap.compactions.count == 2)
        let row = try #require(snap.compactions.first { $0.sessionId == "a" })
        #expect(row.preTokens == 8000)
        #expect(row.trigger == "manual")
        #expect(row.cost == 1)
        #expect(!row.estimated)
    }

    @Test func downsamplingPreservesEndpointsAndContextExtrema() {
        var events = (0..<10_000).map { event($0) }
        events[5432] = UsageEvent(recordID: "peak", date: now.addingTimeInterval(5432), sessionId: "session", project: "A",
                                  model: "test", vendor: .anthropic, client: .claudeCode, input: 900_000, output: 1,
                                  write5m: 0, write1h: 0, cacheRead: 0, fast: false)
        let records = snapshot(events).records
        let drawn = SessionTimeline.sampled(records)
        #expect(drawn.count <= 800)
        #expect(drawn.first?.id == records.first?.id)
        #expect(drawn.last?.id == records.last?.id)
        #expect(drawn.contains { $0.id == "peak" })
        #expect(records.count == 10_000)
    }

    @Test func weeklyBoundariesComparisonAndSourceAreExplicit() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))!
        let events = [event(0, at: start.addingTimeInterval(-1)), event(1, at: start),
                      event(2, vendor: .openai, at: start), event(3, at: now)]
        let report = WeeklyReport.build(events: events, costs: [1, 2, 3, 4], metas: [:],
                                        vendor: .anthropic, book: book, now: now, calendar: calendar)
        #expect(report.totals.total == 360)
        #expect(report.totals.cost == 2)
        #expect(report.previous.total == 360)
        #expect(report.days.count == 7)
        #expect(report.days.reduce(0) { $0 + $1.tokens } == 360)
        #expect(report.comparison.contains("0.0%"))
    }

    @Test func reportPrivacyDefaultsAndPathsAreSafe() {
        var report = WeeklyReport()
        report.projects = [("/Users/private/SecretProject", 100)]
        report.sessions = [("Secret discussion", 100)]
        report.totals.amount.add(123.45)
        let safe = ReportPresentation(report: report, privacy: ReportPrivacy())
        #expect(!safe.projectLines.joined().contains("Secret"))
        #expect(!safe.sessionLines.joined().contains("Secret"))
        #expect(safe.money == nil)
        let shared = ReportPresentation(report: report, privacy: ReportPrivacy(projects: true, sessions: true, amounts: true))
        #expect(shared.projectLines.joined().contains("SecretProject"))
        #expect(!shared.projectLines.joined().contains("/Users"))
        #expect(shared.money?.contains("123.45") == true)
        #expect(ReportPresentation.safeName("C:\\private\\Project") == "Project")
    }

    @Test func zeroComparisonDoesNotInventPercentages() {
        let result = snapshot([event(0)])
        #expect(result.insight?.comparison == "新增")
        var report = WeeklyReport()
        #expect(report.comparison == "上一时段暂无记录")
        report.hasPrevious = true
        report.totals.input = 1
        #expect(report.comparison == "新增用量")
    }
    @Test func fullTimelineIncludesCompactionAfterLastResponse() {
        let e = event(0)
        let c = Compaction(date: now.addingTimeInterval(20), sessionId: "session", trigger: "manual",
                           preTokens: 8000, postTokens: 1000, durationMs: 200)
        let timeline = SessionTimeline.build(events: [e], costs: [1], metas: [:], compactions: [c],
                                               sessionID: "session", interval: nil, vendor: nil, book: book)
        #expect(timeline.compactions.count == 1)
        #expect(timeline.interval.end > c.date)
    }

    @Test func comparisonUsesElapsedTimeInsteadOfFuturePartOfToday() {
        var cal = Calendar.current
        cal.timeZone = .current
        let start = cal.startOfDay(for: now)
        let noon = start.addingTimeInterval(12 * 3600)
        let events = [event(0, at: start.addingTimeInterval(-20 * 3600)),
                      event(1, at: start.addingTimeInterval(-6 * 3600)), event(2, at: start.addingTimeInterval(3600))]
        let snap = UsageStore.build(events: events, costs: [1, 1, 1], savings: [0, 0, 0], metas: [:], range: .today,
                                     vendor: nil, now: noon, modelOrder: [:], book: book)
        #expect(snap.previous?.total == 360)
    }

    @Test func timelinePointerSelectionAndKeyboardZoomRespectBoundaries() {
        let end = now.addingTimeInterval(100)
        #expect(TimelineViewport.selection(start: now, end: end, dragWidth: 2) == nil)
        #expect(TimelineViewport.selection(start: end, end: now, dragWidth: -20) == now...end)
        #expect(TimelineViewport.zoom(now...end, around: now) == now...now.addingTimeInterval(50))
        #expect(TimelineViewport.zoom(now...end, around: end) == now.addingTimeInterval(50)...end)
    }

}

extension ExplorationTests {
    @Test func flowIndexMatchesWholeRecordTotalsAndPagesForCombinedFilters() throws {
        let events = (0..<470).map { index -> UsageEvent in
            var row = event(index, project: index.isMultiple(of: 2) ? "Atlas" : "Orbit")
            row.searches = index.isMultiple(of: 3) ? 1 : 0
            return row
        }
        let result = snapshot(events)
        let selection = FlowFilter(projects: ["Atlas"], models: [result.records[0].modelKey], category: .search)
        let sample = result.records.filter(selection.matches)
        let index = try #require(FlowRecordIndex(records: result.records, matching: selection))
        #expect(result.allFlowRecords.totalTokens == events.reduce(0) { $0 + $1.total })
        #expect(index.count == sample.count && index.totalTokens == sample.reduce(0) { $0 + $1.event.total })
        #expect(index.page(offset: 20, limit: 18).map(\.id) == sample.reversed().dropFirst(20).prefix(18).map(\.id))
        #expect(index.page(offset: index.count).isEmpty)
    }
}
