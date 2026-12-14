import Testing
@testable import TokenLens

struct RateDirectionTests {
    private func trend(_ bins: [Int]) -> Pulse.RateDirection {
        var pulse = Pulse()
        pulse.perMinute = bins
        return pulse.rateDirection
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
