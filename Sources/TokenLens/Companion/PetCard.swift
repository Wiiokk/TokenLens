import SwiftUI

/// The parent page scrolls as a whole, even when several replies arrive at once.
struct PetWaits: View {
    @ObservedObject var m: PetModel

    var body: some View {
        if !m.waits.isEmpty {
            GlassCard(spacing: 8) {
                CardHeader(title: tr("等你回应"), symbol: "bubble.left.and.exclamationmark.bubble.right") {
                    Text("\(m.waits.count)").font(.mono(12, weight: .semibold)).foregroundStyle(PetInk.amber)
                }
                ForEach(m.waits) { wait in
                    Divider()
                    HStack(spacing: 10) {
                        Button {
                            m.openAnswer(wait)
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(PetInk.amber).frame(width: 6, height: 6)
                                Text(wait.client.rawValue).fontWeight(.medium)
                                Text(wait.since, style: .time).font(.mono(11)).foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text(wait.destination.codexURL == nil ? tr("查看会话") : tr("回到对话"))
                                Image(systemName: "arrow.up.right")
                            }
                            .frame(minHeight: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if wait.destination.codexURL != nil {
                            Button {
                                if !m.test { m.store.acknowledgeCodexWait(wait) }
                            } label: {
                                Image(systemName: "checkmark.circle")
                            }
                            .buttonStyle(LensActionStyle()).controlSize(.small)
                            .accessibilityLabel(tr("标记提醒已处理"))
                            .help(tr("仅在 Token Lens 中标记提醒，不会代你回答或授权"))
                        }
                    }
                }
            }
            .privacySensitive()
        }
    }
}

struct PetPantry: View {
    @ObservedObject var m: PetModel

    var body: some View {
        GlassCard(spacing: 12) {
            CardHeader(title: tr("投喂"), symbol: "fork.knife") {
                Text(tr("饱腹 \(m.fullness)%")).font(.mono(11, weight: .medium))
                MeterBar(fraction: Double(m.fullness) / 100, color: PetInk.accent)
                    .frame(width: 68).accessibilityHidden(true)
                Label(m.mood, systemImage: "heart.fill").font(.caption).foregroundStyle(PetInk.coral)
            }
            // Keep all six snacks aligned in either one row or two complete rows.
            ViewThatFits(in: .horizontal) {
                snacks(columns: 6).frame(minWidth: 6 * 74 + 5 * 8)
                snacks(columns: 3)
            }
        }
    }

    private func snacks(columns: Int) -> some View {
        let favorite = m.favoriteSnack.id
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(PetSnack.pantry) { item in
                let selected = item.id == m.lastTreat
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                Button {
                    m.snack(item.id)
                } label: {
                    VStack(spacing: 5) {
                        Image(nsImage: m.atlas.thumbnail(item.id)).resizable().scaledToFit()
                            .frame(width: 62, height: 62).accessibilityHidden(true)
                        Text(item.label).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.vertical, 8).frame(maxWidth: .infinity)
                    .background(selected ? PetInk.soft : PetInk.card, in: shape)
                    .overlay(shape.strokeBorder(selected ? PetInk.accent : .primary.opacity(0.07)))
                    .overlay(alignment: .topTrailing) {
                        if item.id == favorite {
                            Image(systemName: "heart.fill").font(.caption2)
                                .foregroundStyle(PetInk.coral).padding(6)
                        }
                    }
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.id == favorite ? tr("投喂\(item.label)，当前最爱") : tr("投喂\(item.label)"))
                .help(tr("投喂\(item.label)"))
            }
        }
    }
}

struct PetLensPage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    PetHeading(tr("今日用量"), m.store.scope.label)
                    if p.lens {
                        Button { m.refreshRequested() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(m.loading || m.test)
                        .accessibilityLabel(tr("刷新记录"))
                        .help(m.loading ? tr("刷新中") : tr("刷新本机记录"))
                    }
                    Button(tr("打开控制台")) { m.showDashboard() }.fixedSize()
                }
                .buttonStyle(LensActionStyle())
                PetWaits(m: m)
                if p.lens {
                    PetStatsView(stats: m.data)
                } else {
                    GlassCard {
                        CardHeader(title: tr("已隐藏用量和额度"), symbol: "eye.slash") {
                            Button(tr("显示")) { p.lens = true }.buttonStyle(LensActionStyle())
                        }
                    }
                }
            }
            .padding(2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
