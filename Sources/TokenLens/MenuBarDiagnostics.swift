import SwiftUI

/// Synthetic layout cases for limits that the currently signed-in account may not expose.
/// Does not create a store, scan logs, change preferences, or contact a service.
enum MenuBarDiagnostics {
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
                    ForEach(active) { window in CodexQuotaGauge(window: window, now: now, compact: true) }
                }
                Divider()
                HStack(alignment: .top, spacing: 14) {
                    ForEach(pending) { window in CodexQuotaGauge(window: window, now: now, compact: true) }
                }
            }
            .padding(14).frame(width: 340)
            .background(scheme == .dark ? Color(hex: 0x1e1e1e) : .white)
            .environment(\.colorScheme, scheme).environment(\.motionDisabled, true)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            let output = directory.appendingPathComponent(scheme == .dark ? "quota-fixtures.dark.png" : "quota-fixtures.light.png")
            try? data.write(to: output)
            print("wrote \(output.path)")
        }
    }
}
