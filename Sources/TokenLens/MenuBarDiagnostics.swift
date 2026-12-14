import SwiftUI

/// Synthetic layout cases for limits that the currently signed-in account may not expose.
/// Does not create a store, scan logs, change preferences, or contact a service.
enum MenuBarDiagnostics {
    /// A native host also captures the action menu and scrolling overview.
    /// ImageRenderer substitutes placeholders for these AppKit-backed views.
    @MainActor static func capture(_ content: some View, scheme: ColorScheme) -> Data? {
        _ = NSApplication.shared
        // The stand-alone export has no popover or desktop behind it. Supply its
        // background here so exported text can be read on any image viewer.
        let host = NSHostingController(rootView: content
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme))
        let size = host.sizeThatFits(in: CGSize(width: 380, height: 600))
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -16_000, y: -16_000), size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        panel.contentViewController = host
        panel.setContentSize(size)
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        let view = host.view
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }

    @MainActor static func renderQuotaFixtures(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let active = [CodexQuota.Window(id: "primary", usedPercent: 100, minutes: 300, resetsAt: now.addingTimeInterval(3600)),
                      CodexQuota.Window(id: "secondary", usedPercent: 99, minutes: 10080, resetsAt: now.addingTimeInterval(604800))]
        let pending = [CodexQuota.Window(id: "primary", usedPercent: 100, minutes: 300, resetsAt: now.addingTimeInterval(-1)),
                       CodexQuota.Window(id: "secondary", usedPercent: 0, minutes: nil, resetsAt: nil)]
        for scheme in [ColorScheme.light, .dark] {
            let content = VStack(alignment: .leading, spacing: 16) {
                Text("合成布局样本 · 双窗口 / 满额 / 到期 / 缺失重置")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(active) { window in CodexQuotaGauge(window: window, now: now) }
                }
                Divider()
                HStack(alignment: .top, spacing: 14) {
                    ForEach(pending) { window in CodexQuotaGauge(window: window, now: now) }
                }
            }
            .padding(14).frame(width: 340)
            .background(scheme == .dark ? Color(hex: 0x1e1e1e) : .white)
            .environment(\.colorScheme, scheme).environment(\.motionDisabled, true)
            guard let data = try? content.renderedPNG() else { continue }
            let output = directory.appendingPathComponent(scheme == .dark ? "quota-fixtures.dark.png" : "quota-fixtures.light.png")
            try? data.write(to: output)
            print("wrote \(output.path)")
        }
    }
}
