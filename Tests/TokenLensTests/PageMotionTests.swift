import SwiftUI
import Testing
@testable import TokenLens

struct PageMotionTests {
    @Test func pageEntranceEndsAtRestAndCollapsesWhenInterrupted() {
        let timeline = KeyframeTimeline(initialValue: CGFloat.zero) {
            Motion.pageFrames(from: 0, enabled: true)
        }
        let samples = (0...20).map { timeline.value(progress: Double($0) / 20) }
        #expect(timeline.duration == 0.20)
        #expect(samples[1] > 0 && samples.last == 0)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
        for (enabled, position) in [(false, CGFloat.zero), (true, samples[5])] {
            let idle = KeyframeTimeline(initialValue: position) {
                Motion.pageFrames(from: position, enabled: enabled)
            }
            #expect(idle.duration == 0)
            #expect(idle.value(time: 0) == 0)
        }
    }

    @Test func boostCountsFromVisibleValueThroughInterruptionsAndCorrections() {
        func track(from start: Double, to end: Double) -> KeyframeTimeline<Double> {
            KeyframeTimeline(initialValue: start) { Motion.countFrames(from: start, to: end) }
        }
        let initial = 1_203_488_923.0
        let idle = track(from: initial, to: initial)
        #expect(idle.duration == 0 && idle.value(time: 0) == initial)
        let first = track(from: initial, to: initial + 10_000)
        let visible = first.value(time: 0.21)
        #expect(visible > initial && visible < initial + 10_000)
        let next = track(from: visible, to: initial + 23_362)
        #expect(next.duration == 0.65 && next.value(time: 0) == visible)
        #expect(next.value(time: 0.65) == initial + 23_362)
        let adjustment = track(from: next.value(time: 0.40), to: 0.01)
        let samples = (0...65).map { adjustment.value(time: Double($0) / 100) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(samples.last == 0.01)
    }

    @Test func coordinateSensitiveDestinationsStayFixed() {
        let fixed: Set<Page> = [.requests, .models, .projects, .sessions, .flow]
        #expect(Set(Page.allCases.filter { $0.entranceOffset == 0 }) == fixed)
    }
}
