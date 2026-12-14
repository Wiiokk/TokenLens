import SwiftUI
import Security
import ServiceManagement
import UserNotifications

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum MenuBarMode: String, CaseIterable, Identifiable {
    case tokens, cost, both, icon
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tokens: "今日 Token"
        case .cost: "今日费用"
        case .both: "Token 与费用"
        case .icon: "仅图标"
        }
    }
}

/// User preferences, persisted to UserDefaults. Every change calls `onChange` so the store can rebuild.
@MainActor
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    var currency: Currency { didSet { save("currency", currency.rawValue) } }
    var usdToCny: Double { didSet { save("usdToCny", usdToCny) } }
    var autoUpdateRate: Bool { didSet { save("autoUpdateRate", autoUpdateRate) } }
    var rateUpdatedAt: Date? { didSet { save("rateUpdatedAt", rateUpdatedAt) } }
    var units: UnitStyle { didSet { save("units", units.rawValue) } }
    var refreshSeconds: Int { didSet { save("refreshSeconds", refreshSeconds) } }

    var claudeEnabled: Bool { didSet { save("claudeEnabled", claudeEnabled) } }
    var claudePath: String { didSet { save("claudePath", claudePath) } }
    var codexEnabled: Bool { didSet { save("codexEnabled", codexEnabled) } }
    var codexPath: String { didSet { save("codexPath", codexPath) } }
    var codexArchived: Bool { didSet { save("codexArchived", codexArchived) } }
    var harnessEnabled: Bool { didSet { save("harnessEnabled", harnessEnabled) } }
    var harnessPath: String { didSet { save("harnessPath", harnessPath) } }

    var rules: [PriceRule] { didSet { saveRules() } }

    var monthlyBudget: Double { didSet { save("monthlyBudget", monthlyBudget) } }
    var budgetAlert: Double { didSet { save("budgetAlert", budgetAlert) } }
    var budgetNotify: Bool { didSet { save("budgetNotify", budgetNotify) } }
    var lastAlertMonth: String { didSet { save("lastAlertMonth", lastAlertMonth) } }

    var theme: ThemeMode { didSet { save("theme", theme.rawValue) } }
    var tint: Double { didSet { save("tint", tint) } }
    var aurora: Bool { didSet { save("aurora", aurora) } }
    var codeFont: Bool { didSet { save("codeFont", codeFont) } }
    var glassPanels: Bool { didSet { save("glassPanels", glassPanels) } }
    var gridBackdrop: Bool { didSet { save("gridBackdrop", gridBackdrop) } }
    var menuBarMode: MenuBarMode { didSet { save("menuBarMode", menuBarMode.rawValue) } }

    var deepSeekBalance: DeepSeekBalance?
    var deepSeekError: String?
    var rateError: String?

    @ObservationIgnored var onChange: (() -> Void)?

    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    init() {
        let d = UserDefaults.standard
        currency = Currency(rawValue: d.string(forKey: "currency") ?? "") ?? .cny
        usdToCny = d.object(forKey: "usdToCny") as? Double ?? 6.6774
        autoUpdateRate = d.object(forKey: "autoUpdateRate") as? Bool ?? true
        rateUpdatedAt = d.object(forKey: "rateUpdatedAt") as? Date
        units = UnitStyle(rawValue: d.string(forKey: "units") ?? "") ?? .chinese
        refreshSeconds = d.object(forKey: "refreshSeconds") as? Int ?? 300
        claudeEnabled = d.object(forKey: "claudeEnabled") as? Bool ?? true
        claudePath = d.string(forKey: "claudePath") ?? Self.home + "/.claude/projects"
        codexEnabled = d.object(forKey: "codexEnabled") as? Bool ?? true
        codexPath = d.string(forKey: "codexPath") ?? Self.home + "/.codex"
        codexArchived = d.object(forKey: "codexArchived") as? Bool ?? true
        harnessEnabled = d.object(forKey: "harnessEnabled") as? Bool ?? true
        harnessPath = d.string(forKey: "harnessPath") ?? Self.home + "/.dsh"
        if let data = d.data(forKey: "rules"), let saved = try? JSONDecoder().decode([PriceRule].self, from: data) {
            rules = saved
        } else {
            rules = Pricing.defaults
        }
        monthlyBudget = d.object(forKey: "monthlyBudget") as? Double ?? 0
        budgetAlert = d.object(forKey: "budgetAlert") as? Double ?? 0.8
        budgetNotify = d.object(forKey: "budgetNotify") as? Bool ?? false
        lastAlertMonth = d.string(forKey: "lastAlertMonth") ?? ""
        theme = ThemeMode(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        tint = d.object(forKey: "tint") as? Double ?? 0.12
        aurora = d.object(forKey: "aurora") as? Bool ?? true
        codeFont = d.object(forKey: "codeFont") as? Bool ?? true
        glassPanels = d.object(forKey: "glassPanels") as? Bool ?? false
        gridBackdrop = d.object(forKey: "gridBackdrop") as? Bool ?? true
        menuBarMode = MenuBarMode(rawValue: d.string(forKey: "menuBarMode") ?? "") ?? .tokens
        syncFormatting()
    }

    var priceBook: PriceBook { PriceBook(rules: rules, usdToCny: usdToCny, display: currency) }

    var hasCustomRules: Bool { rules != Pricing.defaults }

    func resetRules() { rules = Pricing.defaults }

    private func save(_ key: String, _ value: Any?) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        syncFormatting()
        onChange?()
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: "rules") }
        onChange?()
    }

    private func syncFormatting() {
        Fmt.currency = currency
        Fmt.units = units
        Typography.mono = codeFont
    }

    // MARK: Exchange rate

    func refreshRateIfStale() async {
        guard autoUpdateRate else { return }
        if let t = rateUpdatedAt, Date().timeIntervalSince(t) < 12 * 3600 { return }
        await refreshRate()
    }

    func refreshRate() async {
        struct Reply: Decodable { let result: String; let rates: [String: Double] }
        do {
            let url = URL(string: "https://open.er-api.com/v6/latest/USD")!
            let (data, _) = try await URLSession.shared.data(from: url)
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            guard reply.result == "success", let cny = reply.rates["CNY"], cny > 0 else {
                rateError = "汇率服务返回了无效数据"
                return
            }
            rateError = nil
            usdToCny = (cny * 10_000).rounded() / 10_000
            rateUpdatedAt = .now
        } catch {
            rateError = "更新失败：\(error.localizedDescription)"
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                loginError = error.localizedDescription
            }
        }
    }
    var loginError: String?

    // MARK: DeepSeek balance

    var hasDeepSeekKey: Bool { Keychain.read("deepseek-api-key") != nil }

    func saveDeepSeekKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { Keychain.delete("deepseek-api-key") } else { Keychain.write("deepseek-api-key", trimmed) }
        deepSeekBalance = nil
        deepSeekError = nil
    }

    func refreshDeepSeekBalance() async {
        guard let key = Keychain.read("deepseek-api-key") else { return }
        var request = URLRequest(url: URL(string: "https://api.deepseek.com/user/balance")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                deepSeekError = http.statusCode == 401 ? "API Key 无效（401）" : "请求失败（HTTP \(http.statusCode)）"
                return
            }
            deepSeekBalance = try JSONDecoder().decode(DeepSeekBalance.self, from: data)
            deepSeekError = nil
        } catch {
            deepSeekError = "查询失败：\(error.localizedDescription)"
        }
    }

    // MARK: Budget notification

    func notifyBudgetIfNeeded(spent: Double, monthKey: String) {
        guard budgetNotify, monthlyBudget > 0, spent >= monthlyBudget * budgetAlert, lastAlertMonth != monthKey else { return }
        lastAlertMonth = monthKey
        let content = UNMutableNotificationContent()
        content.title = "Token Lens 预算提醒"
        content.body = "本月 API 等价费用已达 \(Fmt.money(spent))，为预算 \(Fmt.money(monthlyBudget)) 的 \(Fmt.percent(spent / monthlyBudget, digits: 0))。"
        let request = UNNotificationRequest(identifier: "budget-\(monthKey)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}

struct DeepSeekBalance: Decodable, Sendable {
    struct Info: Decodable, Sendable {
        let currency: String
        let total_balance: String
        let granted_balance: String
        let topped_up_balance: String
    }
    let is_available: Bool
    let balance_infos: [Info]
}

/// Minimal generic-password Keychain wrapper.
enum Keychain {
    private static let service = "local.tokenlens.app"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ account: String, _ value: String) {
        delete(account)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8)]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}
