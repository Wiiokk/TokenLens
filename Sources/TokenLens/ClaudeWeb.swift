import SwiftUI
import WebKit

/// The plan usage Anthropic itself reports for the account: includes claude.ai chat and the apps,
/// which leave no trace on this machine.
struct OfficialUsage: Sendable, Equatable {
    struct Window: Sendable, Equatable {
        let percent: Double
        let resetsAt: Date?
    }

    var fiveHour: Window?
    var sevenDay: Window?
    var sevenDayOpus: Window?
    var sevenDaySonnet: Window?
    var fetchedAt: Date
    /// From the desktop app's local history: percentages only, without reset times.
    var fromDesktop = false
    var fromCLI = false

    /// `{"five_hour":{"utilization":12.0,"resets_at":"2026-11-07T09:00:00.123+00:00"},"seven_day":{…}}`
    static func parse(_ data: Data, at now: Date) -> OfficialUsage? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func window(_ key: String) -> Window? {
            guard let w = obj[key] as? [String: Any], let u = percent(w["utilization"]) else { return nil }
            return Window(percent: u, resetsAt: (w["resets_at"] as? String).flatMap(date))
        }
        let result = OfficialUsage(fiveHour: window("five_hour"), sevenDay: window("seven_day"),
                                   sevenDayOpus: window("seven_day_opus"), sevenDaySonnet: window("seven_day_sonnet"),
                                   fetchedAt: now)
        guard [result.fiveHour, result.sevenDay, result.sevenDayOpus, result.sevenDaySonnet].contains(where: { $0 != nil })
        else { return nil }
        return result
    }

    static func percent(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, (0...100).contains(number.doubleValue) else { return nil }
        return number.doubleValue
    }

    /// The fraction can have six digits, which ISO8601DateFormatter refuses; it doesn't matter here, so drop it.
    static func date(_ s: String) -> Date? {
        let plain = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: plain)
    }
}

@MainActor protocol ClaudeWebReader: AnyObject {
    func read(_ address: String) async -> (status: Int, text: String)?
    func fetch(_ path: String) async -> (status: Int, text: String)?
    func disconnect() async
}

/// Reads the official numbers through a web session the user signs in to themselves (ConnectClaudeSheet).
/// The session stays in WebKit's own storage; this code never sees a password or cookie, it only opens
/// the account's usage address and reads the JSON the page shows. The address is not a published API,
/// so failures fall back to the local estimate.
@MainActor @Observable
final class ClaudeAccount {
    @ObservationIgnored weak var transcriptArchive: ChatArchive?
    enum Status: Equatable {
        case disconnected, checking, connected, needsLogin
        case failed(String)
    }

    private(set) var status: Status
    private(set) var usage: OfficialUsage?
    private(set) var cliQuota: ClaudeCodeQuota?
    private(set) var chatSync: ChatSync = .idle
    private(set) var chatCount = 0
    var onChange: (() -> Void)?
    var onChatsUpdated: (() -> Void)?

    enum ChatSync: Equatable {
        case idle, syncing
        case done(Date, remaining: Int)
        case failed(String)
    }

    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var lastChatSync = Date.distantPast
    private static let chatBatch = 60
    @ObservationIgnored private var organization: String?
    @ObservationIgnored private let reader: any ClaudeWebReader
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let recordUsage: @Sendable (OfficialUsage, String) -> Void
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var disconnecting = false
    private(set) var chatScope: String?
    @ObservationIgnored private var quotaObserver: NSObjectProtocol?
    private static let flag = "claudeWebConnected"
    private static let loginKey = "claudeWebLoginScope"

    init(reader: (any ClaudeWebReader)? = nil, defaults: UserDefaults = .standard,
         recordUsage: @escaping @Sendable (OfficialUsage, String) -> Void = { WebQuotaHistory.append($0, account: $1) }) {
        self.reader = reader ?? PageReader()
        self.defaults = defaults
        self.recordUsage = recordUsage
        status = defaults.bool(forKey: Self.flag) ? .checking : .disconnected
    }

    var isConnected: Bool { defaults.bool(forKey: Self.flag) }

