import Foundation
import SwiftUI
import Testing
@testable import TokenLens

struct BoostTests {
    @Test func slowScansLeaveAnIdleIntervalEvenUnderContinuousWrites() {
        let start = ContinuousClock.now
        var plan = LedgerReloadPlan()
        plan.started(at: start)
        let finished = start.advanced(by: .seconds(9))
        #expect(plan.request(boostWrite: false, active: true, scanMillis: 9000, now: finished) == finished.advanced(by: .seconds(8)))
        #expect(plan.request(boostWrite: true, active: true, scanMillis: 9000, now: finished) == finished.advanced(by: .seconds(3)))
        #expect(plan.request(boostWrite: true, active: true, scanMillis: 9000, now: finished) == nil)
        plan.started(at: finished)
        let later = finished.advanced(by: .seconds(60))
        #expect(plan.request(boostWrite: false, active: false, scanMillis: 60000, now: later) == later.advanced(by: .seconds(15)))
    }

    @Test func liveWriteAdvancesExistingDeadlineAndCoalescesWithoutPolling() {
        let start = ContinuousClock.now
        var plan = LedgerReloadPlan()
        plan.started(at: start)
        let at = start.advanced(by: .milliseconds(160))
        let foreground = start.advanced(by: .seconds(5))
        let rapid = start.advanced(by: .seconds(1))
        #expect(plan.request(boostWrite: false, active: false, scanMillis: 0, now: at) == start.advanced(by: .seconds(30)))
        #expect(plan.request(boostWrite: false, active: true, scanMillis: 0, now: at) == foreground)
        #expect(plan.request(boostWrite: true, active: false, scanMillis: 120, now: at) == rapid)
        for ms in stride(from: 200, to: 1_000, by: 50) {
            let time = start.advanced(by: .milliseconds(ms))
            #expect(plan.request(boostWrite: true, active: true, scanMillis: 120, now: time) == nil)
        }
        #expect(plan.deadline == rapid)
        plan.started(at: rapid)
        #expect(plan.deadline == nil)
        #expect(plan.request(boostWrite: true, active: true, scanMillis: 890, now: rapid) == rapid.advanced(by: .milliseconds(1_780)))
        plan.started(at: rapid)
        let afterIdle = start.advanced(by: .seconds(62))
        #expect(plan.request(boostWrite: true, active: true, scanMillis: 120, now: afterIdle) == afterIdle)
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ id: String, at seconds: Double = 1, tokens: Int = 70, project: String = "Atlas",
                     client: Client = .codex, vendor: Vendor = .openai) -> UsageEvent {
        UsageEvent(recordID: id, date: start.addingTimeInterval(seconds), sessionId: "s", project: project,
                   model: "gpt-6.1-sol", vendor: vendor, client: client, input: tokens - 10,
                   output: 10, write5m: 0, write1h: 0, cacheRead: 0, fast: false)
    }

    @MainActor @Test func monitorSharesProviderTotalsAndRejectsLateWritesAcrossRestarts() throws {
        let scope = UsageScope.vendor(.openai)
        let monitor = BoostMonitor()
        monitor.reset(scope: scope, since: start)
        let event = row("initial", tokens: 200)
        let receipt = try #require(BoostReading(event, scope: scope, since: start))
        let revised = try #require(BoostReading(row("initial", tokens: 280), scope: scope, since: start))
        let other = try #require(BoostReading(row("second", at: 2, tokens: 360, project: "Lyra"), scope: scope, since: start))
        monitor.ingestTail([receipt, receipt, other], at: start.addingTimeInterval(3))
        monitor.ingestTail([revised, receipt], at: start.addingTimeInterval(4))
        #expect(monitor.readout.requests == 2 && monitor.readout.tokens == 640)
        #expect(monitor.providerReadouts[.chatgpt] == monitor.readout)
        monitor.select("Lyra")
        #expect(monitor.readout.requests == 1 && monitor.readout.tokens == 360)
        #expect(monitor.providerReadouts[.chatgpt] == monitor.readout)
        monitor.reset(scope: nil)
        monitor.ingestTail([other])
        #expect(monitor.readout.requests == 0 && monitor.providerReadouts.isEmpty)
        monitor.reset(scope: scope, since: start.addingTimeInterval(5))
        monitor.ingestTail([revised, other])
        #expect(monitor.readout.tokens == 0 && monitor.project == nil)
    }

