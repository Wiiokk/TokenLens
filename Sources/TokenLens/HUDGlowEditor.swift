import AppKit
import SwiftUI

struct HUDGlowEditor: View {
    @Binding var style: HUDChrome
    let motion: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var working = true
    @ViewState private var attached = NSScreen.main?.auxiliaryTopLeftArea != nil

    private var recipe: Binding<HUDGlowProfile> { working ? $style.workingLight : $style.idleLight }
    private var animated: Bool { motion && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    var body: some View {
        Section {
            VStack(spacing: 12) {
                HStack {
                    Picker(tr("编辑状态"), selection: $working) {
                        Label(tr("工作中"), systemImage: "waveform").tag(true)
                        Label(tr("空闲"), systemImage: "moon").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Spacer()
                    Picker(tr("预览"), selection: $attached) {
                        Text(tr("刘海")).tag(true)
                        Text(tr("胶囊")).tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                HUDGlowSample(profile: recipe.wrappedValue, attached: attached, animate: animated,
                              duration: Double(style.lightRules.transitionMS) / 1000, working: working)
                    .frame(maxWidth: .infinity).frame(height: 73)
                    .background(LinearGradient(colors: [Color(red: 0.14, green: 0.23, blue: 0.37),
                                                        Color(red: 0.08, green: 0.12, blue: 0.2)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }.padding(.vertical, 4)
            Picker(tr("边缘光晕"), selection: recipe.mode) {
                ForEach(HUDChrome.Glow.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if recipe.wrappedValue.mode != .off {
                controls
            }
            HStack {
                Text(working ? tr("工作中") : tr("空闲")).foregroundStyle(.secondary)
                Spacer()
                Button(tr("还原此状态")) {
                    recipe.wrappedValue = working ? .working : .idle
                }
            }
        } footer: {
            if !animated { Text(tr("当前已暂停动态效果，仍可调整颜色和亮度。")) }
        }
        Section {
            Picker(tr("跟随任务"), selection: $style.lightRules.scope) {
                ForEach(HUDGlowRules.Scope.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle(tr("等待确认时保持工作光效"), isOn: $style.lightRules.includeWaiting)
            slider(tr("结束后停留"), $style.lightRules.hold, 0...30, unit: "s")
            slider(tr("切换时长"), $style.lightRules.transitionMS, 0...2000, step: 100, unit: "ms")
                .disabled(!animated)
            slider(tr("收起后点亮时长"), $style.lightRules.relightMS, 0...3600, step: 100, unit: "ms")
                .disabled(!animated || !(style.workingLight.moves || style.idleLight.moves))
        } header: {
            Text(tr("任务联动"))
        } footer: {
            Text(tr("工作、审阅和调用工具时点亮。所有相关任务结束后切回空闲，读取历史记录不会触发。"))
        }
    }

    @ViewBuilder private var controls: some View {
        let mode = recipe.wrappedValue.mode
        if mode == .mono || mode == .duo {
            LabeledContent(tr("自定义颜色")) {
                ColorPicker(tr("主色"), selection: color(recipe.first), supportsOpacity: false)
                    .fixedSize()
                if mode == .duo {
                    ColorPicker(tr("辅色"), selection: color(recipe.second), supportsOpacity: false)
                        .fixedSize().padding(.leading, 10)
                }
            }
        }
        slider(tr("亮度"), recipe.intensity, 0...100, step: 1, unit: "%")
        slider(tr("发光范围"), recipe.coverage, 8...100, step: 1, unit: "%")
        if mode == .spectrum || mode == .duo {
            slider(tr("流动周期"), recipe.seconds, 3...60, unit: "s")
            Toggle(tr("反向流动"), isOn: recipe.reversed)
        }
        if mode != .still {
            Toggle(tr("光晕呼吸"), isOn: recipe.breathes)
            if recipe.wrappedValue.breathes {
                slider(tr("呼吸周期"), recipe.breathSeconds, 2...15, unit: "s")
                slider(tr("呼吸幅度"), recipe.depth, 5...90, step: 1, unit: "%")
            }
        }
    }

    private func color(_ value: Binding<Int>) -> Binding<Color> {
        Binding(get: { Color(nsColor: HUDGlowProfile.color(value.wrappedValue)) }, set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            func byte(_ channel: CGFloat) -> Int { min(255, max(0, Int((channel * 255).rounded()))) }
            value.wrappedValue = byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent)
        })
    }

    private func slider(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>,
                        step: Double = 1, unit: String) -> some View {
        HUDSettingSlider(label: label, value: value, bounds: range, step: Int(step), unit: unit)
    }
}

private struct HUDGlowSample: NSViewRepresentable {
    let profile: HUDGlowProfile
    let attached: Bool
    let animate: Bool
    let duration: Double
    let working: Bool

    func makeNSView(context: Context) -> Canvas { Canvas() }
    func updateNSView(_ view: Canvas, context: Context) { view.drawSample(self) }
    static func dismantleNSView(_ view: Canvas, coordinator: ()) { view.ribbon.stop() }

    final class Canvas: NSView {
        let ribbon = HUDLightRibbon()
        private let shell = CAShapeLayer()
        private var sample: HUDGlowSample?
        private var spec: HUDHalo.Spec?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(ribbon.layer)
            shell.fillColor = NSColor.black.cgColor
            layer?.addSublayer(shell)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            if let sample { drawSample(sample) }
        }
        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            needsLayout = true
        }
        func drawSample(_ next: HUDGlowSample) {
            let changed = sample?.working != next.working
            sample = next
            guard bounds.width > 120, bounds.height > 30 else { return }
            let attached = next.attached
            let size = CGSize(width: min(attached ? 232 : 214, bounds.width - 116),
                              height: attached ? 39 : 29)
            let scale = window?.backingScaleFactor ?? 2
            let current = HUDHalo.Spec(size: size, attached: attached, pill: !attached, scale: scale)
            let margin = attached ? HUDHalo.shoulderExtent : HUDHalo.extent
            let rect = CGRect(x: (bounds.width - size.width) / 2, y: attached ? 0 : (bounds.height - size.height) / 2,
                              width: size.width, height: size.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let frame = CGRect(x: rect.minX - margin, y: bounds.height - rect.maxY - HUDHalo.extent,
                               width: size.width + 2 * margin, height: size.height + HUDHalo.extent * (attached ? 1 : 2))
            if spec != current, let image = HUDHalo.maskImage(current) {
                spec = current
                ribbon.place(in: frame, span: size.width, facing: attached ? nil : .top)
                let mask = CALayer()
                mask.frame = ribbon.layer.bounds
                mask.contentsScale = scale
                mask.contents = image
                ribbon.layer.mask = mask
            }
            ribbon.layer.frame = frame
            shell.frame = bounds
            shell.contentsScale = scale
            shell.path = HUDOutline(attached: attached, pill: !attached).path(in: rect)
                .applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)).cgPath
            ribbon.apply(next.profile, animated: next.animate, duration: changed ? next.duration : 0.14)
        }
    }
}

/// The stepped macOS Slider draws one tick for each value. With 100 stops
/// the ticks form a noisy stripe. Quantize the binding and keep keyboard steps.
struct HUDSettingSlider: View {
    let label: String
    @Binding var value: Int
    let bounds: ClosedRange<Int>
    let step: Int
    let unit: String

    private func setValue(_ next: Double) {
        let origin = bounds.lowerBound
        let snapped = origin + Int(((next - Double(origin)) / Double(step)).rounded()) * step
        let next = min(bounds.upperBound, max(origin, snapped))
        if value != next { value = next }
    }

    var body: some View {
        LabeledContent(label) {
            Slider(value: Binding(get: { Double(value) }, set: setValue),
                   in: Double(bounds.lowerBound)...Double(bounds.upperBound))
                .frame(maxWidth: 208)
                .accessibilityLabel(label).accessibilityValue("\(value) \(unit)")
                .accessibilityAdjustableAction { direction in
                    setValue(Double(value + (direction == .increment ? step : -step)))
                }
            Text("\(value) \(unit)").monospacedDigit().frame(width: 64, alignment: .trailing)
        }
    }
}
