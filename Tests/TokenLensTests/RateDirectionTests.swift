import SwiftUI
import Testing
@testable import TokenLens

struct RateDirectionTests {
    private func trend(_ bins: [Int]) -> Pulse.RateDirection {
        var pulse = Pulse()
        pulse.perMinute = bins
        return pulse.rateDirection
    }

    @Test @MainActor func directionalPassTravelsOneArrowPitchWithAShortRebound() {
        for direction in [Pulse.RateDirection.rising, .falling, .steady] {
            let timeline = KeyframeTimeline(initialValue: CGFloat.zero) { RateDirectionMark.bounce(for: direction) }
            #expect(timeline.value(progress: 0) == 0)
            #expect(RateDirectionMark.pitch >= 16)
            #expect(timeline.value(time: 0.24) >= RateDirectionMark.pitch + 2.4)
            #expect(timeline.value(time: timeline.duration + 0.001) == RateDirectionMark.pitch)
            #expect(timeline.duration <= 0.51)
        }
    }

    @Test @MainActor func travelingArrowsStayClippedAndMeetAtTheOriginalBaseline() throws {
        // Transparent padding reveals any glyph escaping its 14 × 18 pt slot.
        func pixels(_ direction: Pulse.RateDirection, _ travel: CGFloat, offset: CGFloat = 0) throws -> Set<Int> {
            let renderer = ImageRenderer(content: RateDirectionMark(sample: RateArrowSample(direction: direction, rate: 100))
                .glyphs(at: travel)
                .offset(x: direction == .steady ? offset : 0, y: direction == .steady ? 0 : offset)
                .padding(8))
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            #expect(bitmap.pixelsWide == 60 && bitmap.pixelsHigh == 68)
            var ink: Set<Int> = []
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                    #expect((16..<44).contains(x) && (16..<52).contains(y))
                    ink.insert(y * bitmap.pixelsWide + x)
                }
            }
            return ink
        }

        for direction in [Pulse.RateDirection.rising, .falling, .steady] {
            let pitch = RateDirectionMark.pitch
            let start = try pixels(direction, 0)
            let middle = try pixels(direction, pitch / 2)
            #expect(!start.isEmpty)
            let expected = try pixels(direction, 0, offset: direction == .rising ? -2 : 2)
            #expect(try pixels(direction, 2) == expected)
            #expect(try pixels(direction, pitch) == start)
            if direction == .steady {
                #expect(middle.contains { $0 % 60 < 22 })
                #expect(middle.contains { $0 % 60 >= 38 })
                #expect(!middle.contains { (28...31).contains($0 % 60) })
            } else {
                #expect(middle.contains { $0 / 60 < 22 })
                #expect(middle.contains { $0 / 60 >= 46 })
                #expect(!middle.contains { (32...35).contains($0 / 60) })
            }
            #expect(try !pixels(direction, pitch + 2.5).isEmpty)
        }
    }

    @Test func arrowReplaysOnMeaningfulMovesAndStaysQuietBetweenReadings() {
        var cue = RateArrowCue()
        var old = RateArrowSample(direction: .rising, rate: 100)
        func change(_ rate: Int, _ direction: Pulse.RateDirection, _ time: Double, animated: Bool = true) -> UInt {
            let next = RateArrowSample(direction: direction, rate: rate)
            cue.update(from: old, to: next, at: time, animated: animated)
            old = next
            return cue.sequence
        }
        #expect(change(100, .rising, 0) == 0)
        #expect(change(103, .rising, 1) == 0)
        #expect(change(106, .rising, 2) == 1)
        #expect(change(115, .rising, 2.1) == 1)
        #expect(change(115, .rising, 3) == 1)
        #expect(change(100, .rising, 4) == 1)
        #expect(change(99, .falling, 5) == 2)
        #expect(change(90, .falling, 6) == 3)
        #expect(change(60, .falling, 7, animated: false) == 3)
        #expect(change(59, .falling, 8) == 3)
        #expect(change(20, .steady, 9) == 4)
        #expect(change(29, .steady, 10) == 5)
        #expect(change(29, .steady, 11) == 5)
        #expect(change(19, .steady, 12) == 6)
    }

    @Test func entryAndPreviewShareTheSampleCooldownAndRapidReversalsSettle() {
        let steady = RateArrowSample(direction: .steady, rate: 500)
        let up = RateArrowSample(direction: .rising, rate: 505)
        var cue = RateArrowCue()
        cue.present(steady, at: 0)
        #expect(cue.sequence == 1 && cue.playing == .steady)
        cue.present(steady, at: 0.2)
        #expect(cue.sequence == 1)
        cue.update(from: steady, to: up, at: 0.3, animated: true)
        #expect(cue.sequence == 1 && cue.playing == nil)
        cue.present(up, at: 1)
        #expect(cue.sequence == 2 && cue.playing == .rising)
        cue.update(from: up, to: steady, at: 2, animated: false)
        #expect(cue.sequence == 2 && cue.playing == nil)
    }

    @Test func confirmsSuccessiveChangesOfTheRollingRate() {
        let rising = Array(1...21)
        #expect(trend(rising) == .rising)
        #expect(trend(Array(rising.reversed())) == .falling)
        #expect(trend(Array(repeating: 1_000, count: 39) + rising) == .rising)
        #expect(trend(Array(repeating: 0, count: 60)) == .steady)
    }

    @Test func doesNotDeclareATrendForNoiseOrASingleBurst() {
        #expect(trend((1...60).map { 1000 + $0 }) == .steady)
        #expect(trend((0..<60).map { $0.isMultiple(of: 2) ? 100 : 103 }) == .steady)
        for minute in 0..<21 {
            var burst = Array(repeating: 0, count: 21)
            burst[minute] = 1_000_000
            #expect(trend(burst) == .steady)
        }
        #expect(trend([]) == .steady)
    }
}
