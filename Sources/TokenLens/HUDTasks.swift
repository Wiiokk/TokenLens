import SwiftUI

/// The first page stays deliberately small. These two pages bring back the
/// task board and the session picker without constructing a second workspace.
struct HUDTaskShelf: View {
    let item: HUDItem
    let options: HUDOptions
    let store: UsageStore
    let controller: EdgeHUDController
    @ViewState private var rows: [String: LiveTaskRow] = [:]
    @ViewState private var currency: Currency?
    @ViewState private var order: [String] = []

    private struct Key: Equatable {
        let generation: Int
        let revision: LiveTaskProjection.Revision
        let currency: Currency
    }

    private var signals: [AgentSignal] {
        let sorted = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let list = options.filter == .waiting ? item.waiting : item.active
        return list.sorted {
            if ($0.phase == .waiting) != ($1.phase == .waiting) { return $0.phase == .waiting }
            return (sorted[$0.id] ?? .max) < (sorted[$1.id] ?? .max)
        }
    }

    var body: some View {
        let tasks = signals
        let key = Key(generation: store.analysisGeneration, revision: .init(tasks), currency: store.settings.displayBook.display)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                fact(tr("工作中"), item.working, Palette.accent)
                fact(tr("等你确认"), item.waiting.count, Palette.warning)
                fact(tr("子代理"), tasks.reduce(0) { $0 + $1.agents }, .secondary)
                Spacer(minLength: 0)
                Button { controller.showWorkspace(.inbox) } label: {
                    Label(tr("全部"), systemImage: "arrow.up.forward")
                }.buttonStyle(.plain).foregroundStyle(Palette.accent)
            }.padding(.horizontal, 6).frame(height: 29)
            if tasks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").font(.title)
                    Text(options.filter == .waiting ? tr("暂无待确认请求") : tr("暂无运行中的会话"))
                    if !item.replies.isEmpty {
                        Text(tr("新回复") + " · " + String(item.replies.count))
                    }
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(tasks) { signal in
                            let data = rows[signal.id]
                            let row = currency == key.currency && data?.belongs(to: signal) == true ? data : nil
                            entry(signal, row: row)
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
        }.font(.callout).lineLimit(1).minimumScaleFactor(0.8)
        .onChange(of: tasks.map(\.id), initial: true) { _, ids in
            if order != ids { order = ids }
        }
        .task(id: key) {
            guard !tasks.isEmpty else { rows.removeAll(); return }
            if !rows.isEmpty {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            let input = store.liveTaskInput()
            let worker = Task.detached(priority: .utility) {
                let groups = LiveTaskProjection.build(signals: tasks, ledger: input.ledger,
                                                       events: input.events, costs: input.costs, now: .now)
                return Dictionary(groups.flatMap(\.rows).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            }
            let next = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, key.generation == store.analysisGeneration,
                  key.currency == store.settings.displayBook.display else { return }
            currency = key.currency
            rows = next
        }
    }

    private func fact(_ label: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            Text(String(count)).font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(count > 0 ? color : .secondary)
        }
    }

