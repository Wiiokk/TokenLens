import SwiftUI
import AppKit

// MARK: - Window chrome

/// Behind-window vibrancy: the desktop shows through, blurred. One blur layer for the whole window.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// Brings the dashboard back properly: restored from the Dock or the menu bar it must become key,
/// otherwise its controls stay gray and the first click only activates the window.
@MainActor @Observable
final class WindowKeeper {
    static let shared = WindowKeeper()
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var hideOnLaunch = CommandLine.arguments.contains("--pet-follow")
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var visibilityObserver: NSObjectProtocol?
    @ObservationIgnored var onDashboardVisible: (() -> Void)?
    private(set) var dashboardOccluded = false

    var isDashboardVisible: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    private func updateVisibility() {
        let occluded = !isDashboardVisible
        guard dashboardOccluded != occluded else { return }
        dashboardOccluded = occluded
        if !occluded { onDashboardVisible?() }
    }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        if hideOnLaunch {
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, self.hideOnLaunch, self.window === window else { return }
                self.hideOnLaunch = false
                window?.orderOut(nil)
            }
        }
        if let visibilityObserver { NotificationCenter.default.removeObserver(visibilityObserver) }
        visibilityObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                                     object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateVisibility() }
        }
        DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window,
                                                          queue: .main) { [weak window] _ in
            MainActor.assumeIsolated {
                NSApp.activate()
                window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    func bringForward() {
        hideOnLaunch = false
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

/// Clicking the Dock icon restores a minimized window even if something else has focus.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainActor.assumeIsolated { WindowKeeper.shared.bringForward() }
        return true
    }
}

/// Configure the dashboard after AppKit attaches its content. The window may
/// still be nil when SwiftUI first creates or updates the representable.
struct WindowAccessor: NSViewRepresentable {
    final class Attachment: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            WindowKeeper.shared.attach(window)
            if AppPreferences.isDemo && CommandLine.arguments.contains("--demo-small") {
                window.setContentSize(NSSize(width: 960, height: 620))
            }
        }
    }

    func makeNSView(context: Context) -> Attachment { Attachment() }
    func updateNSView(_ nsView: Attachment, context: Context) {}
}

/// Window background: vibrancy, a static glow, a faint engineering grid and the user's tint. Nothing animates.
struct WindowBackdrop: View {
    var boosted = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if reduceTransparency || contrast == .increased {
                Color(nsColor: .windowBackgroundColor)
            } else {
                VisualEffectBackground()
            }
            if settings.aurora && contrast != .increased && !reduceTransparency {
                ZStack {
                    RadialGradient(colors: [(boosted ? BoostStyle.amber : Palette.accent).opacity(scheme == .dark ? 0.22 : 0.12), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 700)
                        .interactionMotion(value: boosted)
                    RadialGradient(colors: [Color(hex: 0xD97757).opacity(scheme == .dark ? 0.16 : 0.09), .clear],
                                   center: .bottomLeading, startRadius: 0, endRadius: 650)
                }
            }
            if settings.glassPanels && !reduceTransparency && contrast != .increased {
                // One stationary pane serves every destination and the title bar.
                // Put it behind the grid so labels and hairlines stay crisp.
                Color.clear.glassEffect(.clear, in: Rectangle())
                    .allowsHitTesting(false)
            }
            Color(nsColor: .windowBackgroundColor).opacity(settings.tint)
            if settings.gridBackdrop && contrast != .increased { GridPattern().allowsHitTesting(false) }
        }
        .ignoresSafeArea()
    }
}

/// 24 pt grid with brighter lines every 4 cells. Drawn once per size change.
struct GridPattern: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 24
            let minor = Color.primary.opacity(scheme == .dark ? 0.035 : 0.04)
            let major = Color.primary.opacity(scheme == .dark ? 0.06 : 0.065)
            var x: CGFloat = 0, i = 0
            while x <= size.width {
                ctx.fill(Path(CGRect(x: x, y: 0, width: pixel, height: size.height)), with: .color(i % 4 == 0 ? major : minor))
                x += step; i += 1
            }
            var y: CGFloat = 0; i = 0
            while y <= size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: pixel)), with: .color(i % 4 == 0 ? major : minor))
                y += step; i += 1
            }
        }
    }
}

// MARK: - Panels

/// Draw the material behind the content so switching appearance preserves focus,
/// scroll positions and the identity of charts and native tables.
private struct LensSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pixelLength) private var pixel
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background {
            if reduceTransparency || contrast == .increased {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.45 : 0.15), lineWidth: pixel))
            } else if settings?.glassPanels ?? true {
                Color.clear.glassEffect(.regular, in: shape)
                    // The content can animate independently. The stationary material
                    // does not need an interpolated layout for each new selection.
                    .transaction { $0.animation = nil }
            } else {
                shape.fill(Color(nsColor: .controlBackgroundColor).opacity(scheme == .dark ? 0.45 : 0.62))
                    .overlay(shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.14 : 0.7),
                                                .primary.opacity(scheme == .dark ? 0.06 : 0.08)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: pixel))
            }
        }
    }
}

