import AppKit
import Testing
@testable import TokenLens

struct ProviderMarksTests {
    @MainActor private func raster(_ image: NSImage, appearance: NSAppearance.Name, scale: Int) throws -> NSBitmapImageRep {
        let size = CGFloat(20 * scale)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = image.size
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        let theme = try #require(NSAppearance(named: appearance))
        theme.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            image.draw(in: NSRect(origin: .zero, size: image.size))
            context.flushGraphics()
        }
        return bitmap
    }

    @MainActor @Test func everyServiceHasDistinctPackagedArtworkAndReusesItsBadge() throws {
        var artwork: Set<Data> = []
        for provider in HomeProvider.allCases {
            let image = try #require(ProviderMarks.image(for: provider))
            #expect(image.size == NSSize(width: 20, height: 20))
            #expect(image === ProviderMarks.image(for: provider))
            #expect(image.isTemplate == (provider == .chatgpt))
            let bitmap = try raster(image, appearance: .aqua, scale: 3)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            #expect(artwork.insert(data).inserted)
        }
    }

    @MainActor @Test func circlesShareAnOutlineAndHaveClearanceAroundEveryLogo() throws {
        for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
            for scale in [1, 2] {
                var ring: [CGFloat]?
                for provider in HomeProvider.allCases {
                    let image = try #require(ProviderMarks.image(for: provider))
                    let bitmap = try raster(image, appearance: appearance, scale: scale)
                    var outline: [CGFloat] = []
                    var gap: [CGFloat] = []
                    var artworkPixels = 0
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            let dx = (CGFloat(x) + 0.5) / CGFloat(scale) - 10
                            let dy = (CGFloat(y) + 0.5) / CGFloat(scale) - 10
                            let radius = hypot(dx, dy)
                            let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                            if radius >= 8.5 { outline.append(alpha) }
                            if (7.8...8.2).contains(radius) { gap.append(alpha) }
                            if radius < 7.5 && alpha >= 0.2 { artworkPixels += 1 }
                        }
                    }
                    #expect(artworkPixels > 24 * scale * scale)
                    #expect(outline.filter { $0 > 0.15 }.count > 24 * scale)
                    let gapAlpha = try #require(gap.max())
                    #expect(gapAlpha < 0.15)
                    if let ring { #expect(outline == ring) }
                    else { ring = outline }
                }
            }
        }
    }
}
