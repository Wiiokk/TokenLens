import SwiftUI

/// A single native selection indicator inside the same capsule material as the toolbar.
struct GlassSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let values: [Value]
    let image: ((Value) -> NSImage?)?
    let label: (Value) -> String
    @Environment(UsageStore.self) private var store: UsageStore?

    init(_ title: String, selection: Binding<Value>, values: [Value],
         image: ((Value) -> NSImage?)? = nil, label: @escaping (Value) -> String) {
        self.title = title
        _selection = selection
        self.values = values
        self.image = image
        self.label = label
    }

    var body: some View {
        SegmentField(title: title, labels: values.map(label), images: image.map { values.map($0) },
                     selected: values.firstIndex(of: selection), boosted: store?.boost.enabled == true) { index in
            guard values.indices.contains(index), selection != values[index] else { return }
            selection = values[index]
        }
        .padding(1)
        .lensSurface(in: Capsule())
    }
}

private struct SegmentField: NSViewRepresentable {
    let title: String
    let labels: [String]
    let images: [NSImage?]?
    let selected: Int?
    let boosted: Bool
    let choose: (Int) -> Void

    func makeNSView(context: Context) -> GlassSegmentControl {
        let control = GlassSegmentControl()
        control.trackingMode = .selectOne
        control.segmentDistribution = .fill
        control.borderShape = .capsule
        #if compiler(>=6.4)
        if #available(macOS 27, *) { control.role = .tabs }
        #endif
        control.target = control
        control.action = #selector(GlassSegmentControl.press)
        return control
    }

    func updateNSView(_ control: GlassSegmentControl, context: Context) {
        control.choose = choose
        if control.segmentCount != labels.count { control.segmentCount = labels.count }
        for (index, label) in labels.enumerated() {
            if control.label(forSegment: index) != label { control.setLabel(label, forSegment: index) }
            let icon = images?[index]
            if control.image(forSegment: index) !== icon { control.setImage(icon, forSegment: index) }
        }
        let size: NSControl.ControlSize = switch context.environment.controlSize {
        case .mini: .mini
        case .small: .small
        case .large: .large
        case .extraLarge: .extraLarge
        default: .regular
        }
        if control.controlSize != size { control.controlSize = size }
        let index = selected ?? -1
        if control.selectedSegment != index { control.selectedSegment = index }
        if control.isEnabled != context.environment.isEnabled { control.isEnabled = context.environment.isEnabled }
        let tint = boosted ? NSColor(BoostStyle.accent) : nil
        if control.selectedSegmentBezelColor != tint { control.selectedSegmentBezelColor = tint }
        if control.accessibilityLabel() != title { control.setAccessibilityLabel(title) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GlassSegmentControl, context: Context) -> CGSize? {
        let ideal = nsView.intrinsicContentSize
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal.width, height: ideal.height)
    }
}

final class GlassSegmentControl: NSSegmentedControl {
    var choose: ((Int) -> Void)?
    private let motion = SelectionMotion()

    @objc func press() {
        guard isEnabled, (0..<segmentCount).contains(selectedSegment) else { return }
        motion.perform { choose?(selectedSegment) }
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard isEnabled, modifiers.isEmpty, event.specialKey == .leftArrow || event.specialKey == .rightArrow else {
            super.keyDown(with: event)
            return
        }
        let towardEnd = (event.specialKey == .rightArrow) == (userInterfaceLayoutDirection == .leftToRight)
        let next = selectedSegment + (towardEnd ? 1 : -1)
        guard (0..<segmentCount).contains(next) else { return }
        selectedSegment = next
        press()
    }
}