    @Test func sessionScopeProjectsAndLedgerHandoff() throws {
        let scope = UsageScope.vendor(.openai)
        var counter = BoostCounter(start: start, scope: scope)
        let first = row("a"), another = row("b", at: 2, tokens: 30, project: "Orbit")
        var hidden = row("bg")
        hidden.kind = .background
        let candidates = [first, first, another, row("past", at: -1), row("other", vendor: .anthropic),
                          row("web", client: .chat), hidden]
        counter.append(candidates.compactMap { BoostReading($0, scope: scope, since: start) }, at: start.addingTimeInterval(3))
        #expect(counter.readout(project: nil).tokens == 100)
        #expect(counter.readout(project: "Atlas").requests == 1)
        #expect(counter.readout(project: "Orbit").latest?.id == "b")
        counter.reconcile(sorted: [first], scannedFrom: start.addingTimeInterval(2))
        #expect(counter.readout(project: nil).tokens == 100)
        #expect(counter.outstanding.count == 1)
        counter.reconcile(sorted: [first, another], scannedFrom: start.addingTimeInterval(4))
        #expect(counter.readout(project: nil).tokens == 100 && counter.outstanding.isEmpty)
        let newer = try #require(BoostReading(row("a", tokens: 90), scope: scope, since: start))
        counter.append([newer], at: start.addingTimeInterval(5))
        #expect(counter.readout(project: nil).tokens == 120 && counter.readout(project: nil).requests == 2)
        #expect(BoostReading(row("a"), scope: .antigravity, since: start) == nil)
        #expect(BoostReading(row("a", client: .antigravity, vendor: .anthropic), scope: .antigravity, since: start) != nil)
    }

    @Test func watchPlanSelectsSixDistinctNewestLogsFromTheEnabledScope() async throws {
        let alias = "/tmp/boost-plan-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: alias, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: alias) }
        var codex = SourceStatus(client: .codex, root: alias, enabled: true)
        codex.locations = [.init(label: "Local", path: alias, exists: true)]
        var cache: [String: FileParse] = [:]
        for index in 0..<2_000 {
            cache[alias + "/log-\(index).jsonl"] = FileParse(modified: start.addingTimeInterval(Double(index)), size: 0)
        }
        let physical = "/private" + alias
        cache[physical + "/log-1999.jsonl"] = FileParse(modified: start.addingTimeInterval(2_001), size: 0)
        cache[alias + "/other.jsonl.zst"] = FileParse(modified: start.addingTimeInterval(2_002), size: 0)
        cache[alias + "-other/log.jsonl"] = FileParse(modified: start.addingTimeInterval(2_003), size: 0)
        let tail = BoostTail()
        let plan = await tail.prepare(sources: [codex], scope: .all, cache: cache)
        let expected = (1_994...1_999).reversed().map { physical + "/log-\($0).jsonl" }
        #expect(plan.recent == expected)
        let other = await tail.prepare(sources: [codex], scope: .antigravity, cache: cache)
        #expect(other.roots.isEmpty && other.recent.isEmpty)
        codex.enabled = false
        let disabled = await tail.prepare(sources: [codex], scope: .all, cache: cache)
        #expect(disabled.roots.isEmpty && disabled.recent.isEmpty)
    }

    @Test func onlyNewUsageAdvancesTheRapidScan() throws {
        var counter = BoostCounter(start: start, scope: .all)
        let event = row("a")
        let first = try #require(BoostReading(event, scope: .all, since: start))
        let older = try #require(BoostReading(row("a", tokens: 50), scope: .all, since: start))
        let stale = try #require(BoostReading(row("stale", at: -1), scope: .all, since: .distantPast))
        let increased = try #require(BoostReading(row("a", tokens: 90), scope: .all, since: start))
        let fresh = counter.append([first], at: start)
        let replayed = counter.append([first, older, stale], at: start.addingTimeInterval(2))
        #expect(fresh && !replayed)
        counter.reconcile(sorted: [event], scannedFrom: start.addingTimeInterval(3))
        let repeated = counter.append([first, older], at: start.addingTimeInterval(4))
        let progressed = counter.append([first, increased, older], at: start.addingTimeInterval(5))
        #expect(!repeated && progressed)
        #expect(counter.readout(project: nil).tokens == 90 && counter.readout(project: nil).requests == 1)
    }

