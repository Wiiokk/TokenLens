import SwiftUI

private enum AccountColor: Int, CaseIterable {
    case blue, teal, purple, orange, pink, indigo

    var color: Color {
        switch self {
        case .blue: .blue
        case .teal: .teal
        case .purple: .purple
        case .orange: .orange
        case .pink: .pink
        case .indigo: .indigo
        }
    }

    var label: String {
        switch self {
        case .blue: tr("蓝色")
        case .teal: tr("青色")
        case .purple: tr("紫色")
        case .orange: tr("橙色")
        case .pink: tr("粉色")
        case .indigo: tr("靛色")
        }
    }
}

private extension CodexAccountCard {
    var marker: some View {
        Circle().fill((AccountColor(rawValue: profile.colorIndex) ?? .blue).color)
            .frame(width: 7, height: 7).accessibilityHidden(true)
    }
}

/// Keep the trigger independent of the account history. The full list is only
/// assembled when the popover opens, never on every quota animation tick.
struct CodexAccountButton: View {
    let now: Date
    var openInMenu: (() -> Void)? = nil
    @Environment(UsageStore.self) private var store
    @ViewState private var presented = false

    var body: some View {
        if let openInMenu {
            trigger(action: openInMenu)
        } else {
            trigger { presented.toggle() }
                .popover(isPresented: $presented, arrowEdge: .bottom) { CodexAccountPopover() }
        }
    }

    private func trigger(action: @escaping () -> Void) -> some View {
        let card = store.currentCodexCard
        return Button(action: action) {
            HStack(spacing: 4) {
                if let card {
                    card.marker
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            Text(verbatim: card.name).fontWeight(.medium)
                            Text(LiveStrip.ago(max(now, .now).timeIntervalSince(card.observedAt)))
                                .foregroundStyle(.secondary)
                        }.fixedSize()
                        Text(verbatim: card.name).fontWeight(.medium).truncationMode(.middle)
                    }
                } else {
                    Image(systemName: "person.crop.circle")
                    Text(tr("Codex 账户"))
                }
                Image(systemName: openInMenu == nil ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: openInMenu == nil ? 10 : 10.5)).lineLimit(1)
            .frame(minHeight: 18).contentShape(Rectangle())
            .id(card?.id).transition(.opacity)
        }
        .buttonStyle(.plain)
        .accessibilityHint(tr("查看本机账户记录"))
        .interactionMotion(value: card?.id)
    }
}

struct CodexAccountStatus: View {
    var showsRetry = false
    @Environment(UsageStore.self) private var store

    var body: some View {
        HStack(spacing: 6) {
            if store.verifyingCodexAccount {
                ProgressView().controlSize(.mini)
                Text(tr("正在核对账户…"))
            } else {
                Label(tr("未能确认当前账户"), systemImage: "exclamationmark.circle")
                if showsRetry {
                    Button(tr("重新核对")) { Task { await store.refreshAccountLimits() } }
                        .controlSize(.small).disabled(store.readingAccountLimits || store.isDemo)
                }
            }
        }
        .font(.mono(10.5)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }
}

struct CodexAccountPopover: View {
    var onClose: (() -> Void)? = nil
    @Environment(UsageStore.self) private var store
    @ViewState private var editing: String?
    private let monitor = ExtraQuotaMonitor.shared

