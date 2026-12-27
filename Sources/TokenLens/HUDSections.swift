import SwiftUI

/// Keep target positions independent of refreshed values and current alerts.
/// In particular, switching providers never shifts the buttons sideways.
enum HUDSection: String, CaseIterable, Identifiable {
    case glance, quota, burn, pace, tokens, cost, activity, tasks, sessions
    var id: Self { self }
    var metric: HUDMetric? { HUDMetric(rawValue: rawValue) }

    var title: String {
        switch self {
        case .glance: tr("速览")
        case .tasks: AgentSection.inbox.title
        case .sessions: AgentSection.sessions.title
        case .activity: AgentSection.metrics.title
        default: metric?.label ?? ""
        }
    }

    var symbol: String {
        switch self {
        case .glance: "rectangle.3.group"
        case .quota: "gauge.with.dots.needle.67percent"
        case .burn: "flame"
        case .pace: "waveform.path.ecg"
        case .tokens: "chart.bar.fill"
        case .cost: "banknote"
        case .activity: "calendar"
        case .tasks: "checklist"
        case .sessions: Page.sessions.symbol
        }
    }
    var group: Int {
        switch self {
        case .glance: 0
        case .quota, .burn: 1
        case .pace, .tokens, .cost, .activity: 2
        case .sessions, .tasks: 3
        }
    }

    static func sections(options: HUDOptions) -> [Self] {
        allCases.filter { page in
            switch page {
            case .glance, .quota, .burn: true
            case .tasks, .sessions: options.chrome.showSessions
            case .pace, .tokens, .cost, .activity: options.chrome.showUsage
            }
        }
    }
}

struct HUDSectionBar: View {
    let sections: [HUDSection]
    let selected: HUDSection
    let item: HUDItem
    let motion: Bool
    let choose: (HUDSection) -> Void
    @Namespace private var focus

    private func marked(_ page: HUDSection) -> Bool {
        if page == .sessions { return !item.replies.isEmpty }
        if page == .tasks { return !item.waiting.isEmpty }
        return false
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(selected.title).font(.system(size: 12, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(sections) { page in
                if sections.first(where: { $0.group == page.group }) == page, page != .glance {
                    Divider().frame(height: 13).padding(.horizontal, 1)
                }
                Button { choose(page) } label: {
                    Image(systemName: page.symbol)
                        .font(.system(size: 13, weight: selected == page ? .semibold : .medium))
                        .foregroundStyle(selected == page ? Palette.accent : .primary.opacity(0.78))
                        .frame(width: 30, height: 26)
                        .background {
                            if selected == page {
                                RoundedRectangle(cornerRadius: 9).fill(Palette.accent.opacity(0.14))
                                    .overlay(RoundedRectangle(cornerRadius: 9)
                                        .strokeBorder(Palette.accent.opacity(0.22), lineWidth: 0.6))
                                    .matchedGeometryEffect(id: "section", in: focus)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if marked(page) {
                                Circle().fill(page == .tasks ? Palette.warning : Palette.accent)
                                    .frame(width: 5, height: 5).padding(2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(HUDSessionStyle())
                .accessibilityLabel(page.title).accessibilityAddTraits(selected == page ? .isSelected : [])
                .help(page.title)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 28)
        .animation(motion ? .smooth(duration: 0.19) : nil, value: selected)
    }
}
