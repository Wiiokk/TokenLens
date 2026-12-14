import SwiftUI
import AppKit

// MARK: - Window chrome

/// Behind-window vibrancy: the desktop shows through, blurred.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// Makes the hosting NSWindow transparent with a full-size content view.
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Slow drifting colour field under the glass.
struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let wobble = { (speed: Double, phase: Double) -> Float in Float(sin(t * speed + phase) * 0.12) }
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5 + wobble(0.11, 0), 0], [1, 0],
                    [0, 0.5 + wobble(0.09, 1)], [0.5 + wobble(0.07, 2), 0.5 + wobble(0.08, 3)], [1, 0.5 + wobble(0.1, 4)],
                    [0, 1], [0.5 + wobble(0.12, 5), 1], [1, 1],
                ],
                colors: scheme == .dark ? darkColors : lightColors
            )
        }
        .opacity(scheme == .dark ? 0.55 : 0.45)
    }

    private var lightColors: [Color] {
        [Color(hex: 0xF6C9B4), Color(hex: 0xE9E4FF), Color(hex: 0xCFE3FF),
         Color(hex: 0xFFE7D6), Color(hex: 0xF4F1FF), Color(hex: 0xD8F1EA),
         Color(hex: 0xD9E6FF), Color(hex: 0xFBE3EE), Color(hex: 0xF7D8C6)]
    }

    private var darkColors: [Color] {
        [Color(hex: 0x4A2416), Color(hex: 0x1C1838), Color(hex: 0x0E2244),
         Color(hex: 0x24123A), Color(hex: 0x101018), Color(hex: 0x0D2A26),
         Color(hex: 0x0F1E3D), Color(hex: 0x2E1430), Color(hex: 0x3D1E12)]
    }
}

// MARK: - Cards

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content
    @ViewState private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(hovering ? 0.14 : 0.06), radius: hovering ? 22 : 12, y: hovering ? 10 : 5)
            .scaleEffect(hovering ? 1.004 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hovering)
            .onHover { hovering = $0 }
    }
}

struct CardHeader<Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            accessory
        }
    }
}

extension CardHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Segmented control on a glass track; the selection pill slides between options.
struct PillPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    let selection: Option
    let label: (Option) -> String
    let onSelect: (Option) -> Void
    var size: CGFloat = 12.5
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let selected = option == selection
                Button {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { onSelect(option) }
                } label: {
                    Text(label(option))
                        .font(.system(size: size, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(.background.opacity(0.85))
                                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .glassEffect(.regular, in: Capsule())
    }
}

struct Swatch: View {
    let color: Color
    var size: CGFloat = 9

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Signed change vs the previous equal-length period. Neutral ink: more usage is neither good nor bad.
struct DeltaChip: View {
    let current: Double
    let previous: Double?

    var body: some View {
        if let previous, previous > 0 {
            let change = (current - previous) / previous
            HStack(spacing: 4) {
                Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                Text(Fmt.percent(abs(change), digits: abs(change) >= 10 ? 0 : 1))
                    .contentTransition(.numericText(value: change))
                Text("较上一周期").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: Capsule())
        } else if previous != nil {
            Text("上一周期无数据")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: Capsule())
        }
    }
}

// MARK: - Motion

/// Staggered entrance: rise, unblur, fade.
struct Reveal: ViewModifier {
    let index: Int
    @ViewState private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 22)
            .blur(radius: shown ? 0 : 10)
            .scaleEffect(shown ? 1 : 0.985, anchor: .top)
            .onAppear {
                withAnimation(.spring(response: 0.75, dampingFraction: 0.82).delay(0.08 + Double(index) * 0.07)) {
                    shown = true
                }
            }
    }
}

extension View {
    func reveal(_ index: Int) -> some View { modifier(Reveal(index: index)) }
}

// MARK: - App icon

struct AppIconView: View {
    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width
            ZStack {
                LinearGradient(colors: [Color(hex: 0x1B1740), Color(hex: 0x3B2F9E), Color(hex: 0xD97757)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(Color(hex: 0xFFB08A).opacity(0.75))
                    .frame(width: s * 0.75)
                    .blur(radius: s * 0.16)
                    .offset(x: s * 0.28, y: s * 0.3)
                Circle()
                    .fill(Color(hex: 0x6F8BFF).opacity(0.6))
                    .frame(width: s * 0.6)
                    .blur(radius: s * 0.15)
                    .offset(x: -s * 0.3, y: -s * 0.3)

                RoundedRectangle(cornerRadius: s * 0.12, style: .continuous)
                    .fill(.white.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: s * 0.12, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.08)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing),
                                          lineWidth: max(1, s * 0.008))
                    )
                    .frame(width: s * 0.64, height: s * 0.52)
                    .shadow(color: .black.opacity(0.25), radius: s * 0.04, y: s * 0.02)

                HStack(alignment: .bottom, spacing: s * 0.04) {
                    ForEach(Array([0.38, 0.62, 0.48, 0.86].enumerated()), id: \.offset) { i, h in
                        RoundedRectangle(cornerRadius: s * 0.022, style: .continuous)
                            .fill(.white.opacity(i == 3 ? 1 : 0.78))
                            .frame(width: s * 0.075, height: s * 0.34 * h)
                    }
                }
                .offset(y: s * 0.035)

                Image(systemName: "sparkle")
                    .font(.system(size: s * 0.13, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: s * 0.24, y: -s * 0.2)
            }
            .clipShape(RoundedRectangle(cornerRadius: s * 0.225, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

@MainActor
enum IconRenderer {
    /// Writes a macOS .iconset (for iconutil) into `dir`.
    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sizes: [(String, CGFloat)] = [
            ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64),
            ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512),
            ("512x512", 512), ("512x512@2x", 1024),
        ]
        for (name, px) in sizes {
            // macOS grid: the squircle body is ~80% of the canvas, with room for its shadow.
            let body = px * 0.8
            let view = AppIconView()
                .frame(width: body, height: body)
                .shadow(color: .black.opacity(0.3), radius: px * 0.02, y: px * 0.01)
                .frame(width: px, height: px)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            guard let cg = renderer.cgImage else { continue }
            let rep = NSBitmapImageRep(cgImage: cg)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appending(path: "icon_\(name).png"))
            }
        }
    }
}
