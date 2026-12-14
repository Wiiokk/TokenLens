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
            #expect(!image.isTemplate)
            let bitmap = try raster(image, appearance: .aqua, scale: 3)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            #expect(artwork.insert(data).inserted)
        }
    }

    @MainActor @Test func officialTilesHaveOpaqueFacesAndTransparentCorners() throws {
        for appearance: NSAppearance.Name in [.aqua, .darkAqua] {
            for scale in [1, 2] {
                for provider in HomeProvider.allCases {
                    let image = try #require(ProviderMarks.image(for: provider))
                    let bitmap = try raster(image, appearance: appearance, scale: scale)
                    var brightness: [CGFloat] = []
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            let dx = (CGFloat(x) + 0.5) / CGFloat(scale) - 10
                            let dy = (CGFloat(y) + 0.5) / CGFloat(scale) - 10
                            let radius = hypot(dx, dy)
                            let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                            if radius < 8.5 {
                                #expect(color.alphaComponent > 0.97)
                                brightness.append(color.redComponent * 0.21 + color.greenComponent * 0.72 + color.blueComponent * 0.07)
                            } else if radius > 11 {
                                #expect(color.alphaComponent < 0.05)
                            }
                        }
                    }
                    // Face and glyph must still have contrast at the actual control size.
                    let lightest = try #require(brightness.max())
                    let darkest = try #require(brightness.min())
                    #expect(lightest - darkest > 0.25)
                }
            }
        }
    }
}
