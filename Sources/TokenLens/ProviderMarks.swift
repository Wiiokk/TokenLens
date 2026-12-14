import AppKit

@MainActor
enum ProviderMarks {
    private static let images: [HomeProvider: NSImage] = {
        // A distributed app is self-contained. SwiftPM uses its resource bundle
        // when the executable or the tests are run directly.
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        var images: [HomeProvider: NSImage] = [:]
        for provider in HomeProvider.allCases {
            guard let url = bundle.url(forResource: provider.rawValue, withExtension: "png",
                                       subdirectory: "ProviderMarks"),
                  let image = NSImage(contentsOf: url) else { continue }
            // The transparent padding in each mark aligns its visible shape
            // with its adjacent native segment label.
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = provider == .chatgpt
            images[provider] = image
        }
        return images
    }()

    static func image(for provider: HomeProvider) -> NSImage? { images[provider] }
}
