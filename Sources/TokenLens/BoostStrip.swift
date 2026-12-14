import SwiftUI

enum BoostStyle {
    static let shift = Animation.timingCurve(0.22, 0.78, 0.26, 1, duration: 0.34)
    static let change = AnyTransition.offset(y: 9).combined(with: .opacity)
    static let regular = AnyTransition.offset(y: -9).combined(with: .opacity)
    static let tint = Color(light: 0xAF4D05, dark: 0xFFAD54)
    static let amber = Color(hex: 0xF08826)
    static let accent = Color(light: 0xB65006, dark: 0xF08826)
}

struct BoostSwitch: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.pixelLength) private var pixel

    var body: some View {
        let on = store.boost.enabled
        Button { store.boost.toggle(in: store) } label: {
            HStack(spacing: 4) {
                Image(systemName: on ? "bolt.fill" : "bolt")
                    .contentTransition(.symbolEffect(.replace))
                Text("Boost").font(.mono(11, weight: .semibold))
            }
            .fixedSize()
            .padding(.horizontal, 10).frame(height: 23)
            .foregroundStyle(on ? BoostStyle.tint : Color.primary)
            .background(on ? BoostStyle.amber.opacity(0.17) : Color.primary.opacity(0.055), in: Capsule())
            .overlay(Capsule().strokeBorder(BoostStyle.amber.opacity(on ? 0.6 : 0), lineWidth: pixel))
            .contentShape(Capsule())
            .animation(disabled || reduced ? nil : .smooth(duration: 0.3), value: on)
        }
        .buttonStyle(.plain)
        .background(BoostWave(on: on, animated: !reduced && !disabled))
        .help(on ? "停止本次 Boost 计数" : "开启 Boost，日志写入后立即累计新请求的 Token")
        .accessibilityLabel("Boost 实时计数")
        .accessibilityValue(on ? "已开启" : "已关闭")
    }
}

struct BoostStrip: View {
    @Environment(UsageStore.self) private var store

    var body: some View {
        let boost = store.boost
        let value = boost.readout
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("本次新增")
                    if let start = boost.started {
                        Text(start, format: .dateTime.hour().minute().second())
                        Text("起")
                    }
                }.font(.mono(9.5)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    RollingNumber("+" + Fmt.exact(value.tokens), value: Double(value.tokens), counting: { "+" + Fmt.exact(Int($0.rounded())) })
                        .font(.mono(16, weight: .semibold)).foregroundStyle(BoostStyle.tint)
                        .lineLimit(1).minimumScaleFactor(0.66)
                    Text("Token").font(.mono(10)).foregroundStyle(.secondary)
                }
            }.frame(width: 185, alignment: .leading)
            Divider().frame(height: 26)
            VStack(alignment: .leading, spacing: 3) {
                if let last = value.latest {
                    HStack(spacing: 6) {
                        Text("最近请求")
                        RollingNumber("+" + Fmt.exact(last.tokens), value: Double(last.tokens), counting: { "+" + Fmt.exact(Int($0.rounded())) }).foregroundStyle(BoostStyle.tint)
                        Text(last.date, format: .dateTime.hour().minute().second())
                    }.font(.mono(10, weight: .medium))
                    Text(last.project + " · " + Fmt.exact(value.requests) + " 次请求")
                        .font(.mono(10)).foregroundStyle(.secondary).truncationMode(.middle)
                } else {
                    Text("等待新请求").font(.mono(11, weight: .medium))
                    Text("按日志写入更新").font(.mono(10)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if boost.conserving {
                Image(systemName: "leaf.fill").foregroundStyle(.secondary).help("节能刷新").accessibilityLabel("节能刷新")
            }
            BoostProjectMenu(recent: value.latest?.project)
        }
        .environment(\.boostCounting, true)
        .help("只累计开启以来、当前来源的实测请求。日志写入后更新数字，图表最快每秒同步一次。归档和压缩日志随常规扫描更新。")
    }
}

/// Keep the project picker independent of the rapidly changing token count.
private struct BoostProjectMenu: View {
    let recent: String?
    @Environment(UsageStore.self) private var store

    var body: some View {
        let boost = store.boost
        Menu {
            Picker("跟踪项目", selection: Binding(get: { boost.project }, set: { boost.select($0) })) {
                Text("全部项目").tag(String?.none)
                ForEach(availableProjects, id: \.self) { project in
                    Text(project).tag(Optional(project))
                }
            }.pickerStyle(.inline)
        } label: {
            Label(boost.project ?? "全部项目", systemImage: "folder")
                .lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 85, idealWidth: 112, maxWidth: 141)
        .help("跟踪指定项目，本次计数从开启 Boost 或切换来源时开始")
    }

    private var availableProjects: [String] {
        var names = Set(store.snapshot.projects.map(\.name))
        if let active = store.boost.project { names.insert(active) }
        if let recent { names.insert(recent) }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Only keep the low-latency file descriptors while the readout can be seen.
/// Switching to an editor beside Token Lens still lets the user watch the numbers.
struct BoostVisibility: NSViewRepresentable {
    let monitor: BoostMonitor
    func makeNSView(context: Context) -> Sensor { Sensor(monitor) }
    func updateNSView(_ view: Sensor, context: Context) {}

    final class Sensor: NSView {
        weak var monitor: BoostMonitor?
        init(_ monitor: BoostMonitor) {
            self.monitor = monitor
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                center.addObserver(self, selector: #selector(sync), name: NSWindow.didChangeOcclusionStateNotification, object: window)
                center.addObserver(self, selector: #selector(powerChanged(_:)), name: .NSProcessInfoPowerStateDidChange, object: nil)
                center.addObserver(self, selector: #selector(powerChanged(_:)), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
            }
            sync()
        }
        override func viewDidHide() { super.viewDidHide(); sync() }
        override func viewDidUnhide() { super.viewDidUnhide(); sync() }
        @objc nonisolated private func powerChanged(_ notification: Notification) {
            Task { @MainActor [weak self] in self?.sync() }
        }
        @objc private func sync() {
            let process = ProcessInfo.processInfo
            let hot = process.thermalState == .critical || process.thermalState == .serious
            let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
            monitor?.setVisibility(visible, conserving: hot || process.isLowPowerModeEnabled)
        }
    }
}
