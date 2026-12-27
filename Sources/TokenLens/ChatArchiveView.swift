import SwiftUI
import UniformTypeIdentifiers

struct ChatArchiveView: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if store.settings.archiveEnabled {
            ArchiveBrowser()
        } else {
            GlassCard {
                ContentUnavailableView {
                    Label(tr("聊天归档未开启"), systemImage: "lock.doc")
                } description: {
                    Text(tr("开启后，可在本机搜索和阅读已归档的聊天。"))
                } actions: {
                    Button(tr("打开通用设置")) {
                        AppPreferences.defaults.set(SettingsTab.general.rawValue, forKey: "settingsTab")
                        openSettings()
                    }.buttonStyle(.glass)
                }
            }
        }
    }
}

private struct ArchiveBrowser: View {
    private struct Search: Equatable {
        let query: String
        let entries: [ArchiveEntry]
        let attempt: Int
    }

    @Environment(UsageStore.self) private var store
    @ViewState private var query = ""
    @ViewState private var client: Client?
    @ViewState private var selection: String?
    @ViewState private var matches = [String: Int]()
    @ViewState private var searched = ""
    @ViewState private var searchFailed = false
    @ViewState private var searchProgress: ArchiveWork?
    @ViewState private var retry = 0

    var body: some View {
        let archive = store.archive
        let input = Search(query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                           entries: archive.entries, attempt: retry)
        let filter = input.query.isEmpty ? "" : searched
        let rows = input.entries.filter {
            (client == nil || $0.client == client) && (filter.isEmpty || matches[$0.id] != nil)
        }
        let current = rows.first { $0.id == selection }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                PageSearchField(text: $query, prompt: tr("搜索聊天内容或项目"))
                    .frame(minWidth: 90, maxWidth: 340)
                Picker(tr("工具"), selection: $client) {
                    Text(tr("全部工具")).tag(Client?.none)
                    ForEach(Client.allCases, id: \.self) { Text($0.short).tag(Client?.some($0)) }
                }
                .labelsHidden().controlSize(.small).fixedSize()
                Spacer(minLength: 0)
                Text(tr("\(rows.count) 个会话")).font(.mono(11)).foregroundStyle(.secondary)
            }
            if let searchProgress, input.query != searched {
                ArchiveWorkStatus(title: tr("正在搜索聊天归档…"), progress: searchProgress)
                    .id(input.query)
            } else if archive.busy {
                ArchiveWorkStatus(title: tr("正在加密归档聊天…"), progress: archive.progress)
            }
            if searchFailed {
                HStack {
                    Label(tr("未能搜索归档"), systemImage: "exclamationmark.triangle")
                    Button(tr("重试")) { retry += 1 }.buttonStyle(.link)
                }.font(.callout)
            } else if let error = archive.error {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
            }
            GeometryReader { geometry in
                let narrow = geometry.size.width < 620
                HStack(spacing: 10) {
                    if !narrow || current == nil {
                        GlassCard(padding: 6) {
                            sidebar(rows, loading: archive.busy || input.query != searched)
                        }
                        .frame(width: narrow ? nil : min(310, max(218, geometry.size.width * 0.32)))
                    }
                    if let current {
                        ArchiveReader(entry: current, query: filter,
                                      first: filter.isEmpty ? nil : matches[current.id], narrow: narrow) {
                            if selection == current.id { selection = nil }
                        }.id(current.id)
                    } else if !narrow {
                        GlassCard {
                            ContentUnavailableView(tr("选择会话阅读聊天"), systemImage: "text.bubble")
                        }
                    }
                }
            }
        }
        .onChange(of: current?.id) { _, id in if id == nil { selection = nil } }
        .task(id: input, priority: .utility) {
            searchFailed = false
            searchProgress = nil
            guard !input.query.isEmpty else {
                matches = [:]
                searched = ""
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(250))
                var found = try await archive.search(input.query) { progress in
                    if !Task.isCancelled { searchProgress = progress }
                }
                try Task.checkCancellation()
                for entry in input.entries where found[entry.id] == nil &&
                    entry.project.localizedCaseInsensitiveContains(input.query) {
                    found[entry.id] = -1
                }
                matches = found
                searched = input.query
            } catch {
                guard !Task.isCancelled else { return }
                searchFailed = true
                searched = input.query
                matches = [:]
            }
        }
    }

    @ViewBuilder private func sidebar(_ entries: [ArchiveEntry], loading: Bool) -> some View {
        if entries.isEmpty {
            if loading {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(tr("暂无会话记录"), systemImage: "archivebox")
            }
        } else {
            List(selection: $selection) {
                ForEach(entries) { item in
                    HStack(spacing: 9) {
                        Image(systemName: item.client.symbol).foregroundStyle(.secondary).frame(width: 17)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.project.isEmpty ? tr("无文件夹会话") : item.project)
                                .font(.system(size: 12, weight: .medium)).lineLimit(2)
                            Text(item.client.short + " · " + tr("\(item.count) 条消息"))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.mono(10)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 5).contentShape(Rectangle()).tag(item.id)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
        }
    }
}