    func observeLocalQuota(_ enabled: Bool) {
        if !enabled {
            if let quotaObserver { DistributedNotificationCenter.default().removeObserver(quotaObserver) }
            quotaObserver = nil
            cliQuota = nil
            return
        }
        guard quotaObserver == nil else { return }
        quotaObserver = DistributedNotificationCenter.default().addObserver(forName: ClaudeCodeQuota.changed, object: nil,
                                                                           queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshLocalQuota() }
        }
        refreshLocalQuota()
    }

    func refreshLocalQuota() {
        guard quotaObserver != nil else { return }
        let profile = ClaudeCodeQuota.profile
        let current = ClaudeCodeQuota.load(ClaudeCodeQuota.file(for: profile), account: ClaudeCodeQuota.accountKey(for: profile))
        guard cliQuota != current else { return }
        cliQuota = current
        onChange?()
    }

    deinit {
        if let quotaObserver { DistributedNotificationCenter.default().removeObserver(quotaObserver) }
    }

    /// Only the sign-in sheet may establish a connection. Refresh and rescan cannot undo a disconnect.
    func refresh(manual: Bool = false, signingIn: Bool = false) async {
        guard !disconnecting, !refreshing, signingIn || isConnected else { return }
        if !manual, Date().timeIntervalSince(lastAttempt) < 180 { return }
        refreshing = true
        let ticket = generation
        defer { if generation == ticket { refreshing = false } }
        lastAttempt = .now
        if usage == nil { status = .checking }

        // Recheck membership: a WebKit login or the selected local organization can change.
        let membership = await reader.read("https://claude.ai/api/organizations")
        guard ticket == generation, !Task.isCancelled else { return }
        guard let membership else { return fail(tr("连不上 claude.ai")) }
        if membership.status == 401 || membership.status == 403 { return needsLogin() }
        guard membership.status == 200 else { return fail(tr("claude.ai 暂时不可用")) }
        // Some responses omit the membership UUID. Isolate those readings to this
        // login instead of treating every person in the organization as one user.
        let login = (signingIn ? nil : defaults.string(forKey: Self.loginKey)) ?? UUID().uuidString
        guard let list = try? JSONSerialization.jsonObject(with: Data(membership.text.utf8)) as? [[String: Any]],
              let identity = Self.identity(list, preferred: ClaudePlan.organizationId(), login: login) else { return needsLogin() }
        let org = identity.organization
        if organization != org || chatScope != identity.scope {
            clearScope()
        }
        let reply = await reader.read("https://claude.ai/api/organizations/\(org)/usage")
        guard ticket == generation, !Task.isCancelled else { return }
        guard let reply else { return fail(tr("连不上 claude.ai")) }
        guard reply.status == 200, let parsed = OfficialUsage.parse(Data(reply.text.utf8), at: .now) else {
            return reply.status == 401 || reply.status == 403 ? needsLogin() : fail(tr("claude.ai 返回了无法识别的内容"))
        }
        organization = org
        let changed = chatScope != identity.scope
        chatScope = identity.scope
        usage = parsed
        status = .connected
        defaults.set(login, forKey: Self.loginKey)
        defaults.set(true, forKey: Self.flag)
        if changed { onChatsUpdated?() }
        onChange?()
        await Task.detached(priority: .utility) { [recordUsage] in recordUsage(parsed, identity.scope) }.value
        guard ticket == generation, !Task.isCancelled, ChatLedger.isEnabled(in: defaults) else { return }
        await syncChats()
    }

    /// Never infer a user's organization by arbitrary response ordering.
    static func identity(_ organizations: [[String: Any]], preferred: String?, login: String? = nil) -> (organization: String, scope: String)? {
        let valid = organizations.filter { ($0["uuid"] as? String).flatMap(UUID.init(uuidString:)) != nil }
        guard let selected = valid.first(where: { $0["uuid"] as? String == preferred }) ?? (valid.count == 1 ? valid.first : nil),
              let org = selected["uuid"] as? String else { return nil }
        let membership = selected["membership"] as? [String: Any]
        let account = membership?["account"] as? [String: Any]
        let ids = [account?["uuid"], membership?["account_uuid"], membership?["uuid"]]
        let member = ids.compactMap { $0 as? String }.first { !$0.isEmpty }
        guard let owner = member ?? login.map({ "login|" + $0 }) else { return nil }
        return (org, LedgerIndex.key(org.lowercased() + "|" + owner.lowercased()))
    }

    /// Only conversations changed since the last sync are read, and no message text is kept.
    func syncChats(manual: Bool = false) async {
        guard ChatLedger.isEnabled(in: defaults), isConnected, !Task.isCancelled, chatSync != .syncing, let organization,
              let ledger = ChatLedger(scope: chatScope) else { return }
        if !manual, Date().timeIntervalSince(lastChatSync) < 600 { return }
        let ticket = generation
        let scope = chatScope
        // Scope and generation both matter when the user reconnects to the same organization.
        func current() -> Bool {
            ticket == generation && scope == chatScope && isConnected && ChatLedger.isEnabled(in: defaults) && !Task.isCancelled
        }
        lastChatSync = .now
        chatSync = .syncing
        defer {
            if ticket == generation && scope == chatScope && chatSync == .syncing { chatSync = .idle }
        }
        let response = await reader.fetch("/api/organizations/\(organization)/chat_conversations?limit=1000")
        guard current() else { return }
        guard let page = response else { chatSync = .failed(tr("连不上 claude.ai")); return }
        if page.status == 401 || page.status == 403 { return needsLogin() }
        guard page.status == 200,
              let list = try? JSONSerialization.jsonObject(with: Data(page.text.utf8)) as? [[String: Any]] else {
            chatSync = .failed(tr("返回了无法识别的内容（\(page.status)）"))
            return
        }
        var index = ledger.loadIndex()
        chatCount = list.count
        let changed = list.filter { c in
            guard let id = c["uuid"] as? String, UUID(uuidString: id) != nil,
                  let updated = c["updated_at"] as? String else { return false }
            return index[id] != updated
        }
        var wrote = 0
        var failure: String?
        for c in changed.prefix(Self.chatBatch) {
            guard current() else { return }
            guard let id = c["uuid"] as? String, let updated = c["updated_at"] as? String else { continue }
            let path = "/api/organizations/\(organization)/chat_conversations/\(id)?tree=True&rendering_mode=messages&render_all_tools=true"
            let response = await reader.fetch(path)
            guard current() else { return }
            guard let reply = response else { failure = tr("连不上 claude.ai"); break }
            if reply.status == 401 || reply.status == 403 { return needsLogin() }
            if reply.status == 429 { failure = tr("请求过于频繁，稍后继续"); break }
            if reply.status == 200,
               let conversation = try? JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any],
               ledger.write(conversation: conversation, id: id) {
                if defaults.bool(forKey: "archiveEnabled"), let transcriptArchive {
                    let rows = ChatArchive.webMessages(conversation)
                    do {
                        try await transcriptArchive.captureWeb(rows, session: organization + "|" + id,
                                                               date: OfficialUsage.date(updated) ?? .now)
                    } catch {
                        failure = tr("部分对话未同步，稍后重试")
                        break
                    }
                    guard current() else { return }
                }
                index[id] = updated
                wrote += 1
            } else {
                failure = tr("部分对话未同步，稍后重试")
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
        guard current() else { return }
        if wrote > 0 { ledger.saveIndex(index) }
        chatSync = failure.map(ChatSync.failed) ?? .done(.now, remaining: changed.count - wrote)
        if wrote > 0 { onChatsUpdated?() }
    }

    private func clearScope() {
        let changed = chatScope != nil
        organization = nil
        chatScope = nil
        chatCount = 0
        usage = nil
        chatSync = .idle
        lastChatSync = .distantPast
        if changed { onChatsUpdated?(); onChange?() }
    }

    func disconnect() async {
        guard !disconnecting else { return }
        disconnecting = true
        generation &+= 1
        refreshing = false
        defaults.set(false, forKey: Self.flag)
        defaults.removeObject(forKey: Self.loginKey)
        status = .disconnected
        lastAttempt = .distantPast
        clearScope()
        await reader.disconnect()
        disconnecting = false
    }

    private func needsLogin() {
        generation &+= 1
        refreshing = false
        status = .needsLogin
        defaults.set(false, forKey: Self.flag)
        defaults.removeObject(forKey: Self.loginKey)
        clearScope()
    }

    private func fail(_ message: String) {
        status = .failed(message)
    }
}

