import SwiftUI
import Testing
@testable import TokenLens

struct PageMotionTests {
    @Test @MainActor func dashboardBackdropAlsoReachesALateAttachedTitlebar() {
        _ = NSApplication.shared
        let attachment = WindowAccessor.Attachment()
        #expect(attachment.window == nil)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 400),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = false
        window.contentView?.addSubview(attachment)
        #expect(window.titlebarAppearsTransparent && window.titlebarSeparatorStyle == .none)
        #expect(!window.isOpaque && window.backgroundColor.alphaComponent == 0)
    }

    @Test func rangeKeyboardNavigationStopsAtTheTwoEdges() {
        let ranges = TimeRange.allCases
        #expect(ranges.first?.neighbor(.left) == nil)
        #expect(ranges.last?.neighbor(.right) == nil)
        for (left, right) in zip(ranges, ranges.dropFirst()) {
            #expect(left.neighbor(.right) == right)
            #expect(right.neighbor(.left) == left)
            #expect(left.neighbor(.up) == nil)
        }
    }

    @Test func elapsedTimeShowsEveryBoostSecondWithoutRoundingUp() {
        #expect(LiveStrip.ago(-0.5, precise: true) == "0 秒前")
        #expect(LiveStrip.ago(9.8, precise: true) == "9 秒前")
        #expect(LiveStrip.ago(59.99, precise: true) == "59 秒前")
        #expect(LiveStrip.ago(60, precise: true) == "1分00秒前")
        #expect(LiveStrip.ago(123, precise: true) == "2分03秒前")
        #expect(LiveStrip.ago(3599, precise: true) == "59分59秒前")
        #expect(LiveStrip.ago(3600, precise: true) == "1 小时前")
        #expect(LiveStrip.ago(123) == "2 分钟前")
        #expect(LiveStrip.ago(.infinity, precise: true) == "—")
    }

