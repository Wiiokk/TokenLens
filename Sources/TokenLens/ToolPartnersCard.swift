import SwiftUI

private extension ExecutionActivityKind {
    var axisLabel: String {
        switch self {
        case .command: tr("命令")
        case .edit: tr("编辑")
        case .connector: tr("连接器")
        case .agent: tr("代理")
        case .other: tr("其他")
        default: label
        }
    }
}

struct ToolPartnersCard: View {
    let snapshot: ExecutionSnapshot
    @ViewState private var parallel = false
    @ViewState private var selected: ToolPair?

    var body: some View {
        let partners = snapshot.partners
        let cells = parallel ? partners.overlapping : partners.together
        let peak = cells.values.map(\.count).max() ?? 0
        GlassCard(padding: 14, spacing: 12) {
            HStack {
                Label(tr("工具搭档"), systemImage: "square.grid.3x3")
                    .font(.headline)
                Spacer()
                GlassSegments(tr("统计方式"), selection: $parallel, values: [false, true]) { $0 ? tr("同时执行") : tr("同一轮次") }
                    .frame(width: 174)
                    .interactionMotion(value: parallel)
            }
            if partners.kinds.count < 2 {
                EmptyHint(text: tr("当前范围的轮次缺少两种工具类别"))
            } else {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        Text(tr("轮数")).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                        ForEach(partners.kinds) { kind in
                            Text(kind.axisLabel).frame(maxWidth: .infinity).lineLimit(1).help(kind.label)
                        }
                    }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(partners.kinds) { a in
                        GridRow {
                            Text(a.axisLabel).font(.caption.weight(.medium)).lineLimit(1).padding(.trailing, 6)
                            ForEach(partners.kinds) { b in
                                if let pair = ToolPair(a, b) {
                                    cell(pair, count: cells[pair]?.count ?? 0, peak: peak)
                                } else {
                                    Text("—").font(.caption).foregroundStyle(.tertiary)
                                        .frame(maxWidth: .infinity, minHeight: 23).accessibilityHidden(true)
                                }
                            }
                        }
                    }
                }
                RollingNumber(parallel
                     ? tr("可比较起止时间的轮次 ") + Fmt.exact(partners.timedTurns)
                     : tr("含工具的轮次 ") + Fmt.exact(partners.toolTurns))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .lensSheet(item: $selected) { pair in
            ToolPairTurnsSheet(snapshot: snapshot, pair: pair, parallel: parallel)
        }
    }

    private func cell(_ pair: ToolPair, count: Int, peak: Int) -> some View {
        let strength = sqrt(Double(count) / Double(max(1, peak)))
        let label = pair.first.label + " × " + pair.second.label + "，" + String(count) + tr(" 轮")
        return Button { selected = pair } label: {
            RollingNumber(count > 0 ? Fmt.exact(count) : "0", value: Double(count))
                .font(.mono(11, weight: count > 0 ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(count > 0 ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 23)
                .background(count == 0 ? Color.secondary.opacity(0.07) : Palette.accent.opacity(0.12 + 0.44 * strength),
                            in: RoundedRectangle(cornerRadius: 4))
        }.buttonStyle(.plain).disabled(count == 0).accessibilityLabel(label).help(label)
    }
}

private struct ToolPairTurnsSheet: View {
    let snapshot: ExecutionSnapshot
    let pair: ToolPair
    let parallel: Bool
    @Environment(\.dismiss) private var dismiss
    @ViewState private var inspecting: String?
    @ViewState private var page = 0

    var body: some View {
        let matches = (parallel ? snapshot.partners.overlapping : snapshot.partners.together)[pair] ?? []
        let pageSize = 30
        let pageCount = max(1, (matches.count + pageSize - 1) / pageSize)
        let currentPage = min(page, pageCount - 1)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if inspecting != nil {
                    Button { inspecting = nil } label: { Label(tr("轮次列表"), systemImage: "chevron.left") }
                }
                Text(pair.first.label + " × " + pair.second.label).font(.headline)
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let id = inspecting, let turn = snapshot.turns.first(where: { $0.id == id }) {
                ScrollView { ExecutionScoreCard(turn: turn) }
            } else {
                HStack {
                    RollingNumber((parallel ? tr("同时执行") : tr("同一轮次")) + " · " + Fmt.exact(matches.count) + tr(" 轮"), value: Double(matches.count))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if pageCount > 1 {
                        Button { page = currentPage - 1 } label: { Image(systemName: "chevron.left") }
                            .disabled(currentPage == 0).accessibilityLabel(tr("上一页"))
                        RollingNumber("\(currentPage + 1) / \(pageCount)", value: Double(currentPage + 1)).monospacedDigit()
                        Button { page = currentPage + 1 } label: { Image(systemName: "chevron.right") }
                            .disabled(currentPage + 1 >= pageCount).accessibilityLabel(tr("下一页"))
                    }
                }.controlSize(.small)
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(matches.dropFirst(currentPage * pageSize).prefix(pageSize)), id: \.self) { i in
                            let turn = snapshot.turns[i]
                            Button { inspecting = turn.id } label: {
                                HStack(spacing: 12) {
                                    Text(turn.date.formatted(.dateTime.year().month().day().hour().minute().second()))
                                        .monospacedDigit()
                                    Text(turn.project.isEmpty ? tr("未归属项目") : turn.project).lineLimit(1)
                                    Spacer()
                                    Text(turn.model.isEmpty ? tr("模型未记录") : Pricing.displayName(turn.model))
                                        .lineLimit(1).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption)
                                }.padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
        }.padding(18).frame(width: 720, height: 450)
    }
}
