import AppKit
import Foundation
import Testing
import QuartzCore
@testable import TokenLens

struct UsageTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func quota(percent: Any = 23.0, minutes: Any = 10080, reset: Any? = nil,
               id: String = "codex", at: Date? = nil) -> CodexQuota? {
        CodexQuota.parse(["limit_id": id, "plan_type": "pro",
                          "primary": ["used_percent": percent, "window_minutes": minutes,
                                      "resets_at": reset ?? now.addingTimeInterval(3600).timeIntervalSince1970],
                          "secondary": NSNull()], at: at ?? now)
    }

    func event(vendor: Vendor = .openai, at date: Date? = nil, input: Int = 100, output: Int = 20,
               cacheRead: Int = 80, write: Int = 0) -> UsageEvent {
        UsageEvent(date: date ?? now, sessionId: "test-session", project: "test", model: "gpt-6.1-sol",
                   vendor: vendor, client: .codex, input: input, output: output, write5m: write, write1h: 0,
                   cacheRead: cacheRead, fast: false)
    }

    func line(_ type: String, _ payload: [String: Any], at date: Date? = nil) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: ["type": type,
            "timestamp": ISO8601DateFormatter().string(from: date ?? now), "payload": payload])
        data.append(0x0A)
        return data
    }

    @Test func testPrimaryCanBeWeeklyWithoutInventingFiveHours() throws {
        let q = try #require(quota())
        #expect(q.windows.count == 1)
        #expect(q.windows[0].label == "每周额度")
        #expect(q.windows[0].remainingPercent == 77)
        #expect(q.planLabel == "Pro")
        #expect(quota(minutes: 300)?.windows.first?.label == "5 小时窗口")
        #expect(quota(minutes: 90)?.windows.first?.label == "90 分钟窗口")
    }

    @Test func testMissingAndInvalidQuotaAreNotZeroOrUnlimited() {
        #expect(CodexQuota.parse([:], at: now) == nil)
        for invalid: Any in [-1, 101, true, "10"] {
            #expect(quota(percent: invalid)?.windows.isEmpty == true)
        }
        #expect(quota(percent: 0)?.windows.first?.usedPercent == 0)
        #expect(quota(percent: 100)?.windows.first?.remainingPercent == 0)
        #expect(quota(id: "codex_review") == nil)
        #expect(quota(minutes: -1)?.windows.first?.minutes == nil)
        #expect(quota(reset: 0)?.windows.first?.resetsAt == nil)
    }

    @Test func testExpiryAndFreshnessDoNotResetTheReportedPercentage() throws {
        let q = try #require(quota())
        #expect(!(q.stale(at: now.addingTimeInterval(900))))
        #expect(q.stale(at: now.addingTimeInterval(901)))
        #expect(q.windows[0].expired(at: now.addingTimeInterval(3600)))
        #expect(q.windows[0].usedPercent == 23)
    }

    @Test func testLatestSnapshotIsAtomicAndNotMaximumUsage() throws {
        let old = try #require(quota(percent: 92))
        let recent = try #require(CodexQuota.parse(["primary": NSNull(), "secondary": NSNull()], at: now.addingTimeInterval(2)))
        #expect(CodexQuota.latest([recent, old]) == recent)
        #expect(recent.windows.isEmpty)
        #expect(quota(percent: 2)?.fingerprint != quota(percent: 3)?.fingerprint)
    }

    @Test func testQuotaOnlyEventsUpdateIncrementallyAndIgnoreOlderOrOtherPools() throws {
        var parsed = FileParse(modified: now, size: 0)
        let limits: [String: Any] = ["limit_id": "codex", "primary": ["used_percent": 8, "window_minutes": 10080], "secondary": NSNull()]
        CodexParser.parse(try line("event_msg", ["type": "token_count", "info": NSNull(), "rate_limits": limits]), into: &parsed)
        #expect(parsed.codex?.quota?.windows.first?.usedPercent == 8)
        #expect(parsed.events.isEmpty)
        var newer = limits
        newer["primary"] = ["used_percent": 9, "window_minutes": 10080]
        CodexParser.parse(try line("event_msg", ["type": "token_count", "rate_limits": newer], at: now.addingTimeInterval(10)), into: &parsed)
        CodexParser.parse(try line("event_msg", ["type": "token_count", "rate_limits": limits]), into: &parsed)
        newer["limit_id"] = "codex_review"
        CodexParser.parse(try line("event_msg", ["type": "token_count", "rate_limits": newer], at: now.addingTimeInterval(20)), into: &parsed)
        #expect(parsed.codex?.quota?.windows.first?.usedPercent == 9)
    }

    @Test func testCodexCachedInputAndReasoningAreSubsets() throws {
        var p = FileParse(modified: now, size: 0)
        let meta = try line("session_meta", ["id": "test-session", "model_provider": "openai", "cwd": "/test"])
        let context = try line("turn_context", ["model": "gpt-6.1-sol"])
        CodexParser.parse(meta + context, into: &p)
        let record = try line("token_usage_record", ["response_id": "response-a", "usage": [
            "input_tokens": 100, "cached_input_tokens": 60, "cache_write_input_tokens": 10,
            "output_tokens": 30, "reasoning_output_tokens": 20]])
        CodexParser.parse(record, into: &p)
        let e = try #require(p.events.first?.event)
        #expect(e.input == 30)
        #expect(e.total == 130)
        #expect(e.thinking == 20)
        #expect(e.output == 30)
        #expect(e.model == "gpt-6.1-sol")
        #expect(p.events.first?.key == "cx|response-a")
        CodexParser.parse(record, into: &p)
        #expect(Set(p.events.map(\.key)).count == 1, "Replayed responses must have the same deduplication key")
    }

    @Test func testMalformedTokenSubsetsCannotInflateTotals() throws {
        var p = FileParse(modified: now, size: 0)
        CodexParser.parse(try line("token_usage_record", ["session_id": "s", "response_id": "r", "usage": [
            "input_tokens": 100, "cached_input_tokens": 200, "cache_write_input_tokens": 50,
            "output_tokens": 10, "reasoning_output_tokens": 30]]), into: &p)
        let e = try #require(p.events.first?.event)
        #expect(e.total == 110)
        #expect(e.cacheRead == 100)
        #expect(e.cacheWrite == 0)
        #expect(e.thinking == 10)
    }

    @Test func testCSVIncludesMoreThanThreeThousandAndRespectsHalfOpenRange() {
        var rows = (0..<3005).map { event(at: now.addingTimeInterval(Double($0))) }
        rows.append(event(vendor: .anthropic))
        rows.append(event(at: now.addingTimeInterval(4000)))
        rows.sort { $0.date < $1.date }
        let csv = UsageStore.requestCSV(events: rows, costs: Array(repeating: .complete(1), count: rows.count),
                                       interval: DateInterval(start: now, duration: 4000), vendor: .openai, currency: .usd)
        #expect(csv.split(separator: "\n").count == 3006)
        #expect(!(csv.contains("Claude")))
    }

    @Test func testHiddenUsageDoesNotPolluteContextPercentiles() {
        var hidden = event(input: 1_000_000)
        hidden.kind = .compactionEstimate
        let rows = [event(), hidden]
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        let snapshot = UsageStore.build(events: rows, costs: [.complete(1), .complete(1)], savings: [0, 0], metas: [:], range: .all,
                                        vendor: .openai, now: now.addingTimeInterval(60), modelOrder: [:], book: book)
        #expect(snapshot.p95Prompt == 180)
        #expect(snapshot.contextBins.reduce(0) { $0 + $1.count } == 1)
        #expect(snapshot.totals.total == rows.reduce(0) { $0 + $1.total })
    }

    @Test @MainActor func liveHaloAnimatesOnlyWhileVisibleInForeground() throws {
        let view = HaloView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let halo = try #require(view.layer?.sublayers?.first as? CAShapeLayer)
        view.setBreathing(visible: true, foreground: true)
        let animation = try #require(halo.animation(forKey: "breathe") as? CAAnimationGroup)
        #expect(animation.autoreverses && animation.duration == 3)
        let tracks = try #require(animation.animations as? [CABasicAnimation])
        #expect(tracks.compactMap(\.keyPath) == ["fillColor", "strokeColor"])
        for track in tracks {
            #expect(track.duration == animation.duration)
            let alpha: CGFloat = track.keyPath == "fillColor" ? 1 : 0.3
            #expect((track.fromValue as! CGColor).alpha == alpha && (track.toValue as! CGColor).alpha == alpha)
        }
        view.setBreathing(visible: true, foreground: false)
        #expect(halo.animationKeys()?.isEmpty != false)
        view.setBreathing(visible: true, foreground: true)
        view.setBreathing(visible: false, foreground: true)
        #expect(halo.animationKeys()?.isEmpty != false)
    }

    @Test @MainActor func classicDotHasAUniformCoreAndTranslucentRingAtBothScales() throws {
        let view = HaloView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        view.layout()
        let layer = try #require(view.layer)
        let dot = try #require(layer.sublayers?.first as? CAShapeLayer)
        #expect(dot.path?.boundingBox == CGRect(x: 1.5, y: 1.5, width: 7, height: 7))
        #expect(dot.lineWidth == 3 && dot.shadowOpacity == 0)
        #expect(dot.fillColor == NSColor(srgbRed: 12/255, green: 163/255, blue: 12/255, alpha: 1).cgColor)
        #expect(dot.strokeColor?.alpha == 0.3)
        for scale in [1, 2] {
            let side = 10 * scale
            let bitmap = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            bitmap.scaleBy(x: CGFloat(scale), y: CGFloat(scale)); layer.render(in: bitmap)
            let bytes = try #require(bitmap.data?.assumingMemoryBound(to: UInt8.self))
            func pixel(_ x: Int, _ y: Int) -> [UInt8] {
                let start = 4 * (y * side + x)
                return Array(UnsafeBufferPointer(start: bytes + start, count: 4))
            }
            let center = pixel(side / 2, side / 2)
            #expect(center[3] == 255 && center[1] > center[0] && center[1] > center[2])
            for y in 0..<side { for x in 0..<side {
                let distance = hypot(Double(x) + 0.5 - Double(side)/2, Double(y) + 0.5 - Double(side)/2)
                if distance < 2.2 * Double(scale) {
                    // Core Graphics can round the translucent same-color stroke by one byte.
                    #expect(zip(pixel(x, y), center).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
                }
            } }
            let rim = pixel(0, side / 2)
            #expect(rim[3] > 50 && rim[3] < 95)
            #expect(pixel(0, 0)[3] == 0 && pixel(side - 1, side - 1)[3] == 0)
        }
    }

    @Test @MainActor func liveIndicatorExpiresAtTwoMinutes() {
        let last = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(StatusDot.isLive(last, at: last))
        #expect(StatusDot.isLive(last, at: last.addingTimeInterval(119.9)))
        #expect(!StatusDot.isLive(last, at: last.addingTimeInterval(120)))
        #expect(!StatusDot.isLive(last, at: last.addingTimeInterval(-1)))
        #expect(!StatusDot.isLive(nil, at: last))
    }

    @Test func testVendorFilteringIsConsistentForTotalsAndLivePulse() {
        let rows = [event(), event(vendor: .anthropic)]
        let book = PriceBook(rules: [], usdToCny: 7, display: .usd)
        let snap = UsageStore.build(events: rows, costs: [.complete(1), .complete(3)], savings: [0, 0], metas: [:], range: .today,
                                    vendor: .openai, now: now.addingTimeInterval(1), modelOrder: [:], book: book, light: true)
        let pulse = UsageStore.pulse(events: rows, costs: [.complete(1), .complete(3)], savings: [0, 0], vendor: .openai, now: now.addingTimeInterval(1))
        #expect(snap.totals.total == 200)
        #expect(snap.totals.cost == 1)
        #expect(pulse.requestsLastHour == 1)
        #expect(pulse.tokensLast15 == 200)
    }

    @Test func liveStripCountsOnlyActualRequestsAndIgnoresFutureEvents() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        var recent = event(at: now.addingTimeInterval(-80))
        recent.recordID = "last-real"
        var background = event(at: now.addingTimeInterval(-5))
        background.kind = .background
        let rows = [recent, background, event(at: now.addingTimeInterval(3600))]
        let pulse = UsageStore.pulse(events: rows, costs: [.complete(1), .complete(1), .complete(1)], savings: [0, 0, 0], vendor: .openai, now: now)
        #expect(pulse.last?.id == "last-real")
        #expect(pulse.requestsLastHour == 1)
        #expect(pulse.tokensLast15 == recent.total + background.total)
        let later = UsageStore.pulse(events: [recent, background], costs: [.complete(1), .complete(1)], savings: [0, 0], vendor: nil,
                                    now: now.addingTimeInterval(7200))
        #expect(later.last?.id == "last-real" && later.requestsLastHour == 0)
    }

    @Test func testSearchCurrencyDoesNotFollowCustomTokenCurrency() throws {
        let rule = PriceRule(pattern: "custom", vendor: .anthropic, currency: .cny, input: 0, output: 0, cacheRead: 0)
        let book = PriceBook(rules: [rule], usdToCny: 7, display: .cny)
        var e = event(vendor: .anthropic)
        e.model = "custom"
        e.searches = 100
        #expect(abs(try #require(book.cost(e)) - 7) < 0.000001)
        #expect(abs(try #require(book.breakdown(e)).reduce(0) { $0 + $1.amount } - 7) < 0.000001)
    }

    @Test func testLongContextPriceBoundaryAndBreakdown() throws {
        let book = PriceBook(rules: Pricing.defaults, usdToCny: 7, display: .usd)
        var e = event(input: 272_000, output: 100, cacheRead: 0)
        #expect(abs(try #require(book.cost(e)) - 0.545) < 0.000001)
        e = event(input: 272_001, output: 100, cacheRead: 0)
        #expect(abs(try #require(book.cost(e)) - 1.089504) < 0.000001)
        #expect(abs(try #require(book.breakdown(e)).reduce(0) { $0 + $1.amount } - book.cost(e)!) < 0.000001)
    }

    @Test func testNewPriceMigrationPreservesCustomRulesAndLongCacheWrites() throws {
        var custom = Pricing.terra61
        custom.input = 42
        #expect(Pricing.migrate([custom]).filter { $0.pattern == custom.pattern }.count == 1)
        #expect(Pricing.migrate([custom]).first?.input == 42)
        #expect(Pricing.migrate([]).contains { $0.pattern == custom.pattern })
        let book = PriceBook(rules: [Pricing.terra61], usdToCny: 7, display: .usd)
        var e = event(input: 0, output: 0, cacheRead: 0)
        e.openAIWrites = CacheWriteRetention(total: 300_000, thirtyMinutes: 300_000)
        e.model = custom.pattern
        #expect(abs(try #require(book.cost(e)) - 0.75) < 0.000001)
        #expect(abs(try #require(book.breakdown(e)).reduce(0) { $0 + $1.amount } - 0.75) < 0.000001)
    }

    @Test @MainActor func testHomePreferenceDefaultsToChatGPTAndPersistsChoice() throws {
        let name = "TokenLensTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.homeProvider == .chatgpt)
        settings.homeProvider = .claude
        #expect(AppSettings(defaults: defaults).homeProvider == .claude)
    }
}
