import AppKit

@MainActor
enum ProviderMarks {
    private static let images: [HomeProvider: NSImage] = {
        // The installed app is self-contained. Direct SwiftPM builds use their resource bundle.
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        var images: [HomeProvider: NSImage] = [:]
        for provider in HomeProvider.allCases {
            guard let url = bundle.url(forResource: provider.rawValue, withExtension: "png",
                                       subdirectory: "ProviderMarks"),
                  let artwork = NSImage(contentsOf: url) else { continue }
            let template = provider == .chatgpt
            let badge = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { bounds in
                // Resolve the neutral ring in the drawing appearance. AppKit caches
                // the representation for this scale and appearance.
                let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.875, dy: 0.875))
                ring.lineWidth = 0.75
                (template ? NSColor.black : .labelColor).withAlphaComponent(0.52).setStroke()
                ring.stroke()
                artwork.draw(in: bounds)
                return true
            }
            badge.isTemplate = template
            images[provider] = badge
        }
        return images
    }()

    static func image(for provider: HomeProvider) -> NSImage? { images[provider] }
}