    @Test func incrementalReadoutsFollowCumulativeBlocksAndProjectCorrections() {
        var counter = BoostCounter(start: start, scope: .all)
        let first = row("a", at: 1), second = row("b", at: 2, project: "Orbit")
        counter.reconcile(sorted: [first, second], scannedFrom: start)
        let updates = [row("a", at: 1, tokens: 90), row("a", at: 1, tokens: 110),
                       row("a", at: 1, tokens: 90), row("b", at: 2, tokens: 75, project: "Orbit")]
        counter.append(updates.compactMap { BoostReading($0, scope: .all, since: start) }, at: start.addingTimeInterval(3))
        #expect(counter.readout(project: nil).tokens == 185)
        #expect(counter.readout(project: nil).requests == 2)
        #expect(counter.readout(project: nil).latest?.tokens == 75)
        #expect(counter.readout(project: "Atlas").latest?.tokens == 110)
        let corrected = row("b", at: 0, tokens: 80, project: "Atlas")
        counter.append([corrected].compactMap { BoostReading($0, scope: .all, since: start) }, at: start.addingTimeInterval(4))
        #expect(counter.readout(project: "Orbit") == BoostCounter.Readout())
        #expect(counter.readout(project: nil).latest?.id == "a")
        #expect(counter.readout(project: "Atlas").tokens == 190 && counter.readout(project: "Atlas").requests == 2)
        counter.reconcile(sorted: [corrected, updates[1]], scannedFrom: start.addingTimeInterval(5))
        #expect(counter.outstanding.isEmpty)
        #expect(counter.readout(project: nil) == counter.readout(project: "Atlas"))
        #expect(counter.readout(project: nil).tokens == 190 && counter.readout(project: nil).requests == 2)
    }

    @Test func headlinePreviewCannotDoubleCountOrLeakAcrossPeriods() throws {
        var snapshot = Snapshot()
        snapshot.interval = DateInterval(start: start, duration: 30)
        let first = row("1"), second = row("2", at: 3)
        snapshot.totals.add(first, cost: 1)
        snapshot.boostBasis["1"] = BoostBasis(tokens: first.total, cost: .complete(1))
        var counter = BoostCounter(start: start, scope: .all)
        counter.append([first, second, row("later", at: 30)].compactMap {
            BoostReading($0, scope: .all, since: start, cost: .complete(1))
        }, at: start.addingTimeInterval(4))
        let preview = BoostProjection(snapshot: snapshot, pending: counter.outstanding)
        #expect(preview.tokens == 140 && preview.amount.value == 2)
        #expect(snapshot.totals.total == 70)
        snapshot.pricingRevision += 1
        let repriced = BoostProjection(snapshot: snapshot, pending: counter.outstanding)
        #expect(repriced.tokens == 140 && repriced.amount == PricedAmount(value: 1, pricedRecords: 1, unpriced: 1))
    }

