import SwiftUI
import Testing
@testable import TokenLens

struct ExecutionTests {
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    var interval: DateInterval { DateInterval(start: base, duration: 1000) }
    func json(_ type: String, _ payload: [String: Any], seconds: Double = 0) -> Data {
        let iso = ISO8601DateFormatter()
        let obj: [String: Any] = ["timestamp": iso.string(from: base.addingTimeInterval(seconds)), "type": type, "payload": payload]
        return try! JSONSerialization.data(withJSONObject: obj) + Data([10])
    }
    func event(_ id: String, thread: String = "root", turn: String? = "turn", model: String = "gpt-test", at: Double = 5) -> UsageEvent {
        var e = UsageEvent(date: base.addingTimeInterval(at), sessionId: thread, project: "Synthetic",
            model: model, vendor: Vendor.detect(model: model), client: .codex,
            input: 80, output: 20, write5m: 0, write1h: 0, cacheRead: 100, fast: false)
        e.recordID = id; e.turnID = turn; e.rootTurnID = "turn"; e.contextWindow = 1000
        return e
    }
    func turn(_ id: String, thread: String = "root", duration: Double = 10000, model: String = "gpt-test") -> ExecutionTurnRecord {
        ExecutionTurnRecord(id: id, threadID: thread, ownerIsExplicit: true, startedAt: base, endedAt: base.addingTimeInterval(10),
            observedAt: base.addingTimeInterval(10), durationMs: duration, firstTokenMs: 800, model: model, effort: "high", contextLimit: 1000, status: "completed")
    }
    func activity(_ id: String, start: Double?, end: Double, thread: String = "root", turn: String = "turn") -> ExecutionActivity {
        ExecutionActivity(id: id, threadID: thread, turnID: turn, kind: .command, startedAt: start.map { base.addingTimeInterval($0) },
            endedAt: base.addingTimeInterval(end), durationMs: start.map { (end - $0) * 1000 }, status: "completed", exitCode: 0)
    }

    @Test func replayedShorterCompletionKeepsLaterRecordedDuration() {
        var newest = turn("t", duration: 30_000)
        newest.endedAt = base.addingTimeInterval(30)
        var ledger = ExecutionLedger(turns: ["t": newest])
        ledger.merge(ExecutionLedger(turns: ["t": turn("t", duration: 10_000)]))
        #expect(ledger.turns["t"]?.durationMs == 30_000)
        #expect(ledger.turns["t"]?.endedAt == newest.endedAt)
    }

    @Test func denseScoreKeepsLateActivityAndOnlyUsesRecordedBoundaries() throws {
        var turn = ExecutionTurn(id: "t", threadID: "s", date: base)
        turn.startedAt = base.addingTimeInterval(-1000)
        turn.endedAt = base.addingTimeInterval(30_000)
        for i in 0..<10_000 {
            let begin = Double(i + (i >= 5_000 ? 1_000 : 0))
            turn.activities.append(activity(String(i), start: begin, end: begin + 2))
        }
        var late = activity("last-image", start: 12_000, end: 12_001)
        late.kind = .image
        turn.activities.append(late)
        turn.activities.append(activity("unknown-start", start: nil, end: 13_000))
        let layout = ExecutionScoreLayout(turn)
        #expect(layout.start == base && layout.end == base.addingTimeInterval(12_001))
        #expect(layout.timedCount == 10_001 && layout.missing == 1)
        #expect(layout.lanes.count == 3)
        #expect(layout.lanes.flatMap(\.activities).count == 10_001)
        let last = try #require(layout.lanes.last)
        #expect(last.activity(at: layout.end, tolerance: 0)?.id == "last-image")
        #expect(last.activity(at: layout.end.addingTimeInterval(0.5), tolerance: 1)?.id == "last-image")
        #expect(last.activity(at: layout.end.addingTimeInterval(2), tolerance: 1) == nil)
        #expect(layout.lanes.allSatisfy { $0.activity(at: base.addingTimeInterval(5_500), tolerance: 1) == nil })
    }

