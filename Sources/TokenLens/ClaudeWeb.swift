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

/// Reads the official numbers through a web session the user signs in to themselves (ConnectClaudeSheet).
/// The session stays in WebKit's own storage; this code never sees a password or cookie, it only opens
/// the account's usage address and reads the JSON the page shows. The address is not a published API,
/// so failures fall back to the local estimate.
@MainActor @Observable
final class ClaudeAccount {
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
    @ObservationIgnored private let reader = PageReader()
    @ObservationIgnored private var quotaObserver: NSObjectProtocol?
    private static let flag = "claudeWebConnected"

    init() {
        status = UserDefaults.standard.bool(forKey: Self.flag) ? .checking : .disconnected
    }

    var isConnected: Bool { UserDefaults.standard.bool(forKey: Self.flag) }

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

    /// `manual` skips the throttle: the user just signed in or pressed refresh.
    func refresh(manual: Bool = false) async {
        guard manual || isConnected else { return }
        if !manual, Date().timeIntervalSince(lastAttempt) < 180 { return }
        lastAttempt = .now
        if usage == nil { status = .checking }

        if organization == nil {
            guard let page = await reader.read("https://claude.ai/api/organizations") else {
                return fail("连不上 claude.ai")
            }
            guard page.status == 200, let data = page.text.data(using: .utf8),
                  let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                return needsLogin(manual: manual)
            }
            let ids = list.compactMap { $0["uuid"] as? String }
            let known = ClaudePlan.organizationId()
            organization = ids.first { $0 == known } ?? ids.first
        }
        guard let organization else { return needsLogin(manual: manual) }
        guard let page = await reader.read("https://claude.ai/api/organizations/\(organization)/usage") else {
            return fail("连不上 claude.ai")
        }
        guard page.status == 200, let data = page.text.data(using: .utf8),
              let parsed = OfficialUsage.parse(data, at: .now) else {
            return page.status == 401 || page.status == 403 ? needsLogin(manual: manual) : fail("claude.ai 返回了无法识别的内容")
        }
        await Task.detached(priority: .utility) { WebQuotaHistory.append(parsed, organization: organization) }.value
        usage = parsed
        status = .connected
        UserDefaults.standard.set(true, forKey: Self.flag)
        onChange?()
        await syncChats()
    }

    /// Copies the account's conversations into the local ledger as estimated usage. Only conversations changed
    /// since the last sync are read, and no message text is kept.
    func syncChats(manual: Bool = false) async {
        guard ChatLedger.isEnabled, isConnected || manual, chatSync != .syncing else { return }
        if !manual, Date().timeIntervalSince(lastChatSync) < 600 { return }
        lastChatSync = .now
        guard let organization else { return }
        chatSync = .syncing
        guard let page = await reader.fetch("/api/organizations/\(organization)/chat_conversations?limit=1000") else {
            chatSync = .failed("连不上 claude.ai")
            return
        }
        guard page.status == 200,
              let list = (try? JSONSerialization.jsonObject(with: Data(page.text.utf8))) as? [[String: Any]] else {
            chatSync = .failed(page.status == 401 || page.status == 403 ? "登录已过期，请重新连接" : "返回了无法识别的内容（\(page.status)）")
            return
        }
        var index = ChatLedger.loadIndex()
        chatCount = list.count
        let changed = list.filter { c in
            guard let id = c["uuid"] as? String, let updated = c["updated_at"] as? String else { return false }
            return index[id] != updated
        }
        var wrote = false
        var failure: String?
        for c in changed.prefix(Self.chatBatch) {
            guard let id = c["uuid"] as? String, let updated = c["updated_at"] as? String else { continue }
            let path = "/api/organizations/\(organization)/chat_conversations/\(id)?tree=True&rendering_mode=messages&render_all_tools=true"
            guard let reply = await reader.fetch(path) else { failure = "连不上 claude.ai"; break }
            if reply.status == 429 { failure = "请求过于频繁，稍后继续"; break }
            guard reply.status == 200,
                  let conversation = (try? JSONSerialization.jsonObject(with: Data(reply.text.utf8))) as? [String: Any] else { continue }
            if ChatLedger.write(conversation: conversation, id: id) {
                index[id] = updated
                wrote = true
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        if wrote { ChatLedger.saveIndex(index) }
        let remaining = list.count(where: { c in
            guard let id = c["uuid"] as? String, let updated = c["updated_at"] as? String else { return false }
            return index[id] != updated
        })
        if let failure {
            chatSync = .failed(failure)
        } else {
            chatSync = .done(.now, remaining: remaining)
        }
        if wrote { onChatsUpdated?() }
    }

    func disconnect() async {
        UserDefaults.standard.set(false, forKey: Self.flag)
        usage = nil
        organization = nil
        status = .disconnected
        chatSync = .idle
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let ours = records.filter { $0.displayName.contains("claude") || $0.displayName.contains("anthropic") }
        await store.removeData(ofTypes: types, for: ours)
        onChange?()
    }

    private func needsLogin(manual: Bool) {
        organization = nil
        status = isConnected ? .needsLogin : .disconnected
        if !manual { onChange?() }
    }

    private func fail(_ message: String) {
        status = .failed(message)
    }
}

/// Opens an address in an offscreen web view and returns what the page says.
@MainActor
private final class PageReader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var httpStatus = 0
    private var busy = false
    private var finish: ((Bool) -> Void)?

    /// One page at a time: a navigation would cancel a fetch running in the same view.
    private func enter() async {
        while busy { try? await Task.sleep(for: .milliseconds(60)) }
        busy = true
    }

    func read(_ address: String) async -> (status: Int, text: String)? {
        guard let url = URL(string: address) else { return nil }
        await enter()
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
    func fetch(_ path: String, headers: [String: String] = [:]) async -> (status: Int, text: String)? {
        await enter()
        defer { busy = false }
        guard let view = webView else { return nil }
        let script = "const r = await fetch(path, {credentials: 'include', headers}); return [r.status, await r.text()];"
        guard let result = try? await view.callAsyncJavaScript(script, arguments: ["path": path, "headers": headers], contentWorld: .page),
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
                    Text("连接 claude.ai").font(.mono(13, weight: .semibold))
                    Text("请你自己在下面登录。Token Lens 不接触密码，只读取账户的用量页。若 Google 登录被拦截，请改用邮箱验证码。")
                        .font(.mono(10.5)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button("我已登录") { Task { await check() } }
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            SignInWebView { Task { await check() } }
        }
        .frame(width: 860, height: 640)
    }

    private func check() async {
        checking = true
        await store.account.refresh(manual: true)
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
