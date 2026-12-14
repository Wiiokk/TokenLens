import SwiftUI

/// Occupies the same slot as the release notes so the window and its
/// cancellation button stay in place throughout the download.
struct UpdateTransferView: View {
    let transfer: UpdateClient.Transfer
    let total: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var progress: UpdateProgress {
        switch transfer {
        case .downloading(let sample): sample
        case .verifying: UpdateProgress(received: total, total: total, bytesPerSecond: nil)
        }
    }

    private var status: String {
        if case .verifying = transfer { return tr("正在校验签名和安装包") }
        if progress.received == 0 { return tr("正在连接 GitHub…") }
        if progress.received == total { return tr("正在准备验证…") }
        if progress.bytesPerSecond == 0 { return tr("等待网络传输…") }
        guard let seconds = progress.remainingSeconds else { return tr("正在估算剩余时间…") }
        if seconds < 60 { return tr("还需约 \(seconds) 秒") }
        if seconds >= 600 { return tr("还需约 \(Fmt.duration(Double(seconds)))") }
        let rounded = ((seconds + 2) / 5) * 5
        return rounded % 60 == 0 ? tr("还需约 \(rounded / 60) 分钟") : tr("还需约 \(rounded / 60) 分 \(rounded % 60) 秒")
    }

    static func bytes(_ value: Double, speed: Bool = false) -> String {
        if value < 1000 { return "\(Int(value)) B" }
        let mb = value >= 1_000_000
        let amount = value / (mb ? 1_000_000 : 1_000)
        let digits = speed || !mb ? 1 : 2
        return amount.formatted(.number.precision(.fractionLength(digits))) + (mb ? " MB" : " KB")
    }

    var body: some View {
        let sample = progress
        let percent = sample.percent
        VStack(spacing: 7) {
            HStack(alignment: .center) {
                Text("\(percent)%")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Spacer()
                if sample.received == total {
                    Label(tr("下载完成"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down").fontWeight(.bold)
                        Text(sample.bytesPerSecond.map { Self.bytes($0, speed: true) + "/s" } ?? "— KB/s")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor.mix(with: scheme == .dark ? .white : .black,
                                                          by: scheme == .dark ? 0.33 : 0.20))
                    .padding(.horizontal, 9).frame(height: 23)
                    .background(.tint.opacity(0.10), in: Capsule())
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(tr("下载速度"))
                    .accessibilityValue(sample.bytesPerSecond.map { Self.bytes($0, speed: true) + "/s" } ?? tr("等待传输"))
                }
            }
            .frame(height: 28)
            ProgressView(value: sample.fraction)
                .progressViewStyle(TransferBar())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: sample.fraction)
                .accessibilityLabel(tr("下载进度"))
                .accessibilityValue("\(percent)%")
            HStack {
                Text(Self.bytes(Double(sample.received)) + " / " + Self.bytes(Double(total)))
                Spacer()
                Text(status)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .monospacedDigit()
    }
}

/// Keep the accent visible even while another window is key. SwiftUI's
/// default macOS linear bar turns gray as soon as the panel loses focus.
private struct TransferBar: ProgressViewStyle {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geometry in
            Capsule()
                .fill(.primary.opacity(0.08))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.accentColor.gradient)
                        .frame(width: geometry.size.width * (configuration.fractionCompleted ?? 0))
                }
                .overlay { Capsule().strokeBorder(.primary.opacity(differentiate ? 0.45 : 0.08), lineWidth: 0.5) }
        }
        .frame(height: 8)
    }
}
