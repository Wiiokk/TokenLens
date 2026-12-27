import SwiftUI

/// Client logs stay separate from the billing ledger to avoid counting requests twice.
struct HUDLinkedSessions: View {
    let onRefresh: () -> Void
    @ViewState private var search = ""
    @ViewState private var request = LinkedPage()
    @ViewState private var sessions: [HUDLinkedRow] = []
    @ViewState private var next: Int?
    @ViewState private var selected: HUDLinkedRow?
    @ViewState private var busy = true
    @ViewState private var failed = false

    var body: some View {
        let page = request
        VStack(alignment: .leading, spacing: 8) {
            Label(tr("只读 · 不写入 Token Lens 聊天归档"), systemImage: "lock")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            GeometryReader { proxy in
                let compact = proxy.size.width < 600
                HStack(spacing: 10) {
                    if !compact || selected == nil {
                        browser.frame(width: compact ? nil : min(325, max(230, proxy.size.width * 0.32)))
                    }
                    if let selected {
                        LinkedChat(session: selected, compact: compact) { self.selected = nil }
                            .id(selected.id)
                    } else if !compact {
                        GlassCard {
                            ContentUnavailableView(tr("选择会话阅读聊天"), systemImage: "text.bubble")
                        }
                    }
                }
            }
        }
        .onChange(of: search) { _, value in
            let term = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if term != request.search { reload(term) }
        }
        .task(id: page) { await load(page) }
    }

    private func reload(_ term: String) {
        selected = nil
        sessions = []
        next = nil
        busy = true
        failed = false
        request = LinkedPage(search: term)
    }

    private func load(_ page: LinkedPage) async {
        do {
            if !page.search.isEmpty && page.start == 0 { try await Task.sleep(for: .milliseconds(260)) }
            try Task.checkCancellation()
            let result = try await HUDLink.sessions(search: page.search, offset: page.start)
            guard !Task.isCancelled, page == request else { return }
            // The upstream list can shift between pages when a session becomes active.
            var seen = Set(sessions.map(\.id))
            sessions.append(contentsOf: result.rows.filter { seen.insert($0.id).inserted })
            next = result.next.flatMap { $0 > page.start ? $0 : nil }
        } catch {
            guard !Task.isCancelled, page == request else { return }
            failed = true
        }
        busy = false
    }

    private var browser: some View {
        GlassCard(padding: 10, spacing: 9) {
            HStack(spacing: 7) {
                PageSearchField(text: $search, prompt: tr("搜索会话"))
                Button(action: onRefresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).accessibilityLabel(tr("刷新")).help(tr("刷新"))
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(sessions) { row in
                        Button { selected = row } label: {
                            LinkedRowLabel(row: row, selected: selected?.id == row.id)
                        }.buttonStyle(.plain)
                    }
                    LinkedPageFooter(busy: busy, failed: failed, empty: sessions.isEmpty,
                                     next: next, more: tr("加载更多会话"), emptyLabel: tr("暂无会话记录")) { offset in
                        busy = true
                        failed = false
                        request = LinkedPage(search: request.search, start: offset ?? request.start)
                    }
                }
            }
        }
    }
}

/// Distinguish retries and refreshes at the same offset from outstanding reads.
private struct LinkedPage: Equatable {
    let id = UUID()
    var search = ""
    var start = 0
}

private struct LinkedRowLabel: View {
    let row: HUDLinkedRow
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: row.source).fontWeight(.medium).foregroundStyle(Palette.accent)
                Spacer(minLength: 0)
                if !row.state.isEmpty { Text(verbatim: ["waiting": tr("等你确认"), "running": tr("工作中"), "idle": tr("空闲")][row.state] ?? row.state).foregroundStyle(.secondary) }
            }
            .font(.system(size: 10.5)).lineLimit(1)
            Text(verbatim: row.title.isEmpty ? tr("未命名会话") : row.title)
                .font(.system(size: 12.5, weight: .medium)).lineLimit(2)
            if !row.project.isEmpty || !row.model.isEmpty || row.tokens != nil {
                HStack(spacing: 5) {
                    Text(verbatim: [row.project, row.model].filter { !$0.isEmpty }.joined(separator: " · "))
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let tokens = row.tokens { Text(Fmt.tokens(tokens) + " Token").monospacedDigit() }
                }
                .font(.system(size: 10.5)).lineLimit(1).foregroundStyle(.secondary)
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Palette.accent.opacity(0.15) : Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
    }
}