    @Test func laterClaudeBlocksReplacePricedOrUnpricedBasisUntilTheDashboardCatchesUp() throws {
        let first = row("cc|r", client: .claudeCode, vendor: .anthropic)
        let next = row("cc|r", at: 5, tokens: 90, client: .claudeCode, vendor: .anthropic)
        let scope = UsageScope.vendor(.anthropic)
        let book = PriceBook(rules: [], usdToCny: 7, display: .usd)
        func dashboard(_ event: UsageEvent, cost: Double?, since: Date?) -> Snapshot {
            UsageStore.build(events: [event], costs: [LedgerCharge(cost)], savings: [0], metas: [:], range: .today,
                             vendor: .anthropic, now: start.addingTimeInterval(12), modelOrder: [:], book: book, boostStart: since)
        }
        #expect(dashboard(first, cost: 1, since: nil).boostBasis.isEmpty)
        #expect(dashboard(first, cost: 1, since: next.date).boostBasis.isEmpty)
        let stale = dashboard(first, cost: 1, since: start)
        var counter = BoostCounter(start: start, scope: scope)
        counter.reconcile(sorted: [first], scannedFrom: start)
        let reading = try #require(BoostReading(next, scope: scope, since: start, cost: .complete(2)))
        counter.append([reading], at: next.date)
        let preview = BoostProjection(snapshot: stale, pending: counter.outstanding)
        #expect(preview.tokens == 90 && preview.amount == PricedAmount(value: 2, pricedRecords: 1))
        let missing = dashboard(first, cost: nil, since: start)
        let priced = BoostProjection(snapshot: missing, pending: counter.outstanding)
        #expect(priced.tokens == 90 && priced.amount == preview.amount)
        let unpriced = try #require(BoostReading(next, scope: scope, since: start))
        #expect(BoostProjection(snapshot: stale, pending: [unpriced.id: unpriced]).amount == PricedAmount(unpriced: 1))
        var switched = stale
        switched.vendor = .openai
        #expect(BoostProjection(snapshot: switched, pending: counter.outstanding).tokens == first.total)
        let onScreen = counter.outstanding
        counter.reconcile(sorted: [next], scannedFrom: next.date)
        #expect(counter.outstanding.isEmpty && counter.readout(project: nil).tokens == 90)
        let retained = counter.projection(over: stale, retaining: onScreen)
        #expect(BoostProjection(snapshot: stale, pending: retained).tokens == 90)
        let current = dashboard(next, cost: 2, since: start)
        #expect(counter.projection(over: current, retaining: retained).isEmpty)
        #expect(BoostProjection(snapshot: current, pending: retained).amount == preview.amount)
    }

