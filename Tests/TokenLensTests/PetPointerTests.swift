import AppKit
import Testing

@testable import TokenLens

@MainActor struct PetPointerTests {
    private let screen = CGRect(x: -1440, y: 64, width: 1440, height: 800)
    private let box = CGRect(x: -180, y: 88, width: 144, height: 203)

    @Test func aStationaryPointerSurvivesTheDebounceAndRearmsOnceMoved() {
        var dwell = PetPursuit()
        func ready(_ q: CGPoint, now: Double, after: Double) -> Bool {
            dwell.ready(q, now: now, after: after)
        }
        let q = CGPoint(x: -240, y: 194)
        #expect(!ready(q, now: 2, after: 5))
        #expect(!ready(q, now: 3, after: 5))
        #expect(ready(q, now: 5.01, after: 5))
        dwell.reset(at: q)
        #expect(!ready(q, now: 90, after: 6))
        #expect(!ready(CGPoint(x: q.x + 2, y: q.y), now: 92, after: 6))
        dwell.leave(at: CGPoint(x: q.x + 50, y: q.y))
        #expect(!ready(q, now: 93, after: 6))
        #expect(ready(q, now: 93.55, after: 6))
    }

    @Test func shortFlyByDoesNotFireUntilThePointerSettles() {
        let q = CGPoint(x: -240, y: 194)
        var dwell = PetPursuit()
        func ready(_ q: CGPoint, now: Double, after: Double) -> Bool {
            dwell.ready(q, now: now, after: after)
        }
        for n in 0..<12 {
            let position = CGPoint(x: q.x + Double(n) * 4, y: q.y)
            #expect(!ready(position, now: Double(n) * 0.15, after: 0))
        }
        dwell.leave()
        #expect(!ready(q, now: 2, after: 0))
        #expect(!ready(q, now: 2.35, after: 0))
        #expect(ready(q, now: 2.53, after: 0))
        dwell.reset(at: q)
        #expect(!ready(q, now: 12, after: 0))
    }

    @Test func canCatchBesideTheDockOnEitherSideWithoutCrossingDisplays() throws {
        for point in [
            CGPoint(x: -20, y: 125), CGPoint(x: -2, y: 65),
            CGPoint(x: -188, y: 79), CGPoint(x: -195, y: 251),
        ] {
            var jump = try #require(
                PetPounce.make(
                    now: 0, box: box, hand: point, screen: screen, scale: 158, speed: 1, tug: true))
            var cursor = point
            for frame in 0...125 {
                let t = Double(frame) / 60
                _ = jump.advance(t, pointer: cursor, pressed: false, permitted: true) { next in
                    cursor = next
                    return true
                }
                let origin = jump.location(at: t)
                let bounds = CGRect(origin: origin, size: box.size)
                try #require(screen.contains(bounds))
                try #require(screen.contains(cursor))
                try #require(hypot(cursor.x - point.x, cursor.y - point.y) <= 15)
            }
            #expect(jump.touched && jump.miss == nil)
            #expect(jump.location(at: PetPounce.span) == box.origin)
        }
    }

    @Test func anInteractiveHitNeverStealsAClickAndTheNeighbouringDisplayIsExcluded() {
        func eligible(_ p: CGPoint, _ bounds: CGRect) -> Bool {
            PetPounce.make(
                now: 0, box: box, hand: p, screen: screen, scale: 158, speed: 1,
                tug: false, hitArea: bounds) != nil
        }
        let hit = box.insetBy(dx: 10, dy: 15)
        #expect(!eligible(CGPoint(x: hit.minX + 1, y: hit.minY + 1), hit))
        #expect(eligible(CGPoint(x: box.minX + 2, y: hit.minY + 1), hit))
        #expect(!eligible(CGPoint(x: 4, y: hit.minY), hit))
        #expect(!eligible(CGPoint(x: -1000, y: 200), hit))
    }

    @Test func aRehearsalHasOneContactAndAlwaysReturnsHome() throws {
        for home in [box, CGRect(x: -1440, y: 661, width: 144, height: 203)] {
            var jump = try #require(PetPounce.preview(now: 0, box: home, screen: screen, scale: 158, speed: 1))
            #expect(jump.simulated && !home.contains(jump.hand))
            var contacts = 0
            for frame in 0...125 {
                let t = Double(frame) / 60
                let virtual = jump.expected
                if jump.advance(t, pointer: virtual, pressed: false, permitted: true, move: { _ in true }) {
                    contacts += 1
                }
            }
            #expect(contacts == 1 && jump.miss == nil && jump.applied != .zero)
            #expect(jump.location(at: PetPounce.span) == home.origin)
        }
    }

    @Test func desktopPounceWithoutTugNeverMovesTheSystemPointer() throws {
        let q = CGPoint(x: -240, y: 194)
        var jump = try #require(PetPounce.make(
            now: 0, box: box, hand: q, screen: screen, scale: 158, speed: 1, tug: false))
        var moves = 0
        for t in [0.3, 1.2, 1.4, 1.6] {
            _ = jump.advance(t, pointer: q, pressed: false, permitted: false) { _ in
                moves += 1
                return true
            }
        }
        #expect(!jump.simulated && jump.touched && jump.expected == q && moves == 0)
    }

    @Test func aRefusedNudgeImmediatelyReleasesAndNeverRetries() throws {
        let q = CGPoint(x: -240, y: 194)
        var jump = try #require(
            PetPounce.make(
                now: 0, box: box, hand: q, screen: screen, scale: 158, speed: 1, tug: true))
        var calls = 0
        for t in [1.20, 1.30, 1.41] {
            _ = jump.advance(t, pointer: q, pressed: false, permitted: true) { _ in
                calls += 1
                return false
            }
        }
        #expect(calls == 1 && jump.applied == .zero && jump.miss == 1.20)
        #expect(jump.location(at: 1.60) == box.origin)
    }

    @Test func missingTheCursorNeverTeleportsTheHandsOrFeet() throws {
        for instant in [0.15, 0.56, 0.72, 0.81, 1.17, 1.61] {
            var jump = try #require(
                PetPounce.make(
                    now: 0, box: box, hand: CGPoint(x: -280, y: 208), screen: screen, scale: 158, speed: 1,
                    tug: false))
            let location = jump.location(at: instant)
            jump.giveUp(instant)
            #expect(jump.poseTime(at: instant) == instant)
            #expect(jump.location(at: instant) == location)
            let next = jump.location(at: instant + 1.0 / 120)
            #expect(hypot(next.x - location.x, next.y - location.y) < 6)
            #expect(abs(jump.poseTime(at: instant + 1.0 / 120) - instant) < 0.02)
            #expect(jump.location(at: instant + PetPounce.recovery + 0.01) == box.origin)
        }
    }
}
