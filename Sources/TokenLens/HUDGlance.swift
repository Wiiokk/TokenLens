import SwiftUI

/// A measured or explicitly estimated reading, never inferred from the
/// receipt waveform. The ring and number are driven by the very same value.
struct HUDQuotaFace: View {
    let title: String
    let label: String
    let percent: Double?
    let reset: Date?
    let countdown: Bool
    var warningBasis: Double?
    var icon = "gauge.with.dots.needle.50percent"

    private var ink: Color {
        guard let value = warningBasis ?? percent else { return .secondary }
        return value <= 10 ? Palette.critical : value <= 30 ? Palette.warning : Palette.accent
    }

    var body: some View {
        HStack(spacing: 10) {
            if let percent {
                let ink = ink
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(center.x, center.y) - 1.2
                    let progress = min(1, max(0, percent / 100))
                    for i in 0..<36 {
                        let angle = Angle.degrees(-90 + Double(i) * 10).radians
                        let u = cos(angle), v = sin(angle)
                        let length = i.isMultiple(of: 3) ? 5.5 : 4
                        var path = Path()
                        path.move(to: CGPoint(x: center.x + u * radius, y: center.y + v * radius))
                        path.addLine(to: CGPoint(x: center.x + u * (radius - length), y: center.y + v * (radius - length)))
                        let opacity = min(1, max(0, progress * 36 - Double(i)))
                        context.stroke(path, with: .color(opacity > 0 ? ink.opacity(0.35 + opacity * 0.65) : .secondary.opacity(0.21)),
                                       style: .init(lineWidth: 1.9, lineCap: .round))
                    }
                }
                .frame(width: 45, height: 45)
                .overlay { Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(ink) }
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                Text(label).font(.system(size: 18.5, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(height: 20).foregroundStyle((warningBasis ?? percent ?? 100) <= 30 ? ink : .primary)
                if let reset {
                    HStack(spacing: 3) {
                        Image(systemName: "clock.arrow.circlepath")
                        if countdown { Text(reset, style: .relative) }
                        else { Text(Fmt.quotaResetText(reset)) }
                    }.font(.mono(10)).monospacedDigit().foregroundStyle(.secondary).help(Fmt.quotaResetText(reset))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .minimumScaleFactor(0.76).lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("重置"))
    }
}

struct HUDGlanceSessions: View {
    let item: HUDItem
    let options: HUDOptions
    let store: UsageStore
    let recent: [HUDRecentSession]
    let loaded: Bool
    let conserving: Bool
    var detailed = false
    let open: (ConsentSession) -> Void
    @ViewState private var order: [ConsentSession] = []
    @ViewState private var page = 0

    private struct Row: Identifiable {
        let id: ConsentSession
        let project: String
        let date: Date
        let info: String
        let tint: Color
        let priority: Int
    }

    /// Order active peers once per glance. A receipt in another session must
    /// not change what is underneath the pointer. Waiting items stay first.
    private var entries: [Row] {
        var seen = Set<ConsentSession>()
        var result: [Row] = []
        let signals = options.filter == .waiting ? item.waiting :
            item.waiting + item.active.filter { $0.phase != .waiting }
        for signal in signals where seen.insert(signal.destination).inserted {
            let waiting = signal.phase == .waiting
            result.append(Row(id: signal.destination, project: signal.displayName, date: signal.since,
                              info: signal.phase.label, tint: waiting ? .orange : .teal, priority: waiting ? 0 : 1))
        }
        if options.filter == .all {
            for reply in item.replies where seen.insert(reply.destination).inserted {
                result.append(Row(id: reply.destination, project: reply.project, date: reply.date, info: reply.label,
                                  tint: reply.outcome == .completed ? .blue : .red, priority: 2))
            }
            for row in recent where seen.insert(row.destination).inserted {
                result.append(Row(id: row.destination, project: row.project, date: row.date,
                                  info: Fmt.tokens(row.tokens) + " tok", tint: .secondary, priority: 3))
            }
        }
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return result.sorted { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            return (positions[a.id] ?? Int.max) < (positions[b.id] ?? Int.max)
        }
    }

    var body: some View {
        let rows = entries
        GeometryReader { proxy in
            let rowHeight: CGFloat = detailed ? 43 : options.compact ? 28 : 30
            let limit = max(1, Int((proxy.size.height - 26) / rowHeight))
            let pages = max(1, (rows.count + limit - 1) / limit)
            let index = min(page, pages - 1)
            let visible = rows.dropFirst(index * limit).prefix(limit)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: Page.sessions.symbol).foregroundStyle(Palette.accent)
                    Text(options.filter == .all ? Page.sessions.title : options.filter.label)
                        .fontWeight(.semibold)
                    Text(item.active.isEmpty && item.replies.isEmpty && !rows.isEmpty ? tr("最近会话") : item.summary)
                        .foregroundStyle(.secondary).font(.system(size: 10.5))
                    Spacer(minLength: 3)
                    if pages > 1 {
                        Button { page = max(0, index - 1) } label: {
                            Image(systemName: "chevron.left").frame(width: 22, height: 22).contentShape(Rectangle())
                        }.disabled(index == 0).accessibilityLabel(tr("上一页"))
                        Text("\(index + 1) / \(pages)").font(.mono(10)).foregroundStyle(.secondary)
                        Button { page = min(pages - 1, index + 1) } label: {
                            Image(systemName: "chevron.right").frame(width: 22, height: 22).contentShape(Rectangle())
                        }.disabled(index + 1 == pages).accessibilityLabel(tr("下一页"))
                    }
                }.padding(.horizontal, 5).buttonStyle(.plain).font(.system(size: 12.5)).frame(height: 24)
                if rows.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: "moon.zzz")
                        Text(options.filter == .all ? (!loaded ? tr("正在读取") : tr("暂无会话记录")) :
                             options.filter == .waiting ? tr("暂无待确认请求") : tr("暂无运行中的会话"))
                    }.foregroundStyle(.secondary).font(.callout)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(visible) { entry in
                        HStack(spacing: 5) {
                            line(entry)
                            if detailed {
                                CodexThreadButton(destination: entry.id, compact: true, pill: true)
                                if let reply = item.replies.first(where: { $0.destination == entry.id }) {
                                    Button { store.replies.dismiss(reply) } label: {
                                        Image(systemName: "checkmark.circle").frame(width: 22, height: 22)
                                    }.buttonStyle(.plain).help(tr("标为已读")).accessibilityLabel(tr("标为已读"))
                                }
                            }
                        }.frame(height: rowHeight)
                    }
                }
            }
            .lineLimit(1)
            .onChange(of: rows.map(\.id), initial: true) { _, ids in
                if order != ids { order = ids }
            }
            .onChange(of: pages) { page = min(page, pages - 1) }
        }
    }

    private func line(_ entry: Row) -> some View {
        let known = options.hideNames ? "" : store.sessionTitle(entry.id.ledgerID)
        let title = options.hideNames ? entry.id.client.short :
            known == tr("未命名会话") && !entry.project.isEmpty ? entry.project : known
        return Button { open(entry.id) } label: {
            HStack(spacing: 8) {
                Circle().fill(entry.tint).frame(width: 6, height: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12, weight: .medium)).truncationMode(.middle)
                    if detailed {
                        let detail = options.hideNames || entry.project.isEmpty || title == entry.project
                            ? entry.id.client.short : entry.id.client.short + " · " + entry.project
                        Text(detail).font(.mono(10)).foregroundStyle(.secondary).truncationMode(.middle)
                    }
                }
                if !detailed && !options.hideNames && !options.compact && !entry.project.isEmpty && title != entry.project {
                    Text(entry.project).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .truncationMode(.middle).frame(maxWidth: 95, alignment: .leading).layoutPriority(-1)
                }
                Spacer(minLength: 0)
                Text(entry.info).font(.mono(10.5, weight: .medium)).foregroundStyle(entry.tint).layoutPriority(1)
                Group {
                    if entry.priority < 2 && !conserving { Text(entry.date, style: .timer) }
                    else { Text(entry.date, style: .relative) }
                }.font(.mono(10.5)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing).minimumScaleFactor(0.78)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 7).contentShape(Rectangle())
        }.buttonStyle(HUDSessionStyle())
    }
}
