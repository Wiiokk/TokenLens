import SwiftUI

/// These are alternate descriptions of *one* state, not steps in a progress
/// bar. Only the provider decides whether it has enough evidence to forecast.
struct QuotaSamplingHint: View {
    enum Kind: CaseIterable {
        case codex, claude, antigravity

        var messages: [String] {
            switch self {
            case .codex: ["正在积累样本", "对照请求与实测", "以实测剩余为准", "样本充足后估算"]
            case .claude: ["正在积累样本", "观察窗口用量", "以实测剩余为准", "等待更多读数"]
            case .antigravity: ["正在积累样本", "观察本轮消耗", "以实测剩余为准", "等待更多读数"]
            }
        }
    }

    static let interval: Duration = .seconds(12)
    let kind: Kind
    let compact: Bool
    @ViewState private var index = 0
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        let messages = kind.messages
        // AppKit can report a background scene even for a visible popover.
        // The view task follows the lifetime of this hint instead.
        let paused = disabled || voiceOver
        HStack(spacing: compact ? 4 : 6) {
            HStack(spacing: 2) {
                ForEach(messages.indices, id: \.self) { position in
                    Capsule()
                        .fill(position == index ? Color.accentColor : Color.secondary.opacity(0.35))
                        .frame(width: position == index ? 6 : 3, height: 3)
                }
            }
            .fixedSize()
            .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                Text(messages[index])
                    .font(.system(size: compact ? 10 : 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.88)
                    .id(index)
                    .transition(.opacity)
            }
        }
        .frame(height: 18, alignment: .leading)
        .transition(.opacity)
        // A refresh of the ledger or a new snapshot must not rewind the clock.
        .task(id: paused) {
            guard !paused else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: Self.interval, tolerance: .milliseconds(250)) }
                catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeInOut(duration: 0.4)) {
                    index = (index + 1) % messages.count
                }
            }
        }
    }
}

extension View {
    /// Attach to the stable container, so removal fades too. Only the hint
    /// and its replacement participate, never the gauge or the parent card.
    func quotaSamplingTransition(active: Bool) -> some View {
        modifier(QuotaSamplingTransition(active: active))
    }
}

private struct QuotaSamplingTransition: ViewModifier {
    let active: Bool
    @Environment(\.motionDisabled) private var disabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    func body(content: Content) -> some View {
        content.animation(disabled || reduced ? nil : .easeInOut(duration: 0.36), value: active)
    }
}
