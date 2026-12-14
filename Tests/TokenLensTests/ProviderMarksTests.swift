import AppKit
import Testing
@testable import TokenLens

struct ProviderMarksTests {
    @MainActor @Test func everyServiceHasDistinctPackagedArtwork() throws {
        var artwork: Set<Data> = []
        for provider in HomeProvider.allCases {
            let image = try #require(ProviderMarks.image(for: provider))
            #expect(image.size == NSSize(width: 18, height: 18))
            #expect(image.isTemplate == (provider == .chatgpt))
            #expect(image.representations.contains { $0.pixelsWide >= 60 })
            let data = try #require(image.tiffRepresentation)
            #expect(artwork.insert(data).inserted)
        }
    }

    @MainActor @Test func logoContoursHaveBalancedHeightsAndLabelSpecificCenters() throws {
        let labelCenters: [HomeProvider: CGFloat] = [.chatgpt: 9.25, .claude: 9.65,
                                                      .antigravity: 10, .deepseek: 10.15]
        for (provider, labelCenter) in labelCenters {
            let image = try #require(ProviderMarks.image(for: provider))
            let bitmap = try #require(image.representations.first as? NSBitmapImageRep)
            let scale = CGFloat(bitmap.pixelsHigh) / image.size.height
            var first = bitmap.pixelsHigh
            var last = -1
            var alphaSum: CGFloat = 0
            var weightedY: CGFloat = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                    if alpha >= 0.1 {
                        first = min(first, y)
                        last = max(last, y)
                    }
                    alphaSum += alpha
                    weightedY += (CGFloat(y) + 0.5) * alpha
                }
            }
            try #require(alphaSum > 0)
            let height = CGFloat(last - first + 1) / scale
            let contourCenter = CGFloat(first + last + 1) / 2
            let opticalCenter = (contourCenter + weightedY / alphaSum) / (2 * scale)
            #expect((12.25...13.75).contains(height))
            #expect(abs(opticalCenter - labelCenter) <= 0.25)
        }
    }
}