    @MainActor @Test func denseScorePaintsLateActivityAndPreservesTheLoggedGap() throws {
        var turn = ExecutionTurn(id: "t", threadID: "s", date: base)
        for i in 0..<500 {
            let start = Double(i + (i < 250 ? 0 : 500))
            turn.activities.append(activity(String(i), start: start, end: start + 1))
        }
        let view = ExecutionScore(layout: ExecutionScoreLayout(turn), selectedID: .constant(nil))
            .frame(width: 800)
            .environment(\.colorScheme, .light)
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        func hasInk(at x: Int) -> Bool {
            (0..<bitmap.pixelsHigh).contains { y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.blueComponent - color.redComponent > 0.2
            }
        }
        #expect(hasInk(at: 160))
        #expect(!hasInk(at: 445))
        #expect(hasInk(at: 755))
    }

    @Test func zeroDurationScoreKeepsOneRealInstant() {
        var turn = ExecutionTurn(id: "t", threadID: "s", date: base)
        turn.activities = [activity("point", start: 1, end: 1)]
        let layout = ExecutionScoreLayout(turn)
        #expect(layout.start == base.addingTimeInterval(1) && layout.end == layout.start)
        #expect(layout.lanes.first?.activity(at: layout.start, tolerance: 0)?.id == "point")
    }

    @Test func scoreKeepsEveryParallelTrackAndTheLastImageThroughTheEndOfTheTurn() throws {
        var events = [event("latest", at: 200)]
        let ledger = ExecutionDiagnostics.fixture(events: &events)
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [.unknown], interval: interval, vendor: nil)
        let layout = ExecutionScoreLayout(try #require(snapshot.turns.first))
        #expect(layout.lanes.count >= 9)
        #expect(Set(layout.lanes.map(\.id)).count == layout.lanes.count)
        #expect(layout.lanes.filter { $0.kind == .command }.map(\.ordinal) == [1, 2, 3])
        #expect(layout.lanes.filter { $0.kind == .command }.allSatisfy { $0.isParallel })
        #expect(layout.lanes.last?.kind == .image)
        #expect(layout.lanes.last?.activities.last?.endedAt == layout.end)
        #expect(layout.lanes.flatMap(\.activities).count == layout.timedCount)
    }