/// Opens an address in an offscreen web view and returns what the page says.
@MainActor
private final class PageReader: NSObject, WKNavigationDelegate, ClaudeWebReader {
    private var webView: WKWebView?
    private var httpStatus = 0
    private var busy = false
    private var finish: ((Bool) -> Void)?

    /// One page at a time: a navigation would cancel a fetch running in the same view.
    private func enter() async -> Bool {
        while busy {
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return false }
        }
        guard !Task.isCancelled else { return false }
        busy = true
        return true
    }

    func disconnect() async {
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        finish?(false)
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let ours = records.filter { $0.displayName.contains("claude") || $0.displayName.contains("anthropic") }
        await store.removeData(ofTypes: types, for: ours)
    }

    func read(_ address: String) async -> (status: Int, text: String)? {
        guard let url = URL(string: address) else { return nil }
        guard await enter() else { return nil }
        defer { busy = false }
        let view = webView ?? WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 480))
        webView = view
        view.navigationDelegate = self
        httpStatus = 0
        let loaded = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            var resumed = false
            let once: (Bool) -> Void = { ok in
                guard !resumed else { return }
                resumed = true
                done.resume(returning: ok)
            }
            finish = once
            view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { once(false) }
        }
        finish = nil
        guard loaded else { return nil }
        let text = (try? await view.evaluateJavaScript("document.body ? document.body.innerText : ''")) as? String ?? ""
        return (httpStatus, text)
    }

    /// Runs a same-origin fetch in the page already open on claude.ai; needs a prior `read` of a claude.ai address.
    func fetch(_ path: String) async -> (status: Int, text: String)? {
        guard await enter() else { return nil }
        defer { busy = false }
        guard let view = webView, view.url?.host == "claude.ai", view.url?.scheme == "https" else { return nil }
        let script = """
        const r = await fetch(path, {credentials: 'same-origin', mode: 'same-origin', redirect: 'error',
                                     cache: 'no-store', signal: AbortSignal.timeout(20000)});
        return [r.status, await r.text()];
        """
        guard let result = try? await view.callAsyncJavaScript(script, arguments: ["path": path], contentWorld: .page),
              let pair = result as? [Any], pair.count == 2,
              let status = pair[0] as? Int, let text = pair[1] as? String else { return nil }
        return (status, text)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = response.response as? HTTPURLResponse { httpStatus = http.statusCode }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish?(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish?(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish?(false) }
}

/// A browser pane for signing in to claude.ai. Closes itself once the usage can be read.
struct ConnectClaudeSheet: View {
    @Environment(UsageStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @ViewState private var checking = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("连接 claude.ai")).font(.mono(13, weight: .semibold))
                    Text(store.settings.chatEnabled
                         ? tr("将下载对话在本机估算用量，仅保存标题、标识、时间、模型和用量。")
                         : tr("登录仅连接额度查询。开启对话统计后，才会下载对话到本机估算用量。"))
                        .font(.mono(10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(tr("我已登录")) { Task { await check() } }
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            SignInWebView { Task { await check() } }
        }
        .frame(width: 860, height: 640)
    }

    private func check() async {
        checking = true
        await store.account.refresh(manual: true, signingIn: true)
        checking = false
        if store.account.status == .connected { dismiss() }
    }
}

private struct SignInWebView: NSViewRepresentable {
    let onPageLoaded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPageLoaded: onPageLoaded) }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: "https://claude.ai/settings/usage")!))
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let onPageLoaded: () -> Void
        init(onPageLoaded: @escaping () -> Void) { self.onPageLoaded = onPageLoaded }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if webView.url?.path.contains("login") == false { onPageLoaded() }
        }

        /// Sign-in providers open in a new window; keep them in this pane.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}
