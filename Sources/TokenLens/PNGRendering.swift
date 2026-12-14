import SwiftUI

extension View {
    /// Callers choose the privacy settings, palette and background. Export a settled
    /// 2× frame directly, without an intermediate TIFF encode and decode.
    @MainActor func renderedPNG(opaque: Bool = false) throws -> Data {
        let renderer = ImageRenderer(content: environment(\.motionDisabled, true))
        renderer.scale = 2
        renderer.isOpaque = opaque
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }
}
