import AppKit

@MainActor
enum ProviderMarks {
    private static let images: [HomeProvider: NSImage] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        var images: [HomeProvider: NSImage] = [:]
        for provider in HomeProvider.allCases {
            guard let url = bundle.url(forResource: provider.rawValue, withExtension: "png",
                                       subdirectory: "ProviderMarks"),
                  let icon = NSImage(contentsOf: url) else { continue }
            icon.size = NSSize(width: 20, height: 20)
            icon.accessibilityDescription = provider.label
            images[provider] = icon
        }
        return images
    }()

    static func image(for provider: HomeProvider) -> NSImage? { images[provider] }
}
