import Foundation
import Testing
@testable import TokenLens

struct OnlinePricingTests {
    private let introduction = """
    # Pricing
    Prices per 1M tokens.
    Standard
    ### Standard pricing data

    """
    private let flat = """
    | Model | Output | Cached input | Input |
    | --- | --- | --- | --- |
    | gpt-test | $4.20 | $0.125 | $2.15 |
    | gpt-test-pro | $4.20 | - | $2.15 |
    | gpt-free-cache | $1.30 | $0.00 | $0.90 |
    """
    private let tiered = """
    | Model | Short context input | Short context output | Short context cached input | Short context 30m write | Short context 12h write | Long context input | Long context output | Long context cached input | Long context 30m write | Long context 12h write |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | gpt-new | $3 | $12 | $0.30 | $3.75 | $6 | $6 | $18 | $0.60 | $7.50 | $12 |
    | gpt-new-pro | $20 | $100 | - | - | - | $40 | $150 | - | - | - |
    | gpt-mixed | $3 | $12 | - | - | - | $6 | $18 | $0.00 | $8 | - |
    | gpt-old (<300K context length) | $2 | $10 | $0.20 | - | - | $4 | $15 | $0.40 | - | - |
    """
    private let footnote = "Short context: ≤300K input tokens. Long context: >300K input tokens."

    @Test func standardTablesAreBoundToTheirTierCurrencyUnitAndColumns() throws {
        let source = [introduction, tiered, "", flat, "Batch", "### Batch pricing data",
                      flat.replacingOccurrences(of: "$2.15", with: "$0.01"), footnote].joined(separator: "\n")
        let rules = try OnlinePricing.parse(source)
        #expect(rules.count == 7)
        let flatRule = try #require(rules.first { $0.pattern == "gpt-test" })
        #expect(flatRule.input == 2.15 && flatRule.cacheRead == 0.125 && flatRule.output == 4.20)
        let free = try #require(rules.first { $0.pattern == "gpt-free-cache" })
        #expect(free.cacheRead == 0 && free.cacheReadUnavailable == nil)
        let pro = try #require(rules.first { $0.pattern == "gpt-test-pro" })
        #expect(pro.input == 2.15 && pro.output == 4.20 && pro.cacheRead == 0 && pro.cacheReadUnavailable == true)
        let newPro = try #require(rules.first { $0.pattern == "gpt-new-pro" })
        #expect(newPro.longInput == 40 && newPro.longOutput == 150 && newPro.longCacheRead == 0)
        #expect(newPro.cacheReadUnavailable == true && newPro.longCacheReadUnavailable == true)
        let mixed = try #require(rules.first { $0.pattern == "gpt-mixed" })
        #expect(mixed.cacheReadUnavailable == true && mixed.longCacheRead == 0 && mixed.longCacheReadUnavailable == nil)
        #expect(mixed.cacheWrite == nil && mixed.longCacheWrite == 8)
        let new = try #require(rules.first { $0.pattern == "gpt-new" })
        #expect(new.longThreshold == 300_000 && new.longOutput == 18 && new.longCacheRead == 0.60)
        #expect(new.cacheWrite == 3.75 && new.longCacheWrite == 7.5)
        #expect(new.cacheWrite12h == 6 && new.longCacheWrite12h == 12)
        #expect(newPro.cacheWrite12h == nil && newPro.longCacheWrite12h == nil)
        #expect(rules.first { $0.pattern == "gpt-old" }?.longInput == 4)
    }

    @Test func astra63StandardEndsBeforeTheBackgroundDiscountAndFastTable() throws {
        let model = "gpt-6.3-astra"
        let header = """
        | Model | Short context input | Short context output | Short context cached input | Short context 30m write | Short context 12h write | Long context input | Long context output | Long context cached input | Long context 30m write | Long context 12h write |
        | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
        """
        let row = "| gpt-6.3-astra | $8 | $40 | $0.40 | $10 | $20 | $16 | $60 | $0.80 | $20 | $40 |"
        let note = "Rates for [eligible background requests](https://developers.openai.com/) are below Standard."
        let source = [introduction, header, row, flat, "", note, "", "Fast", "", "### Fast pricing data", header,
                      row.replacingOccurrences(of: "$8 |", with: "$16 |"),
                      footnote.replacingOccurrences(of: "300K", with: "272K")].joined(separator: "\n")
        let rates = try OnlinePricing.parse(source)
        #expect(rates.count == 4)
        var remote = try #require(rates.first { $0.key == model })
        remote.note = Pricing.astra63.note
        #expect(remote.hasSameTerms(as: Pricing.astra63))
        for invalid in [note + "\n" + row, "Unexpected change", note + " |"] {
            #expect(throws: OnlinePricing.Failure.self) {
                _ = try OnlinePricing.parse(source.replacingOccurrences(of: note, with: invalid))
            }
        }
    }

    @Test func malformedOrAmbiguousPricesCannotReplaceLastKnownRates() {
        let valid = introduction + flat
        for bad in [valid.replacingOccurrences(of: "1M tokens", with: "1K tokens"),
                    valid.replacingOccurrences(of: "Standard pricing", with: "Fast pricing"),
                    valid.replacingOccurrences(of: "$4.20", with: "€4.20"),
                    valid.replacingOccurrences(of: "$4.20", with: "$-1"),
                    valid.replacingOccurrences(of: "$4.20", with: "$nan"),
                    valid.replacingOccurrences(of: "Cached input", with: "Cache write"),
                    valid.replacingOccurrences(of: "| gpt-test-pro |", with: "gpt-test-pro |"),
                    valid + "\nModel | Input | Output\n| gpt-extra | $1 | $1 |",
                    valid + "\n| gpt-test | $1 | $1 | $1 |",
                    introduction + tiered,
                    [introduction, tiered.replacingOccurrences(of: "$7.50 | $12 |", with: "$7.50 | £12 |"),
                     "Batch", "### Batch pricing data", footnote].joined(separator: "\n"),
                    introduction + tiered + "\n" + footnote.replacingOccurrences(of: ">300K", with: ">128K")] {
            #expect(throws: OnlinePricing.Failure.self) { _ = try OnlinePricing.parse(bad) }
        }
    }
}