private struct LinkedChat: View {
    let session: HUDLinkedRow
    let compact: Bool
    let back: () -> Void
    @ViewState private var request = LinkedPage()
    @ViewState private var messages: [ArchiveMessage] = []
    @ViewState private var next: Int?
    @ViewState private var busy = true
    @ViewState private var failed = false

    var body: some View {
        let page = request
        GlassCard(padding: 14, spacing: 10) {
            HStack(spacing: 8) {
                if compact {
                    Button(action: back) { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain).accessibilityLabel(tr("会话"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: session.title.isEmpty ? tr("未命名会话") : session.title)
                        .font(.headline).lineLimit(2)
                    Text(verbatim: [session.source, session.project, session.model].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button {
                    messages = []
                    next = nil
                    busy = true
                    failed = false
                    request = LinkedPage()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.plain).accessibilityLabel(tr("刷新")).help(tr("刷新"))
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(messages.indices, id: \.self) { index in
                        LinkedMessage(message: messages[index])
                    }
                    LinkedPageFooter(busy: busy, failed: failed, empty: messages.isEmpty, next: next,
                                     more: tr("加载更多消息"), emptyLabel: tr("暂无可显示的消息")) { cursor in
                        busy = true
                        failed = false
                        request = LinkedPage(start: cursor ?? request.start)
                    }
                }
                .padding(.trailing, 4)
            }
        }
        .task(id: page) {
            do {
                try Task.checkCancellation()
                let result = try await HUDLink.messages(id: session.id, cursor: page.start)
                guard !Task.isCancelled, page == request else { return }
                messages.append(contentsOf: result.rows)
                next = result.next.flatMap { $0 > page.start ? $0 : nil }
            } catch {
                guard !Task.isCancelled, page == request else { return }
                failed = true
            }
            busy = false
        }
    }
}

private struct LinkedMessage: View {
    let message: ArchiveMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                switch message.role {
                case .user: Label(tr("用户"), systemImage: "person.fill").foregroundStyle(Palette.accent)
                case .assistant: Label(tr("助手"), systemImage: "sparkles")
                case .tool: Label(tr("工具"), systemImage: "terminal").foregroundStyle(.secondary)
                }
                Spacer(minLength: 3)
                if let date = message.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11, weight: .medium))
            // Treat upstream text as inert content, including command snippets and links.
            Text(verbatim: message.text)
                .font(.system(size: 13, design: message.role == .tool ? .monospaced : .default))
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(11).frame(maxWidth: .infinity, alignment: .leading)
        .background((message.role == .user ? Palette.accent : Color.primary).opacity(message.role == .user ? 0.08 : 0.04),
                    in: RoundedRectangle(cornerRadius: 11))
    }
}

private struct LinkedPageFooter: View {
    let busy: Bool
    let failed: Bool
    let empty: Bool
    let next: Int?
    let more: String
    let emptyLabel: String
    let load: (Int?) -> Void

    var body: some View {
        VStack(spacing: 9) {
            if busy {
                LensLoadingStatus(tr("正在读取会话记录…"), compact: true)
            } else if failed {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.warning)
                Text(tr("暂时无法读取记录，请刷新或检查数据源。"))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button(tr("重试")) { load(nil) }
            } else if let next {
                Button(more) { load(next) }
            } else if empty {
                Text(emptyLabel).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12)).buttonStyle(.glass).controlSize(.small)
        .frame(maxWidth: .infinity).padding(.vertical, 10)
    }
}