    @Test func contextBreaksAtMissingLimitsAndIgnoresEstimatedUsageAndOtherThreads() {
        var events = (0..<6).map { event("r\($0)", at: Double($0)) }
        events[1].contextWindow = 0
        events[3].kind = .background
        events[4].kind = .compactionEstimate
        events[5].contextWindow = nil
        var ledger = ExecutionLedger()
        for thread in ["root", "other"] {
            ledger.compactions[thread] = ExecutionCompaction(id: thread, threadID: thread, turnID: nil, date: base)
        }
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [], interval: interval, vendor: nil)
        let series = ExecutionHealthSeries(snapshot: snapshot, sessionID: "root")
        #expect(series.points.map(\.id) == ["r0", "r1", "r2", "r5"])
        #expect(series.tokens.count == 4 && series.occupancy.count == 2)
        #expect(series.occupancy.samples.map(\.segment) == [0, 2])
        #expect(snapshot.coverage.contextResponses == series.occupancy.count)
        #expect(series.marks.map(\.id) == ["root"])
        #expect(series.nearest(to: base.addingTimeInterval(1))?.occupancy == nil)
        let empty = ExecutionHealthSeries(snapshot: snapshot, sessionID: "absent")
        #expect(empty.tokens.samples.isEmpty && empty.marks.isEmpty)
    }

    @Test func initialHealthChartReusesBackgroundSamplesAndRemainsSessionScoped() throws {
        let events = [event("a", thread: "older", turn: "ta", at: 1), event("b", thread: "newer", turn: "tb", at: 2)]
        let snapshot = ExecutionSnapshot.build(ledger: ExecutionLedger(), events: events, costs: [], interval: interval, vendor: nil)
        let ready = try #require(snapshot.initialHealthSeries)
        #expect(ready.threadID == "newer" && ready.points.map(\.id) == ["b"])
        let first = snapshot.healthSeries(for: "newer")
        #expect(ready.tokens.samples.withUnsafeBufferPointer { lhs in
            first.tokens.samples.withUnsafeBufferPointer { $0.baseAddress == lhs.baseAddress }
        })
        let other = snapshot.scoped(to: "older")
        #expect(other.initialHealthSeries?.points.map(\.id) == ["a"])
        #expect(other.healthSeries(for: "newer").points.isEmpty)
        #expect(snapshot.scoped(to: "absent").initialHealthSeries == nil)
        var edited = snapshot
        edited.health.removeAll()
        #expect(edited.initialHealthSeries == nil && edited.healthSeries(for: "newer").points.isEmpty)
    }

    @Test func contextPreservesBothExtremesAndUnsampledRequestsAcrossLongSessions() {
        var snapshot = ExecutionSnapshot()
        for i in 0..<4_001 {
            let date = base.addingTimeInterval(Double(i))
            let tokens = i == 120 ? 12_000 : (i == 122 ? 0 : 100)
            snapshot.health.append(ExecutionHealthPoint(id: "r\(i)", threadID: "t", date: date,
                promptTokens: tokens, contextLimit: i == 121 ? 50 : 20_000, cacheShare: 0))
            if i % 5 == 0 {
                snapshot.compactions.append(ExecutionCompaction(id: "m\(i)", threadID: "t", date: date))
            }
        }
        let series = ExecutionHealthSeries(snapshot: snapshot, sessionID: "t")
        #expect(series.tokens.peak == 12_000 && series.occupancy.peak == 2)
        #expect(series.occupancy.ceiling >= 2)
        #expect(series.occupancy.samples.contains { $0.id == 121 && $0.value == 2 })
        #expect(series.tokens.samples.contains { $0.id == 120 && $0.value == 12_000 })
        for plot in [series.tokens, series.occupancy] {
            #expect(plot.count == 4_001 && plot.samples.count <= 240)
            #expect(plot.samples.first?.id == 0 && plot.samples.last?.id == 4_000)
            #expect(plot.samples.contains { $0.id == 122 && $0.value == 0 })
        }
        #expect(series.nearest(to: base.addingTimeInterval(3_501.2))?.id == "r3501")
        #expect(series.marks.count == 801 && series.tickMarks.count <= 120)
        let sourceIDs = Set(snapshot.compactions.map(\.id))
        #expect(series.tickMarks.allSatisfy { sourceIDs.contains($0.id) })
    }

    @Test func contextWithNoLimitKeepsRawTokensAndDoesNotInventCompression() {
        var snapshot = ExecutionSnapshot()
        snapshot.health = [800, 10].enumerated().map { index, tokens in
            ExecutionHealthPoint(id: "r\(index)", threadID: "t", date: base, promptTokens: tokens, cacheShare: 0)
        }
        let series = ExecutionHealthSeries(snapshot: snapshot, sessionID: "t")
        #expect(series.occupancy.samples.isEmpty)
        #expect(series.tokens.samples.map(\.value) == [800, 10])
        #expect(series.marks.isEmpty && series.tickMarks.isEmpty)
        #expect(series.domain.lowerBound < base && series.domain.upperBound > base)
    }

    @Test func realSchemaParsingIncrementalCompletionAndPrivacyProjection() {
        var file = FileParse(modified: base, size: 0)
        let setup = json("session_meta", ["id": "root", "cwd": "/synthetic/Project", "model_provider": "openai"])
            + json("event_msg", ["type": "task_started", "turn_id": "turn", "started_at": 1_700_000_000, "model_context_window": 128000])
            + json("turn_context", ["turn_id": "turn", "model": "gpt-test", "effort": "high"], seconds: 1)
            + json("event_msg", ["type": "item_completed", "thread_id": "root", "turn_id": "turn",
                "started_at_ms": 1_700_000_002_000, "completed_at_ms": 1_700_000_004_000,
                "item": ["type": "CommandExecution", "id": "cmd", "command": ["PRIVATE_COMMAND"], "aggregated_output": "PRIVATE_OUTPUT", "status": "completed", "exit_code": 0, "duration": ["secs": 2, "nanos": 0]]], seconds: 4)
            + json("token_usage_record", ["thread_id": "root", "session_id": "root", "turn_id": "turn", "root_turn_id": "turn", "response_id": "resp", "usage": ["input_tokens": 1000, "cached_input_tokens": 800, "output_tokens": 100]], seconds: 5)
        CodexParser.parse(setup, into: &file)
        #expect(file.events.count == 1)
        #expect(file.events.first?.event.turnID == "turn")
        #expect(file.events.first?.event.contextWindow == 128000)
        let previous = file.execution.fingerprint
        CodexParser.parse(json("event_msg", ["type": "task_complete", "turn_id": "turn", "completed_at": 1_700_000_010,
            "duration_ms": 10000, "time_to_first_token_ms": 300], seconds: 10), into: &file)
        #expect(file.execution.fingerprint != previous)
        #expect(file.events.count == 1)
        #expect(file.execution.turns["turn"]?.durationMs == 10000)
        #expect(file.execution.turns["turn"]?.firstTokenMs == 300)
        #expect(file.execution.activities.values.first?.durationMs == 2000)
        #expect(!String(describing: file.execution).contains("PRIVATE_"))
        #expect(file.execution.activities.values.first?.kind == .command)
    }

    @Test func forkHistoryKeepsOwnMetaButDeduplicatesExplicitParentActivity() {
        let parentMeta = json("session_meta", ["id": "root", "model_provider": "openai"])
        let history = json("event_msg", ["type": "task_started", "turn_id": "turn", "started_at": 1_700_000_000])
            + json("turn_context", ["turn_id": "turn", "model": "gpt-test", "effort": "high"])
            + json("event_msg", ["type": "item_completed", "thread_id": "root", "turn_id": "turn",
                "item": ["id": "command", "type": "CommandExecution", "status": "completed", "exit_code": 0]], seconds: 3)
        var parent = FileParse(modified: base, size: 0), fork = FileParse(modified: base, size: 0)
        CodexParser.parse(parentMeta + history, into: &parent)
        CodexParser.parse(json("session_meta", ["id": "fork", "forked_from_id": "root", "model_provider": "openai"]) + parentMeta + history, into: &fork)
        #expect(fork.codex?.sessionId == "fork")
        #expect(fork.execution.threads.count == 1)
        #expect(fork.execution.threads["fork"]?.parentID == nil)
        #expect(fork.execution.threads["fork"]?.forkParentID == "root")
        var merged = ExecutionLedger(); merged.merge(fork.execution); merged.merge(parent.execution)
        #expect(merged.activities.count == 1)
        #expect(merged.turns.count == 1)
        #expect(merged.turns["turn"]?.threadID == "root")
    }

    @Test func responseThreadOwnsUsageAndHealthWhenSessionIdentifiesRoot() throws {
        var file = FileParse(modified: base, size: 0)
        CodexParser.parse(json("session_meta", ["id": "child", "parent_thread_id": "root", "model_provider": "openai"])
            + json("event_msg", ["type": "task_started", "turn_id": "child-turn", "model_context_window": 1000])
            + json("turn_context", ["turn_id": "child-turn", "model": "gpt-test", "effort": "high"])
            + json("token_usage_record", ["session_id": "root", "thread_id": "child", "turn_id": "child-turn",
                "root_turn_id": "root-turn", "response_id": "child-response",
                "usage": ["input_tokens": 100, "cached_input_tokens": 80, "output_tokens": 20]], seconds: 5), into: &file)
        let response = try #require(file.events.first?.event)
        #expect(response.sessionId == "child")
        #expect(response.rootTurnID == "root-turn")
        let snapshot = ExecutionSnapshot.build(ledger: file.execution, events: [response], costs: [.complete(1)], interval: interval, vendor: .openai)
        let row = try #require(snapshot.turns.first)
        #expect(row.threadID == "child" && row.totals.total == 120)
        #expect(snapshot.health.first?.threadID == row.threadID)
        #expect(snapshot.scoped(to: row.threadID).health.count == 1)
        #expect(snapshot.scoped(to: "root").health.isEmpty)
        #expect(snapshot.agents.first { $0.id == "root" }?.directTokens == 0)
        #expect(snapshot.agents.first { $0.id == "root" }?.subtreeTokens == 120)
        #expect(snapshot.agents.first { $0.id == "child" }?.directTokens == 120)
    }

    @Test func compactionMetadataNeverChargesEmbeddedUsageAndSameDateStaysSeparate() {
        var file = FileParse(modified: base, size: 0)
        for id in ["root", "child"] {
            CodexParser.parse(json("compacted", ["compaction_response_id": "compact-" + id,
                "message": "PRIVATE_SUMMARY", "latest_token_usage_record": ["thread_id": id, "turn_id": id + "-turn", "usage": ["input_tokens": 1000, "output_tokens": 100]]], seconds: 5), into: &file)
        }
        #expect(file.events.isEmpty)
        #expect(file.execution.compactions.count == 2)
        #expect(Set(file.execution.compactions.values.map(\.threadID)) == ["root", "child"])
        #expect(!String(describing: file.execution).contains("PRIVATE_SUMMARY"))
        let scoped = ExecutionSnapshot.build(ledger: file.execution, events: [], costs: [], interval: interval, vendor: nil).scoped(to: "root")
        #expect(scoped.compactions.count == 1)
    }

    @Test func concurrentToolTimeUsesUnionAndMissingStartIsNotFabricated() throws {
        var ledger = ExecutionLedger()
        ledger.turns["turn"] = turn("turn")
        ledger.activities["a"] = activity("a", start: 1, end: 6)
        ledger.activities["b"] = activity("b", start: 4, end: 8)
        ledger.activities["c"] = activity("c", start: nil, end: 9)
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: [event("r")], costs: [.complete(1)], interval: interval, vendor: nil)
        let row = try #require(snapshot.turns.first)
        #expect(row.toolBusyMs == 7000)
        #expect(row.unassignedMs == 3000)
        #expect(snapshot.coverage.positionedActivities == 2)
        #expect(snapshot.tools.first?.summedDurationMs == 9000)
        #expect(snapshot.activities.first { $0.id == "c" }?.startedAt == nil)
    }

    @Test func sourceAndHalfOpenFilteringRespectMixedVendorThreads() {
        var ledger = ExecutionLedger()
        ledger.turns["openai"] = turn("openai")
        ledger.turns["deepseek"] = turn("deepseek", model: "deepseek-chat")
        ledger.activities["a"] = activity("a", start: 1, end: 4, turn: "openai")
        ledger.activities["b"] = activity("b", start: 1, end: 4, turn: "deepseek")
        ledger.activities["edge"] = activity("edge", start: 20, end: 21, turn: "openai")
        let events = [event("a", turn: "openai"), event("b", turn: "deepseek", model: "deepseek-chat"), event("edge", turn: "openai", at: 20)]
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [.complete(1), .complete(2), .complete(3)],
            interval: DateInterval(start: base, duration: 20), vendor: .openai)
        #expect(snapshot.turns.count == 1)
        #expect(snapshot.activities.count == 1)
        #expect(snapshot.health.count == 1)
        #expect(snapshot.turns.first?.totals.cost == 1)
    }

    @Test func agentsSeparateDirectFromSubtreeAndDoNotFollowForksOrCycles() throws {
        var ledger = ExecutionLedger()
        ledger.threads["root"] = ExecutionThread(id: "root")
        ledger.threads["child"] = ExecutionThread(id: "child", parentID: "root", label: "Worker")
        ledger.threads["fork"] = ExecutionThread(id: "fork", forkParentID: "root")
        ledger.threads["cycle-a"] = ExecutionThread(id: "cycle-a", parentID: "cycle-b")
        ledger.threads["cycle-b"] = ExecutionThread(id: "cycle-b", parentID: "cycle-a")
        let events = [event("r"), event("c", thread: "child", turn: "child-turn"), event("f", thread: "fork", turn: "fork-turn"), event("cy", thread: "cycle-a", turn: "cy-turn")]
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [.complete(1), .complete(2), .complete(3), .complete(4)], interval: interval, vendor: nil)
        let root = try #require(snapshot.agents.first { $0.id == "root" })
        #expect(root.directTokens == 200 && root.subtreeTokens == 400)
        #expect(root.directCost == 1 && root.subtreeCost == 3)
        #expect(snapshot.agents.first { $0.id == "fork" }?.parentID == nil)
        #expect(snapshot.agents.filter { $0.id.hasPrefix("cycle-") }.allSatisfy { $0.parentID == nil })
        #expect(Set(snapshot.scoped(to: "child").agents.map(\.id)) == ["root", "child"])
    }

    @Test func matrixMediansCoverageUnknownPricesAndPartialTurns() throws {
        var ledger = ExecutionLedger()
        ledger.turns["a"] = turn("a", duration: 1000)
        ledger.turns["b"] = turn("b", duration: 3000)
        ledger.turns["b"]?.firstTokenMs = nil
        let events = [event("a", turn: "a"), event("b", turn: "b"), event("unknown", turn: nil)]
        let all = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [.complete(1), .unknown, .complete(0)], interval: interval, vendor: nil)
        let cell = try #require(all.matrix.first)
        #expect(cell.medianDurationMs == 2000)
        #expect(cell.firstTokenSamples == 1)
        #expect(cell.usageSamples == 2 && cell.pricedSamples == 1 && !cell.entirelyUnpriced)
        #expect(all.coverage.responses == 3 && all.coverage.linkedResponses == 2)
        #expect(all.coverage.unpriced == 1)
        let partial = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [.complete(1), .unknown, .complete(0)],
            interval: DateInterval(start: base.addingTimeInterval(3), end: base.addingTimeInterval(30)), vendor: nil)
        #expect(partial.turns.filter { $0.status != "unlinked" }.allSatisfy { $0.isPartial && $0.durationMs == nil && $0.firstTokenMs == nil })
    }

    @Test func toolRankingMatchesStableFullSortIncludingSessionScope() {
        var ledger = ExecutionLedger()
        for i in 0..<60 {
            let id = String(i), end = Double(i + 20)
            let thread = i.isMultiple(of: 2) ? "root" : "other"
            var item = activity(id, start: end - Double(i % 9), end: end, thread: thread, turn: thread)
            item.kind = i.isMultiple(of: 7) ? .model : (i.isMultiple(of: 3) ? .edit : .command)
            if i.isMultiple(of: 5) { item.durationMs = nil }
            ledger.activities[id] = item
        }
        let all = ExecutionSnapshot.build(ledger: ledger, events: [], costs: [], interval: interval, vendor: nil)
        for scope in [all, all.scoped(to: "root")] {
            let tools = scope.activities.filter { $0.kind != .model }
            let ranked = tools.filter { $0.durationMs != nil }.sorted { ($0.durationMs ?? 0) > ($1.durationMs ?? 0) }
            #expect(scope.slowestTools.map(\.id) == ranked.prefix(12).map(\.id))
            #expect(scope.tools.reduce(0) { $0 + $1.count } == tools.count)
            #expect(scope.tools.reduce(0) { $0 + $1.timedCount } == ranked.count)
        }
    }

    @Test func timelineNearestKeepsFirstRecordForEqualDistancesAndRepeatedDates() {
        var timeline = SessionTimeline()
        for (i, seconds) in [1.0, 1.0, 3.0, 5.0, 5.0].enumerated() {
            let row = event(String(i), at: seconds)
            timeline.records.append(AnalysisRecord(id: row.recordID, event: row, charge: .unknown, parts: [], title: "sample"))
        }
        let plot = TimelinePlotRows(timeline)
        for offset in [0.0, 1, 1.5, 2, 2.5, 4, 5, 6] {
            let date = base.addingTimeInterval(offset)
            let expected = plot.rows.min { abs($0.event.date.timeIntervalSince(date)) < abs($1.event.date.timeIntervalSince(date)) }
            #expect(plot.nearest(to: date)?.id == expected?.id)
        }
        #expect(TimelinePlotRows().nearest(to: base) == nil)
    }

    @Test func heatDistributionMatchesPerBucketSumsForEveryMetric() {
        var cells: [HeatCell] = []
        for i in 0..<336 {
            cells.append(HeatCell(weekday: i / 48, slot: i % 48, tokens: i, requests: i % 7, amount: PricedAmount(value: Double(i) / 17, pricedRecords: 1)))
        }
        for metric in HeatMetric.allCases {
            let distribution = HeatDistribution(cells: cells, metric: metric)
            for hour in 0..<24 {
                let expected = cells.filter { $0.hour == hour }.map(metric.value).reduce(0, +)
                #expect(distribution.hours[hour] == expected)
            }
            for day in 0..<7 {
                let expected = cells.filter { $0.weekday == day }.map(metric.value).reduce(0, +)
                #expect(distribution.weekdays[day] == expected)
            }
        }
    }

    @Test func fingerprintTracksMetadataOnlyAndExitCodeChanges() {
        var ledger = ExecutionLedger(); ledger.turns["turn"] = turn("turn")
        ledger.activities["a"] = activity("a", start: 1, end: 2)
        let a = ledger.fingerprint
        ledger.activities["a"]?.exitCode = 1
        #expect(ledger.fingerprint != a)
        let b = ledger.fingerprint
        ledger.turns["turn"]?.rootTurnID = "different-root"
        #expect(ledger.fingerprint != b)
    }
    @Test func contextCapacityIsBoundToTheCurrentTurnAndRangeSpansAreClipped() {
        var file = FileParse(modified: base, size: 0)
        CodexParser.parse(json("session_meta", ["id": "root"])
            + json("event_msg", ["type": "task_started", "turn_id": "a", "model_context_window": 100000])
            + json("turn_context", ["turn_id": "a", "model": "gpt-test"])
            + json("turn_context", ["turn_id": "b", "model": "gpt-other"])
            + json("token_usage_record", ["thread_id": "root", "turn_id": "b", "response_id": "b0", "usage": ["input_tokens": 100, "output_tokens": 1]]), into: &file)
        #expect(file.events.first?.event.contextWindow == nil)
        CodexParser.parse(json("event_msg", ["type": "token_count", "info": ["model_context_window": 50000]])
            + json("token_usage_record", ["thread_id": "root", "turn_id": "b", "response_id": "b1", "usage": ["input_tokens": 100, "output_tokens": 1]]), into: &file)
        #expect(file.events.last?.event.contextWindow == 50000)
        var ledger = ExecutionLedger(); ledger.turns["turn"] = turn("turn", duration: 100000)
        ledger.turns["turn"]?.endedAt = base.addingTimeInterval(100)
        ledger.activities["a"] = activity("a", start: 0, end: 100)
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: [], costs: [],
            interval: DateInterval(start: base.addingTimeInterval(20), duration: 20), vendor: nil)
        #expect(snapshot.turns.count == 1 && snapshot.activities.count == 1)
        #expect(snapshot.activities.first?.startedAt == base.addingTimeInterval(20))
        #expect(snapshot.activities.first?.endedAt == base.addingTimeInterval(40))
        #expect(snapshot.activities.first?.durationMs == nil)
        #expect(snapshot.turns.first?.toolBusyMs == 20000)
        #expect(snapshot.turns.first?.durationMs == nil)
    }

    @Test func modelSwitchWithinOneTurnDoesNotAssignEverythingToLastModel() {
        var ledger = ExecutionLedger(); ledger.turns["turn"] = turn("turn")
        let events = [event("a", model: "gpt-a"), event("b", model: "gpt-b")]
        let snapshot = ExecutionSnapshot.build(ledger: ledger, events: events, costs: [.complete(1), .complete(2)], interval: interval, vendor: nil)
        #expect(snapshot.matrix.count == 1)
        #expect(snapshot.matrix.first?.model == "多模型")
        #expect(snapshot.matrix.first?.cost == 3)
    }

    @Test func forkCompactionUsesCurrentTurnInsteadOfEmbeddedParentUsage() {
        var file = FileParse(modified: base, size: 0)
        CodexParser.parse(json("session_meta", ["id": "child", "forked_from_id": "parent"])
            + json("event_msg", ["type": "task_started", "turn_id": "child-turn"])
            + json("turn_context", ["turn_id": "child-turn", "model": "gpt-test"])
            + json("compacted", ["compaction_response_id": "comp", "latest_token_usage_record": ["thread_id": "parent", "turn_id": "parent-turn"]]), into: &file)
        #expect(file.execution.compactions.values.first?.threadID == "child")
        #expect(file.execution.compactions.values.first?.turnID == "child-turn")
    }


    // In a spawned log, the copied prefix is stamped with the *spawn* time.
    // It can end the parent's active turn locally, without ending that turn in the parent.
    @Test func spawnedHistoryDoesNotInterruptTheLiveParent() throws {
        func row(_ ordinal: Int, _ type: String, _ payload: [String: Any], _ seconds: Int) throws -> Data {
            let envelope: [String: Any] = ["ordinal": ordinal, "type": type, "payload": payload,
                "timestamp": ISO8601DateFormatter().string(from: base.addingTimeInterval(Double(seconds)))]
            return try JSONSerialization.data(withJSONObject: envelope) + Data([10])
        }
        var parent = FileParse(modified: base, size: 0)
        let start: [String: Any] = ["type": "task_started", "turn_id": "active", "started_at": 1_700_000_010]
        CodexParser.parse(json("session_meta", ["id": "parent"])
            + json("event_msg", start, seconds: 10)
            + json("event_msg", ["type": "item_completed", "thread_id": "parent", "turn_id": "active",
                "item": ["id": "tool", "type": "CommandExecution", "status": "failed", "exit_code": 1]], seconds: 20),
            into: &parent)
        let header = try row(0, "session_meta", ["id": "child", "parent_thread_id": "parent",
            "forked_from_id": "parent", "subagent_history_start_ordinal": 6], 39)
        let prefix = try row(1, "session_meta", ["id": "parent"], 39)
            + row(2, "event_msg", start, 39)
            + row(3, "event_msg", ["type": "turn_aborted", "turn_id": "active", "reason": "interrupted"], 39)
            + row(4, "event_msg", ["type": "exec_approval_request", "call_id": "inherited"], 39)
            + row(5, "token_usage_record", ["thread_id": "parent", "turn_id": "active", "response_id": "copy",
                "usage": ["input_tokens": 50, "output_tokens": 5]], 39)
        let own = try row(6, "event_msg", ["type": "task_started", "turn_id": "child-turn"], 39)
            + row(7, "token_usage_record", ["thread_id": "child", "turn_id": "child-turn", "response_id": "own",
                "usage": ["input_tokens": 10, "output_tokens": 3]], 40)
        var fork = FileParse(modified: base, size: 0)
        var cursor = CodexState()
        for piece in [header, prefix, own] {
            CodexParser.parse(piece, into: &fork)
            CodexWaitState.scan(piece, state: &cursor)
        }
        for reverse in [false, true] {
            var merged = ExecutionLedger()
            for ledger in (reverse ? [fork.execution, parent.execution] : [parent.execution, fork.execution]) { merged.merge(ledger) }
            let active = WorkReply.recent(merged, events: [], now: base.addingTimeInterval(50))
            #expect(active.map(\.outcome) == [.running])
            #expect(merged.turns["active"]?.endedAt == nil)
            #expect(merged.turns["child-turn"]?.threadID == "child")
            #expect(merged.activities.count == 1)
            var finished = parent
            CodexParser.parse(json("event_msg", ["type": "task_complete", "turn_id": "active"],
                                   seconds: 163), into: &finished)
            merged.merge(finished.execution)
            #expect(WorkReply.recent(merged, events: [], now: base.addingTimeInterval(164)).map(\.outcome) == [.completed])
        }
        #expect(fork.execution.turns["active"] == nil)
        #expect(cursor.waits?.pending.isEmpty == true && fork.codex?.waits?.pending.isEmpty == true)
        #expect(cursor.waits?.runningTurn?.id == "child-turn")
        #expect(fork.events.map(\.event.total) == [13])
    }
}