/// Standard actions share the app material while keeping native keyboard shortcuts,
/// default actions and disabled states. Inline text links keep their local style.
struct LensActionStyle: PrimitiveButtonStyle {
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        if !reduceTransparency && contrast != .increased && (settings?.glassPanels ?? true) {
            Button(configuration).buttonStyle(.glass)
        } else {
            Button(configuration).buttonStyle(.automatic)
        }
    }
}

/// Let the presentation host clip one continuous pane to its native window shape.
private struct LensSheetBackdrop: View {
    @Environment(AppSettings.self) private var settings: AppSettings?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if reduceTransparency || contrast == .increased {
            Color(nsColor: .windowBackgroundColor)
        } else if settings?.glassPanels ?? true {
            Color.clear.glassEffect(.regular, in: Rectangle())
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }
}

extension View {
    func lensSurface<S: InsettableShape>(in shape: S) -> some View {
        modifier(LensSurface(shape: shape))
    }

    func lensSheet<Sheet: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Sheet) -> some View {
        sheet(isPresented: isPresented) {
            content().buttonStyle(LensActionStyle())
                .presentationBackground { LensSheetBackdrop() }
        }
    }

    func lensSheet<Item: Identifiable, Sheet: View>(item: Binding<Item?>,
                                                    @ViewBuilder content: @escaping (Item) -> Sheet) -> some View {
        sheet(item: item) { item in
            content(item).buttonStyle(LensActionStyle())
                .presentationBackground { LensSheetBackdrop() }
        }
    }
}

struct GlassCard<Content: View>: View {
    var padding: CGFloat = 14
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lensSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct CardHeader<Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    var tag: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 15)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    ViewThatFits(in: .horizontal) {
                        if let tag {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(title).font(.system(size: 13, weight: .semibold))
                                Text(tag.uppercased()).font(.mono(10, weight: .medium)).kerning(0.8)
                                    .foregroundStyle(.secondary).accessibilityHidden(true)
                            }.fixedSize()
                        }
                        Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    }.frame(minHeight: 18)
                }
                if let subtitle {
                    Text(subtitle).font(.mono(11)).foregroundStyle(.secondary).lineLimit(2).lineSpacing(2)
                }
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

extension CardHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String? = nil, tag: String? = nil) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, tag: tag) { EmptyView() }
    }
}

/// One `key ........ value  note` line of a console-style readout.
struct ReadoutRow: View {
    let key: String
    let value: String
    var note: String? = nil
    var color: Color? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 7) } else { Color.clear.frame(width: 7, height: 7) }
            Text(key).font(.mono(11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
            DottedLeader()
            RollingNumber(value).font(.mono(12, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(2)
            if let note {
                Text(note).font(.mono(10)).foregroundStyle(.tertiary).frame(width: 74, alignment: .trailing).lineLimit(1)
            }
        }
    }
}

struct DottedLeader: View {
    var body: some View {
        Line()
            .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

struct Swatch: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Signed change vs the previous equal-length period. Neutral ink: more usage is neither good nor bad.
struct DeltaChip: View {
    @Environment(\.pixelLength) private var pixel
    let current: Double
    let previous: Double?

    var body: some View {
        Group {
            if let previous, previous > 0 {
                let change = (current - previous) / previous
                HStack(spacing: 4) {
                    Text(change >= 0 ? "▲" : "▼").font(.mono(8))
                    // Past 10x a percentage stops meaning much; show the multiple instead.
                    RollingNumber(change >= 9 ? String(format: "%.0f×", current / previous)
                         : Fmt.percent(abs(change), digits: abs(change) >= 10 ? 0 : 1), value: change)
                    Text(tr("vs 上一周期")).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            } else if previous != nil {
                Text(tr("上一周期无数据")).foregroundStyle(.secondary)
            }
        }
        .font(.mono(10.5, weight: .medium))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: pixel))
    }
}

struct MeterBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        GrowBar(fraction: fraction, color: color, cornerRadius: height / 2, minimum: fraction > 0 ? height : 0)
            .frame(height: height)
    }
}

/// Minimal line sparkline drawn in a Canvas, for the per-minute pulse.
struct Sparkline: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.motionDisabled) private var disabled
    let values: [Int]
    var color: Color = Palette.accent

    var body: some View {
        ZStack {
            plot.id(values).transition(.opacity)
        }
        .clipped()
        .animation(disabled || reduced ? nil : .easeOut(duration: 0.2), value: values)
    }

    private var plot: some View {
        Canvas { ctx, size in
            guard values.count > 1, let peak = values.max(), peak > 0 else {
                ctx.fill(Path(CGRect(x: 0, y: size.height - pixel, width: size.width, height: pixel)), with: .color(color.opacity(0.3)))
                return
            }
            let lineWidth: CGFloat = 1.5
            let cap = min(lineWidth / 2, size.width / 2)
            let stepX = (size.width - 2 * cap) / CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: cap + CGFloat(i) * stepX, y: size.height - 1 - (size.height - 2) * CGFloat(v) / CGFloat(peak))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            var area = line
            area.addLine(to: CGPoint(x: size.width - cap, y: size.height))
            area.addLine(to: CGPoint(x: cap, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.25), color.opacity(0.02)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

/// A separate regular glass surface keeps hovered values legible above plotted marks.
struct TooltipSurface<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) { content }
            .padding(10)
            .frame(minWidth: 160, alignment: .leading)
            .lensSurface(in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

struct TooltipRow: View {
    let color: Color?
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            if let color { Swatch(color: color, size: 7) } else { Color.clear.frame(width: 7, height: 7) }
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            RollingNumber(value).monospacedDigit().fontWeight(.medium)
        }
        .font(.mono(10.5))
    }
}