    private func entry(_ signal: AgentSignal, row: LiveTaskRow?) -> some View {
        let accent = signal.phase == .waiting ? Palette.warning : Palette.accent
        let title = options.hideNames ? signal.client.short : signal.displayName
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if row?.nested == true { Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary) }
                Text(signal.phase.label).fontWeight(.medium).foregroundStyle(accent)
                    .padding(.horizontal, 6).frame(height: 19).background(accent.opacity(0.12), in: Capsule())
                Button { controller.activate(item.provider, destination: signal.destination) } label: {
                    Text(title).fontWeight(.semibold).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("会话详情"))
                if signal.agents > 0 { Label(String(signal.agents), systemImage: "person.2").help(tr("子代理")) }
                Group {
                    if controller.lowPower { Text(signal.since, style: .relative) }
                    else { Text(signal.since, style: .timer) }
                }.foregroundStyle(.secondary).monospacedDigit().frame(width: 72, alignment: .trailing)
                CodexThreadButton(destination: signal.destination, compact: true, pill: true)
                Button { controller.activate(item.provider, destination: signal.destination) } label: {
                    Image(systemName: "chevron.right").frame(width: 20, height: 23)
                }.buttonStyle(.plain).accessibilityLabel(tr("会话详情"))
            }.font(.system(size: 12))
            HStack(spacing: 8) {
                if let row, row.turn != nil {
                    if !row.model.isEmpty { Text(Pricing.displayName(row.model)).truncationMode(.middle) }
                    if row.mode.effort != nil || row.mode.speed != nil || row.mode.thinking != nil || row.mode.requestedSpeed != nil {
                        Text(row.mode.label).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if row.totals.requests > 0 {
                        Text(Fmt.tokens(row.totals.total) + " tok").fontWeight(.semibold)
                        Text(Fmt.coveredMoney(row.totals))
                        Text(Fmt.exact(row.totals.requests) + tr(" 次请求")).foregroundStyle(.secondary)
                    } else { Text(tr("等待新请求")).foregroundStyle(.secondary) }
                } else if !options.hideNames, let status = signal.antigravity, !status.summary.isEmpty {
                    Text(status.summary).foregroundStyle(.secondary).help(status.detail)
                } else {
                    Text(signal.client.short)
                    if !options.hideNames { Text("· " + signal.session.prefix(8)).foregroundStyle(.secondary) }
                    Spacer(minLength: 1)
                    Text(signal.observed, style: .relative).foregroundStyle(.secondary)
                }
            }.font(.mono(10.5)).frame(height: 17)
            if let row, let turn = row.turn {
                HStack(spacing: 10) {
                    if let plan = turn.plan, plan.total > 0 {
                        Label("\(plan.completed)/\(plan.total)", systemImage: "checklist").help(tr("计划"))
                        MeterBar(fraction: Double(plan.completed) / Double(plan.total), color: accent, height: 4)
                            .frame(width: 58)
                    }
                    if row.files > 0 { Label(tr("\(row.files) 个文件操作"), systemImage: "doc.on.doc") }
                    if let tool = row.lastTool { Text(tool.label) }
                    if turn.streamErrorAt != nil { Image(systemName: "network.slash").help(tr("传输异常")) }
                    if row.failures > 0 { Label(String(row.failures), systemImage: "exclamationmark.triangle").help(tr("操作异常")) }
                    if row.retries > 0 { Label(String(row.retries), systemImage: "arrow.clockwise").help(tr("重试次数")) }
                }.foregroundStyle(.secondary).font(.caption)
            }
        }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 87, alignment: .leading)
            .background(.primary.opacity(0.046), in: RoundedRectangle(cornerRadius: 13))
    }
}

struct HUDSessionShelf: View {
    let item: HUDItem
    let options: HUDOptions
    let store: UsageStore
    let recent: [HUDRecentSession]
    let loaded: Bool
    let controller: EdgeHUDController
    @ViewState private var filter: HUDOptions.Filter?

    var body: some View {
        var variant = options
        variant.filter = filter ?? options.filter
        let scope = variant.filter
        return VStack(spacing: 8) {
            HStack(spacing: 9) {
                ForEach(HUDOptions.Filter.allCases, id: \.self) { choice in
                    Button { filter = choice } label: {
                        Text(choice.label).padding(.horizontal, 9).frame(height: 23)
                            .background(scope == choice ? Palette.accent.opacity(0.16) : .clear, in: Capsule())
                    }.buttonStyle(.plain).foregroundStyle(scope == choice ? Palette.accent : Color.secondary)
                        .accessibilityAddTraits(scope == choice ? .isSelected : [])
                }
                Spacer(minLength: 0)
                Button { controller.showWorkspace(.compose) } label: {
                    Label(AgentSection.compose.title, systemImage: "square.and.pencil")
                }.buttonStyle(.plain).foregroundStyle(Palette.accent)
            }.font(.callout).lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 4)
            HUDGlanceSessions(item: item, options: variant, store: store, recent: recent, loaded: loaded,
                              conserving: controller.lowPower, detailed: true) { destination in
                controller.activate(item.provider, destination: destination)
            }.id(scope)
        }
    }
}
