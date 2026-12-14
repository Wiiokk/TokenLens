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

/// Makes the hosting NSWindow transparent so the vibrancy layer shows the desktop.
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Window background: vibrancy, a slow colour field, and a user-controlled tint.
struct WindowBackdrop: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        ZStack {
            VisualEffectBackground()
            if settings.aurora { AuroraBackground() }
            Color(nsColor: .windowBackgroundColor).opacity(settings.tint)
        }
        .ignoresSafeArea()
    }
}

struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let w = { (speed: Double, phase: Double) -> Float in Float(sin(t * speed + phase) * 0.12) }
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5 + w(0.11, 0), 0], [1, 0],
                    [0, 0.5 + w(0.09, 1)], [0.5 + w(0.07, 2), 0.5 + w(0.08, 3)], [1, 0.5 + w(0.1, 4)],
                    [0, 1], [0.5 + w(0.12, 5), 1], [1, 1],
                ],
                colors: scheme == .dark ? Self.dark : Self.light
            )
        }
        .opacity(scheme == .dark ? 0.55 : 0.42)
    }

    private static let light: [Color] = [
        Color(hex: 0xF6C9B4), Color(hex: 0xE9E4FF), Color(hex: 0xCFE3FF),
        Color(hex: 0xFFE7D6), Color(hex: 0xF4F1FF), Color(hex: 0xD8F1EA),
        Color(hex: 0xD9E6FF), Color(hex: 0xFBE3EE), Color(hex: 0xF7D8C6),
    ]
    private static let dark: [Color] = [
        Color(hex: 0x4A2416), Color(hex: 0x1C1838), Color(hex: 0x0E2244),
        Color(hex: 0x24123A), Color(hex: 0x101018), Color(hex: 0x0D2A26),
        Color(hex: 0x0F1E3D), Color(hex: 0x2E1430), Color(hex: 0x3D1E12),
    ]
}

// MARK: - Cards

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 16
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @ViewState private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 16 : 8, y: hovering ? 6 : 3)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hovering)
            .onHover { hovering = $0 }
    }
}

struct CardHeader<Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

extension CardHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String? = nil) {
        self.init(title: title, subtitle: subtitle, symbol: symbol) { EmptyView() }
    }
}

/// Compact stat tile: label, value, caption. Identity comes from the mark beside the label.
struct StatTile: View {
    let label: String
    let value: String
    let numeric: Double
    var caption: String? = nil
    var color: Color? = nil
    var symbol: String? = nil

    var body: some View {
        GlassCard(padding: 13, spacing: 5) {
            HStack(spacing: 6) {
                if let color { Swatch(color: color, size: 8) }
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
                Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold))
                .contentTransition(.numericText(value: numeric))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let caption {
                Text(caption).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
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
        Group {
            if let previous, previous > 0 {
                let change = (current - previous) / previous
                HStack(spacing: 4) {
                    Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 9, weight: .bold))
                    Text(Fmt.percent(abs(change), digits: abs(change) >= 10 ? 0 : 1))
                        .contentTransition(.numericText(value: change))
                    Text("较上一周期").foregroundStyle(.secondary)
                }
            } else if previous != nil {
                Text("上一周期无数据").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: Capsule())
    }
}

struct MeterBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5
    @ViewState private var shown = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.15))
                Capsule().fill(color)
                    .frame(width: max(height, geo.size.width * min(1, shown ? fraction : 0)))
            }
        }
        .frame(height: height)
        .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.2)) { shown = true } }
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: fraction)
    }
}

/// Chart tooltip surface. A material, not glass: glass inside a chart annotation refracts the bars behind it.
struct TooltipSurface<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) { content }
            .padding(10)
            .frame(minWidth: 150, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

struct TooltipRow: View {
    let color: Color?
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 8) } else { Color.clear.frame(width: 8, height: 8) }
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().fontWeight(.medium)
        }
        .font(.system(size: 11))
    }
}

struct LegendRow: View {
    let items: [(String, Color)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items, id: \.0) { item in
                HStack(spacing: 5) {
                    Swatch(color: item.1, size: 8)
                    Text(item.0).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct EmptyHint: View {
    var text = "这个时间段没有用量"
    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 60)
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
            .offset(y: shown ? 0 : 16)
            .blur(radius: shown ? 0 : 8)
            .onAppear {
                withAnimation(.spring(response: 0.65, dampingFraction: 0.84).delay(0.04 + Double(index) * 0.05)) {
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
