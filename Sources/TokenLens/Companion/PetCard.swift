import SwiftUI

private let pineInk = Color.primary
private let greenInk = PetInk.accent
private let sageText = Color.secondary
private let lightJade = PetInk.soft

struct PetWaits: View {
    private static let rowHeight: CGFloat = 48
    private static let gap: CGFloat = 6

    static func height(for count: Int) -> CGFloat {
        let visible = CGFloat(min(2, max(0, count)))
        return visible * rowHeight + max(0, visible - 1) * gap
    }

    @ObservedObject var m: PetModel
    var body: some View {
        if !m.waits.isEmpty {
            ScrollView {
                VStack(spacing: Self.gap) {
                    ForEach(m.waits) { wait in
                        HStack(spacing: 7) {
                            Button {
                                m.openAnswer(wait)
                            } label: {
                                Image(systemName: "questionmark.bubble.fill").font(.system(size: 17))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("等你回应 · " + wait.client.rawValue).font(
                                        .system(size: 12, weight: .semibold))
                                    Text(
                                        wait.since.formatted(date: .omitted, time: .shortened)
                                            + (wait.destination.codexURL == nil ? "  查看会话" : "  回到对话")
                                    ).font(.system(size: 11))
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }.contentShape(Rectangle()).buttonStyle(.plain)
                            if wait.destination.codexURL != nil {
                                Divider().frame(height: 21)
                                Button {
                                    if !m.test { m.store.acknowledgeCodexWait(wait) }
                                } label: {
                                    Image(systemName: "checkmark.circle").font(.system(size: 16)).padding(3)
                                }.buttonStyle(.plain).help("在 Token Lens 中标记本次提醒已处理，不会代你回答或授权")
                            }
                        }.padding(.horizontal, 11).frame(height: Self.rowHeight)
                            .foregroundStyle(PetInk.amber).background(
                                PetInk.amber.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }.scrollBounceBehavior(.basedOnSize).frame(height: Self.height(for: m.waits.count))
        }
    }
}
struct PetCard: View {
    private static let width: CGFloat = 328
    private static let inset: CGFloat = 16
    private static let gap: CGFloat = 12
    private static let headerHeight: CGFloat = 41
    private static let bodyHeight: CGFloat = 260
    private static let footerHeight: CGFloat = 34

    /// AppKit must reserve enough space before a new wait arrives. Further waits scroll in place.
    static func size(waitCount: Int) -> NSSize {
        let content = headerHeight + bodyHeight + footerHeight + PetWaits.height(for: waitCount)
        return NSSize(width: width + 2 * inset, height: content + 2 * inset + (waitCount > 0 ? 3 : 2) * gap)
    }

    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    @ViewState var feeding = false
    var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            HStack(spacing: 9) {
                Image(nsImage: m.atlas.thumbnail("face")).resizable().scaledToFit()
                    .frame(width: Self.headerHeight, height: Self.headerHeight).background(lightJade, in: Circle()).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("小绫").font(.system(size: 17, weight: .bold))
                        Text(m.mood).font(.system(size: 10, weight: .semibold, design: .rounded)).padding(
                            .horizontal, 6
                        ).padding(.vertical, 2).background(lightJade, in: Capsule())
                        Text("·  Token Lens").font(.system(size: 11)).foregroundStyle(sageText)
                    }
                    Text(m.tip.isEmpty ? (feeding ? m.craving : m.status) : m.tip)
                        .font(.system(size: 11.5)).foregroundStyle(sageText).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 3)
                Button {
                    m.refreshRequested()
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 25, height: 30)
                }.disabled(m.loading || m.test || !p.lens).help("刷新本机记录")
                Button {
                    m.openPage(4)
                } label: {
                    Image(systemName: "gearshape").frame(width: 23, height: 30)
                }.help("陪伴偏好")
            }.buttonStyle(.plain).frame(height: Self.headerHeight)
            if !m.waits.isEmpty { PetWaits(m: m) }
            Group {
                if feeding {
                    PetPantry(m: m)
                } else if p.lens {
                    PetStatsView(stats: m.data)
                } else {
                    Button("显示用量与额度") { p.lens = true }.buttonStyle(LingButton())
                }
            }.frame(width: Self.width, height: Self.bodyHeight, alignment: .center)
            HStack(spacing: 8) {
                Button {
                    m.tap()
                } label: {
                    Label("摸摸", systemImage: "hand.tap.fill")
                }
                Button {
                    feeding.toggle()
                } label: {
                    Label(
                        feeding ? "用量" : "投喂",
                        systemImage: feeding ? "chart.bar.fill" : "takeoutbag.and.cup.and.straw.fill")
                }.buttonStyle(LingButton(primary: true))
                Button {
                    m.openPage(3)
                } label: {
                    Text("日常")
                }
                Spacer(minLength: 0)
                Button {
                    m.showDashboard()
                } label: {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 19)).frame(width: 29, height: 30)
                }.buttonStyle(.plain).help("打开 Token Lens 看完整明细")
            }.buttonStyle(LingButton()).frame(height: Self.footerHeight)
        }.frame(width: Self.width).padding(Self.inset)
            .background(.regularMaterial).foregroundStyle(pineInk).tint(greenInk)
            .environment(m.store.settings)
            .environment(m.store)
            .preferredColorScheme(m.store.settings.theme.scheme)
    }
}

struct PetPantry: View {
    @ObservedObject var m: PetModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("饱腹 \(m.fullness)%", systemImage: "fork.knife")
                ProgressView(value: Double(m.fullness), total: 100).frame(width: 79)
                Spacer()
                Label(m.mood, systemImage: "heart.fill").foregroundStyle(PetInk.coral)
            }.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                ForEach(PetSnack.pantry) { food in
                    Button {
                        m.snack(food.id)
                    } label: {
                        VStack(spacing: 3) {
                            Image(nsImage: m.atlas.thumbnail(food.id)).resizable()
                                .scaledToFit().frame(height: 73)
                            Text(food.label).font(.system(size: 12, weight: .medium))
                        }.frame(maxWidth: .infinity).padding(.vertical, 7)
                            .background(
                                food.id == m.lastTreat ? lightJade : PetInk.card, in: RoundedRectangle(cornerRadius: 14)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(greenInk.opacity(0.10)))
                            .overlay(alignment: .topTrailing) {
                                if food.id == m.favoriteSnack.id {
                                    Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(
                                        PetInk.coral
                                    ).padding(7)
                                }
                            }
                    }.buttonStyle(.plain).help("投喂" + food.label)
                }
            }
        }
    }
}
struct PetLensPage: View {
    @ObservedObject var m: PetModel
    @ObservedObject var p: PetPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PetHeading("今日用量", "与控制台同步数据来源")
                Button("打开控制台") { m.showDashboard() }.buttonStyle(LingButton(primary: true))
            }
            ScrollView {
                VStack(spacing: 10) {
                    PetWaits(m: m)
                    if p.lens {
                        PetStatsView(stats: m.data).padding(16).frame(maxWidth: .infinity)
                            .lensSurface(in: RoundedRectangle(cornerRadius: 16))
                        HStack {
                            Text("用量含缓存，剩余额度按各窗口独立显示。").font(.system(size: 11)).foregroundStyle(sageText)
                            Spacer()
                            Button(m.loading ? "刷新中" : "刷新记录") { m.refreshRequested() }.disabled(m.loading)
                                .buttonStyle(LingButton())
                        }
                    } else {
                        Button("显示用量与额度") { p.lens = true }.buttonStyle(LingButton(primary: true))
                    }
                }
            }.scrollBounceBehavior(.basedOnSize)
        }
    }
}