    var body: some View {
        let cards = store.codexAccountCards
        let checking = store.verifyingCodexAccount || store.codexSwitchUnconfirmed
        let homes = store.isDemo || !store.settings.codexEnabled ? [] : monitor.homes.filter {
            $0.kind == .codex && $0.root != store.quotaRoot
        }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if let onClose {
                    Button(action: onClose) {
                        Label(tr("Codex 账户"), systemImage: "chevron.left")
                            .font(.headline).frame(minHeight: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(tr("收起")).help(tr("收起"))
                } else {
                    Label(tr("Codex 账户"), systemImage: "person.2").font(.headline)
                }
                Spacer()
                Button {
                    Task { await store.refreshAccountLimits() }
                    if !homes.isEmpty { Task { await monitor.refresh(store, manual: true, kind: .codex) } }
                } label: {
                    Group {
                        if store.readingAccountLimits && !checking { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "arrow.clockwise") }
                    }.frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .disabled(store.readingAccountLimits || store.verifyingCodexAccount || store.isDemo)
                .accessibilityLabel(tr("刷新账户额度"))
                .help(homes.isEmpty ? tr("通过 Codex 读取当前账户额度") : tr("刷新账户额度"))
            }
            if checking { CodexAccountStatus() }
            if cards.isEmpty && homes.isEmpty {
                Text(tr("暂无已识别的账户")).font(.callout).foregroundStyle(.secondary)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let list = VStack(spacing: 8) {
                        ForEach(cards.filter(\.isCurrent)) { card in
                            accountRow(card, current: !checking, now: max(context.date, .now))
                        }
                        ForEach(homes) { home in
                            ExtraQuotaRow(home: home, now: max(context.date, .now))
                                .padding(10)
                                .lensSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        ForEach(cards.filter { !$0.isCurrent }) { card in
                            accountRow(card, current: false, now: max(context.date, .now))
                        }
                    }
                    if onClose != nil {
                        list
                    } else {
                        ViewThatFits(in: .vertical) {
                            list.fixedSize(horizontal: false, vertical: true)
                            ScrollView { list }.scrollBounceBehavior(.basedOnSize)
                        }
                        .frame(maxHeight: 350)
                    }
                }
            }
            Text(tr("请在 Codex 中切换登录。昵称、颜色和共享标记仅保存在本机。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(onClose == nil ? 14 : 0).frame(width: onClose == nil ? 360 : nil)
        .background(ExtraQuotaObserver())
        .interactionMotion(value: editing)
        .onChange(of: cards.first?.root) { editing = nil }
    }

    private func accountRow(_ card: CodexAccountCard, current: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                card.marker
                Text(verbatim: card.name).font(.system(size: 12, weight: .semibold))
                    .lineLimit(2).help(card.name)
                Text(current ? tr("当前") : tr("历史"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(current ? Palette.accent : Color.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((current ? Palette.accent : Color.secondary).opacity(0.11), in: Capsule())
                    .fixedSize()
                Spacer(minLength: 0)
                if let plan = card.plan { Text(plan).font(.caption).foregroundStyle(.secondary) }
                if !store.isDemo {
                    Button { editing = editing == card.id ? nil : card.id } label: {
                        Image(systemName: "pencil").frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain).accessibilityLabel(tr("编辑账户标记")).help(tr("编辑账户标记"))
                }
            }
            if card.reports.isEmpty {
                Text(tr("账户未返回额度池") + tr(" · 读取于 ") + timestamp(card.observedAt))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(card.reports) { report in
                AccountReadout {
                    Text(report.isShared ? "ChatGPT + Codex · " + report.title : report.title)
                } trailing: {
                    Text(tr("实测 ") + timestamp(report.snapshot.observedAt)).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
                if report.snapshot.windows.isEmpty {
                    Text(tr("未返回有效窗口")).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(report.snapshot.windows) { window in
                    AccountReadout {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(window.label)
                            if window.expired(at: now) {
                                Text(tr("待更新")).foregroundStyle(.secondary)
                            } else {
                                Text(tr("剩余 ") + Fmt.quotaPercentage(window.remainingPercent / 100))
                                    .fontWeight(.semibold)
                            }
                        }
                    } trailing: {
                        Text(window.resetsAt.map { tr("重置 ") + Fmt.quotaResetText($0) } ?? tr("未返回重置时间"))
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11)).monospacedDigit()
                }
            }
            if editing == card.id && !store.isDemo {
                Divider()
                CodexAccountEditor(card: card) { editing = nil }.id(card.root)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .lensSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func timestamp(_ date: Date) -> String {
        let format = Date.FormatStyle.dateTime.month(.defaultDigits).day().hour().minute().second().locale(AppLanguage.current.locale)
        return date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? format : format.year())
    }
}

/// Move the complete timestamp to a second line before breaking a localized date.
private struct AccountReadout<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                leading().fixedSize()
                Spacer(minLength: 8)
                trailing().fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                leading()
                trailing()
            }
        }
    }
}

private struct CodexAccountEditor: View {
    let card: CodexAccountCard
    let close: () -> Void
    @Environment(UsageStore.self) private var store
    @ViewState private var draft: CodexAccountProfile

    init(card: CodexAccountCard, close: @escaping () -> Void) {
        self.card = card
        self.close = close
        _draft = ViewState(initialValue: card.profile)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField(tr("本机昵称"), text: $draft.nickname)
                .textFieldStyle(.roundedBorder).onSubmit(save)
                .onChange(of: draft.nickname) {
                    if draft.nickname.count > 20 { draft.nickname = String(draft.nickname.prefix(20)) }
                }
            HStack(spacing: 8) {
                ForEach(AccountColor.allCases, id: \.rawValue) { option in
                    let selected = draft.colorIndex == option.rawValue
                    Button { draft.colorIndex = option.rawValue } label: {
                        Circle().fill(option.color).frame(width: 16, height: 16)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                    }
                    .buttonStyle(.plain).accessibilityLabel(option.label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if card.canCustomizeSharing {
                Toggle(tr("按 ChatGPT 与 Codex 共享额度显示"), isOn: $draft.shared)
                    .fixedSize(horizontal: false, vertical: true)
                Text(tr("关闭后自动识别，不改变实际额度。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(tr("取消"), action: close)
                Button(tr("保存"), action: save).buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
    }

    private func save() {
        draft.nickname = draft.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if !card.canCustomizeSharing { draft.shared = card.profile.shared }
        store.saveCodexProfile(draft, for: card)
        close()
    }
}