    @Test func rootUsesOneCursorAndLedgerOffsetForConfiguredAndPhysicalPaths() async throws {
        let alias = "/tmp/boost-alias-" + UUID().uuidString
        let folder = URL(fileURLWithPath: alias).appending(path: "tokenlens-usage")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: alias) }
        let root = BoostTail.Root(path: alias, client: .antigravity)
        let configured = alias + "/tokenlens-usage/atlas.jsonl"
        let physical = "/private" + configured
        #expect(root.accepts(configured) && root.accepts(physical))
        let physicalRoot = BoostTail.Root(path: "/private" + alias, client: .antigravity)
        #expect(physicalRoot.accepts(configured) && physicalRoot.canonical(configured) == physical)
        #expect(!root.accepts(alias + "-other/tokenlens-usage/atlas.jsonl"))
        #expect(root.canonical(configured) == physical && root.canonical(physical) == physical)
        let url = URL(fileURLWithPath: configured)
        let line = #"{"step_index":1,"type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T09:15:12Z","model":"gemini-2.5-pro","input_tokens":100,"output_tokens":20}"# + "\n"
        try Data(line.utf8).write(to: url)
        var parsed = FileParse(modified: .now, size: line.utf8.count)
        parsed.offset = line.utf8.count
        parsed.indexIdentity = LedgerFileIdentity(url)
        let stream = try FileHandle(forWritingTo: url)
        defer { try? stream.close() }
        try stream.seekToEnd()
        try stream.write(contentsOf: Data(line.replacingOccurrences(of: "index\":1", with: "index\":2").utf8))
        let tail = BoostTail()
        let book = PriceBook(rules: [], usdToCny: 7, display: .usd)
        let batch = await tail.read(paths: [physical], roots: [root], cache: [configured: parsed], catalog: .init(),
                                    scope: .antigravity, since: .distantPast, book: book)
        #expect(batch.rows.map(\.id) == ["antigravity:atlas:2"])
        let replay = await tail.read(paths: [configured], roots: [root], cache: [physical: parsed], catalog: .init(),
                                     scope: .antigravity, since: .distantPast, book: book)
        #expect(replay.rows.isEmpty && !replay.requiresScan)
    }

    @Test func claudeTailPreservesFirstTimestampAndPerFieldMaximaAcrossWrites() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "chat.jsonl")
        let first = #"{"type":"assistant","sessionId":"s","timestamp":"2026-12-09T09:15:12Z","requestId":"r","message":{"id":"a","model":"claude-opus-4-6","usage":{"input_tokens":60,"output_tokens":10}}}"# + "\n"
        let next = #"{"type":"assistant","sessionId":"s","timestamp":"2026-12-09T09:15:17Z","requestId":"r","message":{"id":"a","model":"claude-opus-4-6","usage":{"output_tokens":30}}}"# + "\n"
        try Data(first.utf8).write(to: url)
        let tail = BoostTail()
        let book = PriceBook(rules: [], usdToCny: 7, display: .usd)
        func read(_ cache: [String: FileParse] = [:], since: Date = .distantPast) async -> BoostTail.Batch {
            await tail.read(paths: [url.path], roots: [.init(path: folder.path, client: .claudeCode)], cache: cache,
                            catalog: .init(), scope: .all, since: since, book: book)
        }
        let firstBatch = await read()
        let original = try #require(firstBatch.rows.first)
        let stream = try FileHandle(forWritingTo: url)
        defer { try? stream.close() }
        try stream.seekToEnd()
        try stream.write(contentsOf: Data(next.utf8))
        let later = await read()
        let merged = try #require(later.rows.first)
        #expect(merged.date == original.date && merged.id == original.id && merged.tokens == 90)
        #expect(merged.model == "claude-opus-4-6")
        try stream.truncate(atOffset: 0)
        try stream.seek(toOffset: 0)
        try stream.write(contentsOf: Data(first.utf8))
        let truncated = await read()
        #expect(truncated.requiresScan && truncated.rows.isEmpty)
        var parsed = FileParse(modified: .now, size: first.utf8.count)
        UsageLoader.consume(Data(first.utf8), into: &parsed, kind: .claudeCode)
        parsed.indexIdentity = LedgerFileIdentity(url)
        try stream.write(contentsOf: Data(next.utf8))
        var restored = parsed
        restored.fromIndex = true
        restored.claude = nil
        let cold = await BoostTail().read(paths: [url.path], roots: [.init(path: folder.path, client: .claudeCode)],
                                          cache: [url.path: restored], catalog: .init(), scope: .all, since: .distantPast, book: book)
        #expect(cold.rows == [merged])
        let recovered = await read([url.path: parsed])
        #expect(recovered.rows == [merged])
        try stream.write(contentsOf: Data(repeating: 0x20, count: 2 * 1024 * 1024 + 1))
        let oversized = await read([url.path: parsed])
        #expect(oversized.requiresScan && oversized.rows.isEmpty)
    }

    @Test func openFileTailUsesCompleteResponseRowsAcrossPartialWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "rollout-s.jsonl")
        let prefix = """
        {"type":"session_meta","payload":{"id":"session","cwd":"/demo/Atlas"}}
        {"type":"turn_context","payload":{"model":"gpt-6.1-sol"}}
        """ + "\n"
        try Data(prefix.utf8).write(to: file)
        let stream = try FileHandle(forWritingTo: file)
        defer { try? stream.close() }
        try stream.seekToEnd()
        let tail = BoostTail()
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        func read() async -> [BoostReading] {
            await tail.read(paths: [file.path], roots: [.init(path: root.path, client: .codex)], cache: [:], catalog: .init(),
                            scope: .vendor(.openai), since: .distantPast, book: book).rows
        }
        let text = """
        {"type":"token_usage_record","timestamp":"2026-12-09T09:15:12Z","payload":{"response_id":"test","model":"gpt-5.4-mini","usage":{"input_tokens":100,"cached_input_tokens":60,"output_tokens":20,"reasoning_output_tokens":10}}}
        """
        try stream.write(contentsOf: Data(text.utf8))
        let incomplete = await read()
        #expect(incomplete.isEmpty)
        try stream.write(contentsOf: Data("\n".utf8))
        let rows = await read()
        #expect(rows.count == 1 && rows[0].tokens == 120 && rows[0].id == "cx|test" && rows[0].cost.known != nil)
        #expect(rows.first?.model == "gpt-5.4-mini")
        let repeated = await read()
        #expect(repeated.isEmpty)
        let duplicate = #"{"type":"event_msg","timestamp":"2026-12-09T09:15:12Z","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":120},"last_token_usage":{"input_tokens":100,"output_tokens":20}}}}"#
        try stream.write(contentsOf: Data((duplicate + "\n").utf8))
        let totals = await read()
        #expect(totals.isEmpty)
    }

    @Test func cumulativeChartMatchesTheBucketUnderThePointer() {
        var first = Bucket(date: start), last = Bucket(date: start.addingTimeInterval(7200))
        first.add(row("a"), cost: .complete(0.1), saved: 0, light: true)
        last.add(row("b", tokens: 140), cost: .unknown, saved: 0, light: true)
        let series = CumulativeSeries([first, Bucket(date: start.addingTimeInterval(3600)), last])
        #expect(series.points.map(\.total) == [70, 70, 210])
        #expect(series.points.map(\.added) == [70, 0, 140])
        #expect(series.points.map(\.totalRequests) == [1, 1, 2])
        #expect(series.points.map(\.requests) == [1, 0, 1])
        #expect(series.maximum(for: .cumulative) == 210 && series.maximum(for: .interval) == 140)
        #expect(series.points[1].tokens(for: .cumulative) == 70 && series.points[1].tokens(for: .interval) == 0)
        #expect(series.adjacent(to: nil, forward: false) == 2 && series.adjacent(to: nil, forward: true) == 0)
        #expect(series.adjacent(to: 0, forward: false) == 0 && series.adjacent(to: 2, forward: true) == 2)
        #expect(series.adjacent(to: 1, forward: true) == 2 && series.adjacent(to: 1, forward: false) == 0)
        #expect(series.points.last?.accumulated.unpriced == 1)
        #expect(series.index(at: 0, width: 300) == 0 && series.index(at: 99, width: 300) == 0)
        #expect(series.index(at: 100, width: 300) == 1 && series.index(at: 300, width: 300) == 2)
        #expect(series.index(at: -1, width: 300) == nil && series.index(at: 1, width: 0) == nil)
        #expect(CumulativeSeries([]).index(at: 0, width: 200) == nil)
        #expect(CumulativeSeries([]).adjacent(to: nil, forward: true) == nil)
        #expect(CumulativeSeries([]).maximum(for: .interval) == 0)
        let days = (0..<11).map { Bucket(date: start.addingTimeInterval(Double($0) * 86400)) }
        #expect(CumulativeSeries(days).axisTicks == [0.5, 3.5, 6.5, 10.5])
    }

    @MainActor @Test func intervalViewDrawsSeparateBarsForActiveHours() throws {
        let buckets = (0..<8).map { index in
            var bucket = Bucket(date: start.addingTimeInterval(Double(index) * 3_600))
            if index % 2 == 1 {
                bucket.add(row("hour-\(index)"), cost: .complete(0.1), saved: 0, light: true)
            }
            return bucket
        }
        let series = CumulativeSeries(buckets)
        func runsByRow(_ mode: UsageChartMode) throws -> [Int] {
            let chart = CumulativeChart(series: series, mode: mode, hourly: true,
                                        tone: Color(red: 0, green: 0.84, blue: 0.1))
                .frame(width: 320, height: 128)
                .background(.white)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: chart)
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            return (0..<bitmap.pixelsHigh).map { y in
                var runs = 0, inside = false
                for x in 0..<bitmap.pixelsWide {
                    let rgb = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                    let green = rgb.map { $0.greenComponent > 0.6 && $0.redComponent < 0.25 } ?? false
                    if green && !inside { runs += 1 }
                    inside = green
                }
                return runs
            }
        }
        let bars = try runsByRow(.interval)
        let cumulative = try runsByRow(.cumulative)
        #expect(bars[bars.count / 2] == 4)
        #expect(cumulative[cumulative.count / 2] < 4)
        // All four equal peaks also appear in the separate volume strip under the line.
        #expect(cumulative.filter { $0 == 4 }.count >= 3)
    }
}