    @MainActor @Test func navigationCentersIntrinsicPlaceholdersAndPreservesPageAlignment() throws {
        for size in [CGSize(width: 752, height: 560), CGSize(width: 1104, height: 720)] {
            // GeometryReader proposes the full split-view detail and anchors a smaller child at the top left.
            // Use a solid marker because ImageRenderer does not draw AppKit's progress indicator.
            let renderer = ImageRenderer(content: GeometryReader { _ in
                NavigationSurface(selection: Page.requests, fillsViewport: true) {
                    Color.white.frame(width: 12, height: 12)
                }
            })
            renderer.proposedSize = ProposedViewSize(size)
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            #expect(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.alphaComponent == 1)
            #expect(bitmap.colorAt(x: 4, y: 4)?.alphaComponent == 0)

            let rows = ImageRenderer(content: GeometryReader { _ in
                NavigationSurface(selection: Page.requests, fillsViewport: true) {
                    // A native table with a wide intrinsic minimum must keep its first column visible.
                    Color.white.frame(width: 12, height: 12)
                        .frame(width: 1400, height: 850, alignment: .topLeading)
                }
            })
            rows.proposedSize = ProposedViewSize(size)
            let rowBitmap = NSBitmapImageRep(cgImage: try #require(rows.cgImage))
            #expect(rowBitmap.colorAt(x: 4, y: 4)?.alphaComponent == 1)
            #expect(rowBitmap.colorAt(x: rowBitmap.pixelsWide / 2, y: rowBitmap.pixelsHigh / 2)?.alphaComponent == 0)
        }
    }

    @MainActor @Test func requestAndSessionSearchStayInsideTheirSplitColumnAfterNavigation() throws {
        _ = NSApplication.shared
        let suite = "local.tokenlens.tests.navigation." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: prefs)
        let store = UsageStore(settings: settings, demo: true)
        let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
        split.isVertical = true
        split.dividerStyle = .thin
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: 196, height: 640))
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(host)
        split.setPosition(196, ofDividerAt: 0)
        split.layoutSubtreeIfNeeded()
        let position = RequestTable.ScrollPosition()

        func search(in view: NSView) -> NSSearchField? {
            if let field = view as? NSSearchField, !field.isHiddenOrHasHiddenAncestor { return field }
            return view.subviews.lazy.compactMap { search(in: $0) }.first
        }
        // Exercise the actual page bodies in one remounted native detail column.
        // An app shell attaches window delegates and scene commands to the test process.
        for page in [Page.requests, .sessions, .requests] {
            let content: AnyView
            if page == .requests {
                content = AnyView(RequestsPage(query: .constant(.init()), result: .constant(.init()),
                    pendingRequest: .constant(nil), browser: .constant(.init()), scrollPosition: position))
            } else {
                content = AnyView(SessionsPage(filter: .constant(.init()), browser: SessionBrowserState()))
            }
            host.rootView = AnyView(content.environment(store).environment(settings))
            host.layoutSubtreeIfNeeded()
            let field = try #require(search(in: host))
            let prompt = page == .requests ? "搜索模型、项目或会话" : "搜索会话、项目、分支或模型"
            #expect(field.placeholderString == prompt)
            let bounds = field.convert(field.bounds, to: split)
            #expect(!bounds.isEmpty && host.frame.contains(bounds))
            #expect(bounds.minX >= 176 && bounds.maxX < split.bounds.maxX)
        }
    }

    @MainActor @Test func pageEntranceHasVisibleTravelAndAnInstantFallback() {
        let size = CGSize(width: 752, height: 560)
        var active = PageEntranceOffset(remaining: 1, enabled: true)
        #expect(active.effectValue(size: size).m31 == 26)
        active.animatableData = 0.5
        #expect(active.effectValue(size: size).m31 == 13)
        #expect(PageEntranceOffset(remaining: 0.5, enabled: false).effectValue(size: size).isIdentity)
        active.animatableData = 0
        #expect(active.effectValue(size: size).isIdentity)
    }

    @Test func animationAwaitsTheLedgerAndNeverReplaysTheSameVisit() {
        let presentation = NavigationPresentation()
        let first = MotionVisit(sequence: 1, animated: true, changedAt: 1)
        let second = MotionVisit(sequence: 2, animated: true, changedAt: 2)
        #expect(presentation.entrance(for: .initial, ready: true, enabled: true) == nil)
        #expect(presentation.entrance(for: first, ready: false, enabled: true) == nil)
        #expect(presentation.entrance(for: second, ready: false, enabled: true) == nil)
        #expect(presentation.entrance(for: second, ready: true, enabled: true) == 2)
        #expect(presentation.entrance(for: second, ready: false, enabled: true) == nil)
        #expect(presentation.entrance(for: second, ready: true, enabled: true) == nil)
    }

    @MainActor @Test func returningAfterTheInputBurstCommitsImmediatelyWithoutReplayingMotion() throws {
        let name = "local.tokenlens.tests.page-reversal." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let navigation = PageNavigation(defaults: defaults)
        navigation.select(.requests, at: 1)
        #expect(navigation.displayed == .requests && navigation.visit.animated)
        navigation.select(.overview, at: 1.220)
        #expect(navigation.displayed == .overview && !navigation.visit.animated)
        navigation.select(.requests, at: 1.440)
        #expect(navigation.displayed == .requests && !navigation.visit.animated)
        for n in 1...6 {
            let target: Page = n.isMultiple(of: 2) ? .requests : .overview
            navigation.select(target, at: 1.44 + Double(n) * 0.06)
            #expect(navigation.selected == target && navigation.displayed == target && !navigation.visit.animated)
        }
    }

    @Test func interruptedPageMotionStaysAtRestUntilTheNextVisit() {
        let presentation = NavigationPresentation()
        let active = MotionVisit(sequence: 1, animated: true, changedAt: 1)
        let next = MotionVisit(sequence: 2, animated: true, changedAt: 2)
        #expect(presentation.entrance(for: active, ready: true, enabled: true) == 1)
        #expect(presentation.entrance(for: active, ready: true, enabled: false) == nil)
        #expect(presentation.entrance(for: active, ready: true, enabled: true) == nil)
        #expect(presentation.entrance(for: next, ready: true, enabled: true) == 2)
        let stopped = MotionVisit(sequence: 2, animated: false, changedAt: 2.05)
        #expect(presentation.entrance(for: stopped, ready: true, enabled: true) == nil)
    }

    @Test func burstDoesNotStartOverlappingEntrancesAndDeliberateNewDestinationStillAnimates() {
        let cadence = MotionCadence<Page>()
        #expect(!cadence.observe(.overview, at: 1, distinctRoutes: true).animated)
        #expect(cadence.observe(.requests, at: 2, distinctRoutes: true).animated)
        #expect(!cadence.observe(.models, at: 2.15, distinctRoutes: true).animated)
        #expect(!cadence.observe(.requests, at: 2.30, distinctRoutes: true).animated)
        #expect(!cadence.observe(.models, at: 2.48, distinctRoutes: true).animated)
        #expect(!cadence.observe(.overview, at: 2.60, distinctRoutes: true).animated)
        #expect(cadence.observe(.trends, at: 2.90, distinctRoutes: true).animated)
    }

    @Test func rapidReversalsStayQuietUntilAFullIntervalAfterTheLastChange() {
        let gate = MotionCadence<Page>()
        #expect(gate.observe(.overview, at: 0) == .initial)
        let first = gate.observe(.requests, at: 1)
        #expect(first.animated && first.sequence == 1)
        #expect(!gate.observe(.overview, at: 1.10).animated)
        let reversed = gate.observe(.requests, at: 1.50)
        #expect(!reversed.animated && reversed.sequence == 3)
        #expect(gate.observe(.requests, at: 1.90) == reversed)
        #expect(!gate.observe(.overview, at: 2.149).animated)
        let boundary = 2.149 + MotionVisit.quietPeriod
        #expect(gate.observe(.requests, at: boundary).animated)
    }

    @Test func eachControlOwnsItsCooldownAndQuietVisitsNeverReplayOnRefresh() {
        let first = MotionCadence(initial: false), other = MotionCadence(initial: false)
        let opened = first.observe(true, at: 20)
        #expect(opened.animated && opened.changedAt == 20)
        let returned = first.observe(false, at: 20.1)
        #expect(!returned.animated && returned.changedAt == 20.1)
        #expect(first.observe(false, at: 900) == returned)
        #expect(other.observe(true, at: 20.12).animated)
        let optional = MotionCadence<String?>(initial: nil)
        #expect(optional.observe(nil, at: 5) == .initial)
        #expect(optional.observe("one", at: 5.1).animated)
        #expect(!optional.observe(nil, at: 5.2).animated)
        #expect(optional.observe(nil, at: 6).sequence == 2)
    }

    @Test func boostCountsFromVisibleValueThroughInterruptionsAndCorrections() {
        let initial = 1_203_488_923.0
        let idle = Motion.CountCurve(from: initial, to: initial)
        #expect(idle.duration == 0 && idle.value(time: 0) == initial)
        let first = Motion.CountCurve(from: initial, to: initial + 10_000)
        let visible = first.value(time: 0.21)
        #expect(visible > initial && visible < initial + 10_000)
        let next = Motion.CountCurve(from: visible, to: initial + 23_362)
        #expect(next.value(time: 0) == visible)
        #expect(next.value(time: next.duration) == initial + 23_362)
        let adjustment = Motion.CountCurve(from: next.value(time: 0.18), to: 0.01)
        let samples = (0...100).map { adjustment.value(time: adjustment.duration * (Double($0) / 100)) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(samples.last == 0.01)
    }

    @Test func boostStartsFastAndEachSuccessiveTimeSliceAddsLess() {
        let curve = Motion.CountCurve(from: 0, to: 1_000_000)
        let small = Motion.CountCurve(from: 0, to: 100)
        #expect(curve.duration > small.duration)
        #expect(curve.duration < 1)
        #expect(Motion.CountCurve(from: 0, to: 1e15).duration <= 1.15)
        #expect(Motion.CountCurve(from: 100, to: 0).duration == small.duration)
        #expect(Motion.CountCurve(from: 1_000_000, to: 1_000_100).duration == small.duration)
        let values = (0...20).map { curve.value(time: curve.duration * (Double($0) / 20)) }
        let increments = zip(values, values.dropFirst()).map { $1 - $0 }
        #expect(zip(increments, increments.dropFirst()).allSatisfy { $0 > $1 && $1 > 0 })
        #expect((740_000...760_000).contains(values[5]))
        #expect((945_000...955_000).contains(values[10]))
        #expect(values.last == 1_000_000)
        for hz in [60, 120, 144] {
            let step = 1 / Double(hz)
            #expect(abs(curve.value(time: Double(hz / 2) * step) - curve.value(time: 0.5)) < 0.001)
        }
    }

    @Test func weeklyBoostCountsEveryVisibleSmallStepInEitherDirection() throws {
        let down = Motion.QuotaCount(from: 89.94, to: 89.90, fractionDigits: 2).steps
        let up = Motion.QuotaCount(from: 89.90, to: 89.94, fractionDigits: 2).steps
        #expect(down.map(\.value) == [89.93, 89.92, 89.91, 89.90])
        #expect(up.map(\.value) == [89.91, 89.92, 89.93, 89.94])
        #expect(down.map(\.after) == up.map(\.after))
        let times = [0.0] + down.map(\.after)
        let delays = zip(times, times.dropFirst()).map { $1 - $0 }
        #expect(zip(delays, delays.dropFirst()).allSatisfy { $0 < $1 })
        #expect(try #require(down.last).after >= 0.5)
        let one = Motion.QuotaCount(from: 89.91, to: 89.90, fractionDigits: 2).steps
        #expect(one == [.init(after: 0.18, value: 89.90)])
        #expect(Motion.QuotaCount(from: 10.1, to: 9.9, fractionDigits: 1).steps.map(\.value) == [10, 9.9])
        #expect(Motion.QuotaCount(from: 11, to: 9, fractionDigits: 0).steps.map(\.value) == [10, 9])
    }

    @Test func weeklyBoostRetargetsWithoutReplayAndStaysIdleAfterSettlement() throws {
        let initial = Motion.QuotaCount(from: 90, to: 89.92, fractionDigits: 2).steps
        let visible = try #require(initial.prefix(3).last).value
        let correction = Motion.QuotaCount(from: visible, to: 90.01, fractionDigits: 2).steps
        #expect(visible == 89.97 && correction.map(\.value) == [89.98, 89.99, 90, 90.01])
        #expect(Motion.QuotaCount(from: 90.0101, to: 90.011, fractionDigits: 2).steps.isEmpty)
        let large = Motion.QuotaCount(from: 0.01, to: 100, fractionDigits: 2).steps
        #expect(large.count == 24)
        #expect(large.last == .init(after: 1.15, value: 100))
        #expect(zip(large, large.dropFirst()).allSatisfy { $0.value < $1.value && $0.after < $1.after })
    }

    @Test func stopWhenRoundingAlreadyShowsTheFinalReading() throws {
        let curve = Motion.CountCurve(from: 100, to: 102)
        let format: (Double) -> String = { String(Int($0.rounded())) }
        let first = try #require(curve.frame(at: 0, finalText: "102", format: format))
        #expect(first == Motion.CountSample(value: 100, label: "100"))
        let halfway = curve.duration / 2
        #expect(curve.value(time: halfway) < 102)
        #expect(curve.frame(at: halfway, finalText: "102", format: format) == nil)
        #expect(curve.frame(at: curve.duration, finalText: "102", format: format) == nil)
    }

    @Test func amountFramesUseOnlyTheRealIntervalAndHonorPricingCoverage() throws {
        let amount = PricedAmount(value: 20.29, pricedRecords: 1, unpriced: 1)
        let format: (Double) -> String = { Fmt.coveredMoney(amount, value: $0, currency: .usd) }
        for (from, to) in [(10.01, 20.29), (20.29, 10.01)] {
            let curve = Motion.CountCurve(from: from, to: to)
            for step in 0...100 {
                let time = curve.duration * Double(step) / 100
                let sample = curve.value(time: time)
                #expect((10.01...20.29).contains(sample))
                if let frame = curve.frame(at: time, finalText: format(to), format: format) {
                    #expect(frame.value == sample && frame.label == format(sample))
                } else {
                    #expect(format(sample) == format(to))
                }
            }
            #expect(curve.value(time: -1) == from && curve.value(time: curve.duration + 1) == to)
        }
        let unknown = PricedAmount(unpriced: 1)
        let unpriced = Motion.CountCurve(from: 1, to: 2).frame(at: 0, finalText: "未定价") {
            Fmt.coveredMoney(unknown, value: $0, currency: .usd)
        }
        #expect(unpriced == nil)
    }

    @MainActor @Test func liveDigitsPreferTheCurrentDisplaysPeakRefreshRate() {
        for hz in [48, 60, 75, 90, 120, 144, 165, 240] {
            let range = CountDisplayLink.range(maximum: hz)
            #expect(range.maximum == Float(hz))
            #expect(range.preferred == Float(hz))
            #expect(range.minimum <= range.maximum)
        }
        #expect(CountDisplayLink.range(maximum: 0) == .default)
    }

    @Test func boostWaveCoversTheFarthestCorner() {
        let size = CGSize(width: 960, height: 620)
        let origin = CGPoint(x: 751, y: 78)
        let radius = BoostWave.radius(from: origin, in: size)
        let centered = BoostWave.radius(from: CGPoint(x: 480, y: 310), in: size)
        #expect(abs(radius * radius - CGFloat(751 * 751 + 542 * 542)) < 0.0001)
        #expect(abs(centered * centered - CGFloat(480 * 480 + 310 * 310)) < 0.0001)
    }


}