struct LegendRow: View {
    let items: [(String, Color)]

    var body: some View {
        FlowLayout(spacing: 12, lineSpacing: 6) {
            ForEach(items, id: \.0) { item in
                HStack(spacing: 5) {
                    Swatch(color: item.1, size: 7)
                    Text(item.0).font(.mono(11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct EmptyHint: View {
    var text = tr("这个时间段没有用量")
    var body: some View {
        Text(text)
            .font(.mono(11.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 60)
    }
}

/// Small bordered tag, e.g. a vendor or branch name.
struct TagLabel: View {
    @Environment(\.pixelLength) private var pixel
    let text: String
    var color: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let color { Circle().fill(color).frame(width: 5, height: 5) }
            Text(text).lineLimit(1)
        }
        .font(.mono(9.5, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.14), lineWidth: pixel))
    }
}

/// A row of headline readouts at the top of a page.
struct SummaryStrip: View {
    @Environment(\.pixelLength) private var pixel
    struct Item: Identifiable {
        let label: String
        let value: String
        var note: String? = nil
        var isName = false
        var id: String { label }
    }

    let items: [Item]

    var body: some View {
        GlassCard(padding: 10) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 {
                        Rectangle().fill(Color.primary.opacity(0.09)).frame(width: pixel, height: 30).padding(.horizontal, 10)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        VStack(alignment: .leading, spacing: 2) {
                            Group {
                                if item.isName { Text(item.value) }
                                else { RollingNumber(item.value) }
                            }.font(.mono(15, weight: .semibold)).monospacedDigit().lineLimit(1)
                                .minimumScaleFactor(0.84).help(item.value)
                            if let note = item.note {
                                Text(note).font(.mono(11)).foregroundStyle(.secondary).lineLimit(2).help(note)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A ranked bar row: fixed name column, bar, then right-aligned figures. Nothing overlaps the bar.
struct RankedRow: Identifiable {
    let id: String
    let name: String
    var detail: String? = nil
    let color: Color
    let fraction: Double
    let value: String
    var secondary: String? = nil
    var share: Double? = nil
}

struct RankedBarList: View {
    let rows: [RankedRow]
    var nameWidth: CGFloat = 190
    @ViewState private var hovered: String?

    var body: some View {
        VStack(spacing: 2) {
            ForEach(rows) { r in
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Swatch(color: r.color, size: 7)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.name).font(.mono(11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            if let d = r.detail {
                                Text(d).font(.mono(9.5)).foregroundStyle(.tertiary).lineLimit(1)
                            }
                        }
                    }
                    .frame(width: nameWidth, alignment: .leading)
                    .help(r.name)
                    GrowBar(fraction: r.fraction, color: r.color, track: Color.primary.opacity(0.05))
                    .frame(height: 8)
                    RollingNumber(r.value).font(.mono(11.5, weight: .semibold)).monospacedDigit()
                        .frame(width: 72, alignment: .trailing)
                    if let s = r.secondary {
                        RollingNumber(s).font(.mono(10.5)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 84, alignment: .trailing)
                    }
                    if let share = r.share {
                        RollingNumber(Fmt.percent(share), value: share).font(.mono(10.5)).monospacedDigit().foregroundStyle(.tertiary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, r.detail == nil ? 5 : 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovered == r.id ? 0.05 : 0)))
                .onHover { hovered = $0 ? r.id : (hovered == r.id ? nil : hovered) }
            }
        }
    }
}

/// Persists a table's column widths, order and visibility per table name.
struct ColumnStore<Row: Identifiable> {
    let key: String

    func load() -> TableColumnCustomization<Row> {
        guard let data = UserDefaults.standard.data(forKey: "columns." + key),
              let c = try? JSONDecoder().decode(TableColumnCustomization<Row>.self, from: data) else { return .init() }
        return c
    }

    func save(_ c: TableColumnCustomization<Row>) {
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: "columns." + key) }
    }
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

/// Lays items out left to right and wraps to a new line when the row is full (legends, tag lists).
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.items.isEmpty {
                rows.append(current)
                current = ([i], size.width, size.height)
            } else {
                current = (current.items + [i], needed, max(current.height, size.height))
            }
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}

/// Keep the model family and variant together. Custom names still expose their full text.
struct FittingModelName: View {
    let name: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(name).fixedSize()
            Text(Fmt.compactModelName(name)).minimumScaleFactor(0.86)
        }.lineLimit(1).help(name).accessibilityLabel(name)
    }
}