private struct ArchiveReader: View {
    let entry: ArchiveEntry
    let query: String
    let first: Int?
    let narrow: Bool
    let close: () -> Void
    @Environment(UsageStore.self) private var store
    @ViewState private var transcript: ArchiveTranscript?
    @ViewState private var failure: String?
    @ViewState private var deleting = false
    @ViewState private var confirmDelete = false
    @ViewState private var exporting = false
    @ViewState private var attempt = 0

    private struct Load: Equatable {
        let entry: ArchiveEntry
        let retry: Int
    }

    var body: some View {
        GlassCard(padding: 14) {
            HStack(spacing: 8) {
                if narrow {
                    Button(action: close) { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain).accessibilityLabel(tr("返回会话列表"))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.project.isEmpty ? tr("无文件夹会话") : entry.project).font(.headline).lineLimit(2)
                    Text(entry.client.short + " · " + entry.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if exporting || deleting {
                    ProgressView().controlSize(.small)
                } else {
                    Button { export() } label: {
                        Label(tr("导出 Markdown"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(transcript?.entry != entry)
                    .help(tr("导出 Markdown"))
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label(tr("删除本篇归档"), systemImage: "trash")
                    }.help(tr("删除本篇归档"))
                }
            }
            .buttonStyle(.glass).controlSize(.small).labelStyle(.iconOnly)
            Divider()
            if let failure {
                HStack {
                    Label(failure, systemImage: "exclamationmark.triangle")
                    if transcript == nil {
                        Button(tr("重试")) { attempt += 1 }.buttonStyle(.link)
                    } else {
                        Button(tr("关闭")) { self.failure = nil }.buttonStyle(.link)
                    }
                }.font(.callout)
            }
            if let transcript {
                if transcript.parts.isEmpty {
                    ContentUnavailableView(tr("暂无记录"), systemImage: "text.bubble")
                } else {
                    ArchiveMessages(transcript: transcript, query: query, first: first)
                }
            } else if failure == nil {
                LensLoadingStatus(tr("正在读取会话记录…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: Load(entry: entry, retry: attempt)) {
            failure = nil
            do {
                let messages = try await store.archive.read(entry)
                try Task.checkCancellation()
                let worker = Task.detached(priority: .userInitiated) { try ArchiveTranscript(entry: entry, messages: messages) }
                let next = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                transcript = next
            } catch {
                guard !Task.isCancelled else { return }
                transcript = nil
                failure = tr("无法读取这篇归档")
            }
        }
        .alert(tr("删除本篇归档？"), isPresented: $confirmDelete) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("删除本篇归档"), role: .destructive) { remove() }
        } message: {
            Text(tr("将删除本机归档中的这篇聊天，原客户端记录不受影响。"))
        }
    }

    private func remove() {
        deleting = true
        Task { @MainActor in
            defer { deleting = false }
            do {
                try await store.archive.remove(entry)
                close()
            } catch {
                failure = tr("无法删除这篇归档")
            }
        }
    }

    private func export() {
        guard let transcript, transcript.entry == entry else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.message = tr("此文件包含完整聊天，可能含敏感信息。请选择可信的保存位置。")
        panel.nameFieldStringValue = "TokenLens-\(Int(entry.date.timeIntervalSince1970)).md"
        guard panel.runModal() == .OK, let url = panel.url, url.isFileURL,
              store.settings.archiveEnabled, store.archive.entries.contains(entry) else { return }
        exporting = true
        Task { @MainActor in
            defer { exporting = false }
            do {
                try await Task.detached(priority: .utility) { try transcript.save(to: url) }.value
            } catch {
                failure = tr("无法导出聊天")
            }
        }
    }
}

private extension ArchiveMessage.Role {
    var archiveLabel: String {
        switch self {
        case .user: tr("用户")
        case .assistant: tr("助手")
        case .tool: tr("工具")
        }
    }

    var archiveSymbol: String {
        switch self {
        case .user: "person.fill"
        case .assistant: "sparkles"
        case .tool: "terminal"
        }
    }
}

/// Keep original messages intact for export and copy. Smaller render units bound
/// layout work for unusually long tool output and let search land inside it.
struct ArchiveTranscript: Sendable {
    struct Part: Sendable {
        let message: Int
        let text: Substring
    }
    let entry: ArchiveEntry
    let messages: [ArchiveMessage]
    let parts: [Part]
    private let partRanges: [Range<Int>]

    /// Page by message, never by text fragment. A search can open a remote
    /// page without mounting all intervening text or revealing unrelated tools.
    struct Window: Equatable {
        static let batch = 100
        private var lower = 0
        private var upper = Self.batch
        private(set) var expandedTools = Set<Int>()

        func range(in transcript: ArchiveTranscript) -> Range<Int> {
            let count = transcript.messages.count
            return (lower < count ? lower : 0)..<min(count, upper)
        }

        mutating func loadEarlier() { lower = max(0, lower - Self.batch) }
        mutating func loadMore() { upper += Self.batch }

        mutating func toggleTool(_ message: Int) {
            if !expandedTools.insert(message).inserted { expandedTools.remove(message) }
        }

        mutating func reveal(_ part: Int, in transcript: ArchiveTranscript) {
            guard transcript.parts.indices.contains(part) else { return }
            let index = transcript.parts[part].message
            if !range(in: transcript).contains(index) {
                lower = index / Self.batch * Self.batch
                upper = lower + Self.batch
            }
            if transcript.messages[index].role == .tool { expandedTools.insert(index) }
        }

        func visibleParts(in transcript: ArchiveTranscript) -> [Int] {
            var visible = [Int]()
            for index in range(in: transcript) {
                let parts = transcript.partRanges[index]
                if transcript.messages[index].role == .tool && !expandedTools.contains(index) {
                    visible.append(parts.lowerBound)
                } else {
                    visible.append(contentsOf: parts)
                }
            }
            return visible
        }
    }

    init(entry: ArchiveEntry, messages: [ArchiveMessage]) throws {
        self.entry = entry
        self.messages = messages
        var result = [Part](), ranges = [Range<Int>]()
        ranges.reserveCapacity(messages.count)
        for (index, message) in messages.enumerated() {
            let begin = result.count
            var rest = message.text[...]
            repeat {
                try Task.checkCancellation()
                var end = rest.index(rest.startIndex, offsetBy: 1200, limitedBy: rest.endIndex) ?? rest.endIndex
                if end < rest.endIndex, let newline = rest[..<end].suffix(400).lastIndex(of: "\n") {
                    end = rest.index(after: newline)
                }
                result.append(Part(message: index, text: rest[..<end]))
                rest = rest[end...]
            } while !rest.isEmpty
            ranges.append(begin..<result.count)
        }
        parts = result
        partRanges = ranges
    }

    func matchingParts(_ query: String) throws -> [Int] {
        guard !query.isEmpty else { return [] }
        var result = [Int](), part = 0
        for (index, message) in messages.enumerated() {
            try Task.checkCancellation()
            guard let match = message.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            else { continue }
            while part < parts.count && parts[part].message < index { part += 1 }
            while part < parts.count && parts[part].message == index && parts[part].text.endIndex <= match.lowerBound {
                part += 1
            }
            if part < parts.count, parts[part].message == index { result.append(part) }
        }
        return result
    }

    /// Treat recorded text as literal data, including nested Markdown fences,
    /// remote images and HTML. Opening the export should not request resources.
    static func fenced(_ text: String) -> String {
        var count = 0, longest = 2
        for byte in text.utf8 {
            count = byte == 96 ? count + 1 : 0
            longest = max(longest, count)
        }
        let fence = String(repeating: "`", count: longest + 1)
        return fence + "\n" + text + (text.hasSuffix("\n") ? "" : "\n") + fence + "\n\n"
    }

    func save(to url: URL) throws {
        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: folder) }
        let staged = folder.appendingPathComponent("transcript.md")
        guard files.createFile(atPath: staged.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: staged)
        func write(_ string: String) throws { try output.write(contentsOf: Data(string.utf8)) }
        try write("# \(entry.client.short) · \(entry.date.ISO8601Format())\n\n")
        if !entry.project.isEmpty { try write(Self.fenced(entry.project)) }
        for message in messages {
            let stamp = message.date.map { " · " + $0.ISO8601Format() } ?? ""
            try write("## " + message.role.archiveLabel + stamp + "\n\n")
            try write(Self.fenced(message.text))
        }
        try output.close()
        if files.fileExists(atPath: url.path) {
            _ = try files.replaceItemAt(url, withItemAt: staged, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: staged, to: url)
        }
    }
}

struct ArchiveMessages: View {
    let transcript: ArchiveTranscript
    let query: String
    let first: Int?
    @ViewState private var hits: [Int] = []
    @ViewState private var position = 0
    @ViewState private var copied: Int?
    @ViewState private var window = ArchiveTranscript.Window()
    @ViewState private var destination: Int?

    private struct Jump: Equatable {
        let entry: ArchiveEntry
        let query: String
        let first: Int?
    }

    var body: some View {
        let range = window.range(in: transcript)
        let visible = window.visibleParts(in: transcript)
        ScrollViewReader { proxy in
            VStack(spacing: 6) {
                if hits.count > 0 || range.count < transcript.messages.count {
                    HStack(spacing: 8) {
                        Text("\(range.lowerBound + 1)–\(range.upperBound) / \(transcript.messages.count)")
                        Spacer()
                        if !hits.isEmpty {
                            Label("\(position + 1) / \(hits.count)", systemImage: "magnifyingglass")
                            if hits.count > 1 {
                                Button { jump(-1) } label: { Image(systemName: "chevron.up") }.accessibilityLabel(tr("上一条"))
                                Button { jump(1) } label: { Image(systemName: "chevron.down") }.accessibilityLabel(tr("下一条"))
                            }
                        }
                    }
                    .font(.mono(11)).foregroundStyle(.secondary).buttonStyle(.plain)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if range.lowerBound > 0 {
                            Button(tr("显示更早记录")) { window.loadEarlier() }
                                .buttonStyle(.glass).controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        ForEach(visible, id: \.self) { index in
                            part(transcript.parts[index], active: hits.indices.contains(position) && hits[position] == index)
                                .id(index).transition(.opacity)
                        }
                        if range.upperBound < transcript.messages.count {
                            Button(tr("加载更多消息")) { window.loadMore() }
                                .buttonStyle(.glass).controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal, 4).padding(.bottom, 10)
                    .interactionMotion(value: window)
                }
            }
            // Wait until SwiftUI has installed the new batch and expanded tool
            // rows. Jumping in the same transaction can miss an off-screen target.
            .task(id: destination) {
                guard let destination else { return }
                await Task.yield()
                guard !Task.isCancelled, visible.contains(destination) else { return }
                proxy.scrollTo(destination, anchor: .top)
                self.destination = nil
            }
            .task(id: Jump(entry: transcript.entry, query: query, first: first)) {
                hits = []
                position = 0
                guard !query.isEmpty else { return }
                let worker = Task.detached(priority: .userInitiated) { try transcript.matchingParts(query) }
                let result = await withTaskCancellationHandler { try? await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, let result else { return }
                hits = result
                if let first, let match = result.firstIndex(where: { transcript.parts[$0].message == first }) {
                    position = match
                }
                if hits.indices.contains(position) {
                    reveal(hits[position])
                } else if let first, let target = transcript.parts.firstIndex(where: { $0.message == first }) {
                    reveal(target)
                }
            }
            .task(id: copied) {
                guard copied != nil else { return }
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                copied = nil
            }
        }
    }

    private func reveal(_ index: Int) {
        guard transcript.parts.indices.contains(index) else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            window.reveal(index, in: transcript)
            destination = index
        }
    }

    private func jump(_ step: Int) {
        guard !hits.isEmpty else { return }
        position = (position + step + hits.count) % hits.count
        reveal(hits[position])
    }

    private func part(_ block: ArchiveTranscript.Part, active: Bool) -> some View {
        let item = transcript.messages[block.message]
        let tool = item.role == .tool
        let expanded = window.expandedTools.contains(block.message)
        return VStack(alignment: .leading, spacing: 6) {
            if block.text.startIndex == item.text.startIndex {
                if block.message > 0 { Divider().padding(.top, 8) }
                HStack(spacing: 7) {
                    if tool {
                        Button { window.toggleTool(block.message) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                    .rotationEffect(.degrees(expanded ? 90 : 0))
                                Label(item.role.archiveLabel, systemImage: item.role.archiveSymbol)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(item.text.utf8.count), countStyle: .file))
                                    .font(.mono(10)).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(expanded ? tr("收起工具记录") : tr("展开工具记录"))
                    } else {
                        Label(item.role.archiveLabel, systemImage: item.role.archiveSymbol)
                            .foregroundStyle(item.role == .user ? Palette.accent : Color.primary)
                    }
                    if let date = item.date {
                        Text(date.formatted(date: .abbreviated, time: .standard)).font(.mono(10)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button { copy(block.message) } label: {
                        Image(systemName: copied == block.message ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.plain).accessibilityLabel(tr("拷贝整条消息")).help(tr("拷贝整条消息"))
                }
                .font(.system(size: 12, weight: .semibold))
                .padding(.vertical, 3)
            }
            if !tool || expanded {
                messageText(block.text, active: active)
                    .font(tool ? .mono(11.5) : .system(size: 13))
                    .lineSpacing(3).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(active ? Palette.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .transition(.opacity)
            }
        }
    }

    private func messageText(_ text: Substring, active: Bool) -> Text {
        guard active, !query.isEmpty else { return Text(verbatim: String(text)) }
        var highlighted = AttributedString(String(text))
        if let match = highlighted.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) {
            highlighted[match].backgroundColor = Palette.accent.opacity(0.28)
            highlighted[match].inlinePresentationIntent = .stronglyEmphasized
        }
        return Text(highlighted)
    }

    private func copy(_ index: Int) {
        let item = NSPasteboardItem()
        item.setString(transcript.messages[index].text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let board = NSPasteboard.general
        board.clearContents()
        if board.writeObjects([item]) { copied = index }
    }
}
