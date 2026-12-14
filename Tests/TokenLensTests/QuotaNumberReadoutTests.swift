import Foundation
import Testing
@testable import TokenLens

struct QuotaNumberReadoutTests {
    private func places(_ value: Double, estimated: Bool = true, validations: Int = 3,
                        workWeight: Double = 0.6, locale: String = "zh_CN") -> QuotaNumberPlaces {
        let estimate = estimated ? CodexQuotaEstimate(remaining: value, anchor: .distantPast, lastWork: .distantPast,
                                                      intervals: 5, requests: 1, validUntil: .distantFuture,
                                                      validationIntervals: validations, workWeight: workWeight) : nil
        return QuotaNumberPlaces(measured: value, estimate: estimate, locale: Locale(identifier: locale))
    }

    @Test func weakEvidenceKeepsTheOfficialReadingUntilOneFullPointOfWork() {
        let now = Date()
        var sample = CodexQuotaEstimate(remaining: 64.2, anchor: now, lastWork: now, intervals: 4,
                                        requests: 3, validUntil: now.addingTimeInterval(60))
        #expect(sample.displayable(against: 65, at: now) == nil)
        #expect(sample.displayable(against: 65.2, at: now) == sample)
        sample.validationIntervals = 3
        #expect(sample.displayable(against: 65, at: now) == sample)
        #expect(sample.displayable(against: 65, at: sample.validUntil) == nil)
    }

    private func changedPlaces(from old: QuotaNumberPlaces, to new: QuotaNumberPlaces) -> [Int] {
        (-1...2).filter { place in old.digit(at: place) != new.digit(at: place) }
    }

    @Test func roundingAndTimestampOnlyUpdatesLeaveAllVisibleDigitsAtRest() {
        let before = places(61.82)
        #expect(before == places(61.78))
        let after = places(61.72)
        #expect(changedPlaces(from: before, to: after) == [-1])
        #expect(after.displayedValue < before.displayedValue)
        #expect(after.label == "≈61.7%")
    }

    @Test func carriesUseDecimalPlaceIdentityAndFollowTheWholeReading() {
        let low = places(19.9), high = places(20)
        #expect(changedPlaces(from: low, to: high) == [-1, 0, 1])
        #expect(low.digit(at: 0) == "9" && high.digit(at: 0) == "0")
        #expect(high.displayedValue > low.displayedValue)
        #expect(changedPlaces(from: places(100), to: places(99.9)) == [-1, 0, 1, 2])
        #expect(changedPlaces(from: places(42, estimated: false), to: places(42)) == [-1])
    }

    @Test func digitsAndAnnouncementUseTheLocalizedDisplayedPrecision() {
        let measured = places(62, estimated: false)
        #expect(measured.tenth == nil && measured.label == "62%")
        let comma = places(9.75, locale: "de_DE")
        #expect(comma.label == "≈9,8%" && comma.separator == ",")
        #expect(comma.displayedValue == 9.8 && comma.digit(at: 0) == "9")
        let arabic = places(61.7, locale: "ar_EG")
        #expect(arabic.tenth?.wholeNumberValue == 7 && arabic.displayedValue == 61.7)
    }

    @Test func estimatesShowTenthsOnlyAfterValidationAndSupportFromWork() {
        #expect(places(61.74, validations: 2, workWeight: 1).label == "≈62%")
        #expect(places(61.74, validations: 6, workWeight: 0.59).label == "≈62%")
        #expect(places(61.74, validations: 3, workWeight: 0.6).label == "≈61.7%")
        #expect(places(61.74, validations: 1) == places(61.55, validations: 2))
        #expect(places(61.74, estimated: false).label == "61.7%")
    }
}
