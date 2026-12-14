import SwiftUI
import UniformTypeIdentifiers

struct SearchReceiptPicker: View {
    let event: UsageEvent
    @Environment(UsageStore.self) private var store
    @ViewState private var options: [SearchReceipt] = []
    @ViewState private var selected: String?
    @ViewState private var picking = false
    @ViewState private var note: String?
    @ViewState private var loading = false
    @ViewState private var reviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Button(tr("关联独立搜索回执…"), action: choose).disabled(loading)
                if (event.deepSeekWeb?.directCalls ?? 0) > 0 {
                    Button(tr("已关联…")) {
                        do {
                            options = try SearchReceiptStore.standard.links().values.filter { $0.recordID == event.recordID }
                                .map(\.receipt).sorted { $0.date < $1.date }
                            reviewing = true; selected = nil; picking = true
                        } catch { note = error.localizedDescription }
                    }
                }
            }.controlSize(.small)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .lensSheet(isPresented: $picking) {
            VStack(alignment: .leading, spacing: 10) {
                Text(reviewing ? tr("已关联的回执") : tr("关联一条回执")).font(.headline)
                Text(event.project + " · " + event.date.formatted(date: .abbreviated, time: .standard))
                Text(reviewing ? tr("选择要解除关联的调用") : tr("确认所选调用属于这条请求")).font(.caption).foregroundStyle(.secondary)
                List(options, selection: $selected) { option in
                    HStack {
                        Text(option.label)
                        Text(option.date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)))
                        Spacer()
                        Text(String(option.id.prefix(8))).foregroundStyle(.secondary)
                    }.font(.system(.caption, design: .monospaced))
                }
                HStack {
                    Spacer()
                    Button(tr("取消")) { picking = false }.keyboardShortcut(.cancelAction)
                    Button(reviewing ? tr("解除关联") : tr("关联到这条请求")) {
                        guard let receipt = options.first(where: { $0.id == selected }) else { return }
                        do {
                            if reviewing { try SearchReceiptStore.standard.unlink(receipt, from: event.recordID) }
                            else { try SearchReceiptStore.standard.link(receipt, to: event.recordID) }
                            note = reviewing ? tr("已解除关联") : tr("回执已关联")
                            store.requestReload()
                        } catch { note = error.localizedDescription }
                        picking = false
                    }.disabled(selected == nil)
                }
            }.padding().frame(width: 440, height: 310)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = tr("选择包含 DeepSeek 独立搜索或抓取记录的 HAR")
        panel.allowedContentTypes = [UTType(filenameExtension: "har") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let candidates = try await Task.detached(priority: .userInitiated) { try SearchReceipt.candidates(from: url) }.value
                guard !candidates.isEmpty else { note = tr("没有找到成功且返回有效内容的 DeepSeek 独立搜索或抓取。"); return }
                reviewing = false
                options = candidates.sorted { $0.date < $1.date }
                selected = nil
                picking = true
            } catch { note = error.localizedDescription }
        }
    }
}
