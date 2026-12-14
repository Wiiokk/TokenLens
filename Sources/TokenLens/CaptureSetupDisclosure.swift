import SwiftUI

/// The full instructions keep their final line breaks. Only the visible height participates
/// in layout, so the card, its following buttons, and the next grid row advance together.
struct CaptureSetupReveal: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = content.sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: natural.width, height: natural.height * min(1, max(0, fraction)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: nil))
    }
}

struct CaptureSetupDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    configuration.label
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? tr("已展开") : tr("已收起"))

            CaptureSetupReveal(fraction: configuration.isExpanded ? 1 : 0) {
                configuration.content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 14)
                    .padding(.top, 6)
                    .allowsHitTesting(configuration.isExpanded)
                    .disabled(!configuration.isExpanded)
                    .accessibilityHidden(!configuration.isExpanded)
                    // Text selection and native links keep their final geometry during the reveal.
                    .transaction { transaction in
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
            }
            .clipped()
        }
        .interactionMotion(value: configuration.isExpanded)
    }
}
