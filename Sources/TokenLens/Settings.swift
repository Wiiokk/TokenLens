import SwiftUI
import Security
import ServiceManagement
import LocalAuthentication

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: tr("跟随系统")
        case .light: tr("浅色")
        case .dark: tr("深色")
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
    case quota, tokens, cost, both, icon
    var id: String { rawValue }
    var label: String {
        switch self {
        case .quota: tr("剩余额度")
        case .tokens: tr("今日 Token")
        case .cost: tr("今日费用")
        case .both: tr("Token 与费用")
        case .icon: tr("仅图标")
        }
    }
}

/// Preferences persist locally. Changes to ledger inputs notify the store separately from appearance.
@MainActor
@Observable
final class AppSettings {
    let defaults: UserDefaults

    var homeProvider: HomeProvider {
        didSet { if oldValue != homeProvider { save("homeProvider", homeProvider.rawValue) } }
    }

    var currency: Currency {
        didSet {
            guard oldValue != currency else { return }
            priceBook.display = currency
            pricingRevision += 1
            save("currency", currency.rawValue)
        }
    }
    private var exchangeRate: Double
    var usdToCny: Double {
        get { exchangeRate }
        set {
            guard newValue.isFinite, newValue >= 0.0001, newValue != exchangeRate else { return }
            exchangeRate = newValue
            priceBook.usdToCny = newValue
            pricingRevision += 1
            save("usdToCny", newValue)
        }
    }
    var autoUpdateRate: Bool { didSet { save("autoUpdateRate", autoUpdateRate) } }
    var rateUpdatedAt: Date? { didSet { save("rateUpdatedAt", rateUpdatedAt) } }
    var units: UnitStyle { didSet { save("units", units.rawValue) } }
    var quotaPaceWindow: QuotaPaceWindow { didSet { defaults.set(quotaPaceWindow.rawValue, forKey: "quotaPaceWindow") } }
    var refreshSeconds: Int { didSet { save("refreshSeconds", refreshSeconds) } }

    var claudeEnabled: Bool { didSet { save("claudeEnabled", claudeEnabled) } }
    var claudeExtraPaths: [String] { didSet { save("claudeExtraPaths", claudeExtraPaths) } }
    var chatEnabled: Bool { didSet { save("chatEnabled", chatEnabled) } }
    var claudePath: String { didSet { save("claudePath", claudePath) } }
    var codexEnabled: Bool { didSet { save("codexEnabled", codexEnabled) } }
    var codexPath: String { didSet { save("codexPath", codexPath) } }
    var autoRefreshCodexQuota: Bool { didSet { save("autoRefreshCodexQuota", autoRefreshCodexQuota) } }
    var codexArchived: Bool { didSet { save("codexArchived", codexArchived) } }
    var antigravityEnabled: Bool { didSet { save("antigravityEnabled", antigravityEnabled) } }
    var antigravityPath: String { didSet { save("antigravityPath", antigravityPath) } }
    var harnessEnabled: Bool { didSet { save("harnessEnabled", harnessEnabled) } }
    var planOverride: ClaudePlan { didSet { save("planOverride", planOverride.rawValue) } }
    /// What the user actually pays per month in USD; 0 uses the plan's list price.
    var planPriceUSD: Double { didSet { save("planPriceUSD", planPriceUSD) } }
    /// Limits derived from a percentage the user read off Claude's own usage page: API-equivalent USD per window.
    var planCapSessionUSD: Double { didSet { save("planCapSessionUSD", planCapSessionUSD) } }
    var planCapWeekUSD: Double { didSet { save("planCapWeekUSD", planCapWeekUSD) } }
    var planCalibratedAt: Date? { didSet { save("planCalibratedAt", planCalibratedAt) } }
    /// Day of the month the subscription renews; 0 takes it from the subscription start date.
    var planBillingDay: Int { didSet { save("planBillingDay", planBillingDay) } }
    var harnessPath: String { didSet { save("harnessPath", harnessPath) } }

    private(set) var priceBook = PriceBook(rules: [], usdToCny: 1, display: .usd)
    private(set) var pricingRevision = 0
    var requestedPriceModel: String?
    private(set) var observedPrices: [ObservedPrices] = []
    private var publishedBook: PriceBook?
    var displayBook: PriceBook { publishedBook ?? priceBook }

    /// Change the currency of ledger labels in the same main-actor turn as their values.
    func publishDisplayBook(_ book: PriceBook) {
        publishedBook = book
        Fmt.currency = book.display
    }
    var rules: [PriceRule] {
        didSet {
            guard oldValue != rules else { return }
            rebuildPriceBook()
            saveRules()
        }
    }
    var autoUpdatePrices: Bool { didSet { defaults.set(autoUpdatePrices, forKey: "autoUpdatePrices") } }
    private(set) var officialHistory: [OfficialSchedule] = []
    private(set) var onlinePrices: [PriceRule] = []
    private(set) var onlinePricesUpdatedAt: Date?
    private(set) var onlinePricesLoading = false
    private(set) var onlinePricesError: String?
    @ObservationIgnored private var priceChecks = PriceCheckPolicy()

    private struct PriceCache: Codable {
        let checkedAt: Date
        let rules: [PriceRule]
        var history: [OfficialSchedule]? = nil
    }

    /// The entered amount stays in its original currency, including after rate changes.
    private var budgetValue: Double
    private var budgetCurrency: Currency
    var monthlyBudget: Double {
        get { priceBook.convert(budgetValue, from: budgetCurrency) }
        set {
            guard newValue.isFinite, newValue >= 0, newValue != monthlyBudget else { return }
            budgetValue = newValue
            budgetCurrency = currency
            save("budgetDefinition", ["amount": newValue, "currency": currency.rawValue])
        }
    }
    var budgetAlert: Double { didSet { save("budgetAlert", budgetAlert) } }
    var replyNotificationsEnabled: Bool { didSet { defaults.set(replyNotificationsEnabled, forKey: "replyNotificationsEnabled") } }
    @ObservationIgnored var onArchiveChange: (() -> Void)?
    var archiveEnabled: Bool { didSet {
        defaults.set(archiveEnabled, forKey: "archiveEnabled")
        onArchiveChange?()
    } }
    var archiveTools: Bool { didSet {
        defaults.set(archiveTools, forKey: "archiveTools")
        onArchiveChange?()
    } }
    var hudEnabled: Bool { didSet { defaults.set(hudEnabled, forKey: "hudEnabled") } }
    var hudEdge: String { didSet { defaults.set(hudEdge, forKey: "hudEdge") } }
    var hudScreen: String { didSet { defaults.set(hudScreen, forKey: "hudScreen") } }
    var monthlyFees: [String: Double] { didSet { defaults.set(monthlyFees, forKey: "monthlyFees") } }
    var consentNotificationsEnabled: Bool { didSet { defaults.set(consentNotificationsEnabled, forKey: "consentNotificationsEnabled") } }
    var budgetNotify: Bool { didSet { save("budgetNotify", budgetNotify) } }
    var lastAlertMonth: String { didSet { save("lastAlertMonth", lastAlertMonth) } }

    var theme: ThemeMode { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    var tint: Double { didSet { defaults.set(tint, forKey: "tint") } }
    var aurora: Bool { didSet { defaults.set(aurora, forKey: "aurora") } }
    var codeFont: Bool { didSet { Typography.mono = codeFont; defaults.set(codeFont, forKey: "codeFont") } }
    var glassPanels: Bool { didSet { defaults.set(glassPanels, forKey: "glassPanels") } }
    var gridBackdrop: Bool { didSet { defaults.set(gridBackdrop, forKey: "gridBackdrop") } }
    var menuBarMode: MenuBarMode { didSet { defaults.set(menuBarMode.rawValue, forKey: "menuBarMode") } }

    var deepSeekBalance: DeepSeekBalance?
    var deepSeekError: String?
    var rateError: String?

    @ObservationIgnored var onChange: (() -> Void)?

    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    init(defaults: UserDefaults = .standard, deepSeekKeyExists: () -> Bool = { Keychain.exists("deepseek-api-key") }) {
        self.defaults = defaults
        hasDeepSeekKey = !AppPreferences.isDemo && deepSeekKeyExists()
        let d = defaults
        homeProvider = HomeProvider(rawValue: d.string(forKey: "homeProvider") ?? "") ?? .chatgpt
        currency = Currency(rawValue: d.string(forKey: "currency") ?? "") ?? .cny
        let savedRate = d.double(forKey: "usdToCny")
        exchangeRate = savedRate.isFinite && savedRate >= 0.0001 ? savedRate : 6.6774
        autoUpdateRate = d.object(forKey: "autoUpdateRate") as? Bool ?? true
        rateUpdatedAt = d.object(forKey: "rateUpdatedAt") as? Date
        units = UnitStyle(rawValue: d.string(forKey: "units") ?? "") ?? AppLanguage.current.defaultUnits
        quotaPaceWindow = QuotaPaceWindow(rawValue: d.string(forKey: "quotaPaceWindow") ?? "") ?? .automatic
        refreshSeconds = d.object(forKey: "refreshSeconds") as? Int ?? 300
        claudeEnabled = d.object(forKey: "claudeEnabled") as? Bool ?? true
        claudeExtraPaths = d.stringArray(forKey: "claudeExtraPaths") ?? []
        chatEnabled = ChatLedger.isEnabled(in: d)
        claudePath = d.string(forKey: "claudePath") ?? Self.home + "/.claude/projects"
        codexEnabled = d.object(forKey: "codexEnabled") as? Bool ?? true
        codexPath = d.string(forKey: "codexPath") ?? Self.home + "/.codex"
        autoRefreshCodexQuota = d.object(forKey: "autoRefreshCodexQuota") as? Bool ?? true
        codexArchived = d.object(forKey: "codexArchived") as? Bool ?? true
        antigravityEnabled = d.object(forKey: "antigravityEnabled") as? Bool ?? true
        antigravityPath = d.string(forKey: "antigravityPath") ?? Self.home + "/.gemini"
        harnessEnabled = d.object(forKey: "harnessEnabled") as? Bool ?? true
        planOverride = ClaudePlan(rawValue: d.string(forKey: "planOverride") ?? "") ?? .auto
        planPriceUSD = d.object(forKey: "planPriceUSD") as? Double ?? 0
        planCapSessionUSD = d.object(forKey: "planCapSessionUSD") as? Double ?? 0
        planCapWeekUSD = d.object(forKey: "planCapWeekUSD") as? Double ?? 0
        planCalibratedAt = d.object(forKey: "planCalibratedAt") as? Date
        planBillingDay = d.object(forKey: "planBillingDay") as? Int ?? 0
        harnessPath = d.string(forKey: "harnessPath") ?? Self.home + "/.dsh"
        let version = d.integer(forKey: "priceRulesVersion")
        let currentRulesVersion = 6
        if let data = d.data(forKey: "rules"), let saved = try? JSONDecoder().decode([PriceRule].self, from: data) {
            var updated = version < 1 ? Pricing.migrate(saved, addMissingTerra: false) : saved
            if version < 2 { updated = Pricing.migrateProviders(updated) }
            if version < 3 { updated = Pricing.migrateRetention(updated) }
            if version < 4 { updated = Pricing.migrateAstra63(updated) }
            if version < 5 { updated = Pricing.migrateClaude52(updated) }
            if version < 6 { updated = Pricing.migrateOpenAIDecember(updated) }
            rules = updated
            if version < currentRulesVersion, let migrated = try? JSONEncoder().encode(updated) {
                d.set(migrated, forKey: "rules")
                d.set(currentRulesVersion, forKey: "priceRulesVersion")
            }
        } else {
            rules = Pricing.defaults
            if d.object(forKey: "rules") == nil && version < currentRulesVersion {
                d.set(currentRulesVersion, forKey: "priceRulesVersion")
            }
        }
        autoUpdatePrices = d.bool(forKey: "autoUpdatePrices")
        if let data = d.data(forKey: "officialOpenAIPricing"),
           let cache = try? JSONDecoder().decode(PriceCache.self, from: data),
           Self.validOfficialRules(cache.rules) {
            onlinePrices = cache.rules
            onlinePricesUpdatedAt = cache.checkedAt
            let history = (cache.history ?? []).filter { Self.validOfficialRules($0.rules) }
            officialHistory = OfficialSchedule.updating(history, with: cache.rules, at: cache.checkedAt)
        }
        if let saved = d.dictionary(forKey: "budgetDefinition"), let amount = saved["amount"] as? Double,
           amount.isFinite, amount >= 0, let raw = saved["currency"] as? String, let unit = Currency(rawValue: raw) {
            budgetValue = amount
            budgetCurrency = unit
        } else {
            // Legacy preferences held only a number, interpreted in the saved display currency.
            let legacy = d.double(forKey: "monthlyBudget")
            let unit = Currency(rawValue: d.string(forKey: "currency") ?? "") ?? .cny
            budgetValue = legacy.isFinite ? max(0, legacy) : 0
            budgetCurrency = unit
            if legacy.isFinite, legacy > 0 {
                d.set(["amount": legacy, "currency": unit.rawValue], forKey: "budgetDefinition")
            }
        }
        budgetAlert = d.object(forKey: "budgetAlert") as? Double ?? 0.8
        replyNotificationsEnabled = d.bool(forKey: "replyNotificationsEnabled")
        archiveEnabled = d.bool(forKey: "archiveEnabled")
        archiveTools = d.bool(forKey: "archiveTools")
        hudEnabled = d.object(forKey: "hudEnabled") as? Bool ?? true
        hudEdge = d.string(forKey: "hudEdge") ?? "notch"
        hudScreen = d.string(forKey: "hudScreen") ?? ""
        monthlyFees = d.dictionary(forKey: "monthlyFees") as? [String: Double] ?? [:]
        consentNotificationsEnabled = d.bool(forKey: "consentNotificationsEnabled")
        budgetNotify = d.object(forKey: "budgetNotify") as? Bool ?? false
        lastAlertMonth = d.string(forKey: "lastAlertMonth") ?? ""
        theme = ThemeMode(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        tint = d.object(forKey: "tint") as? Double ?? 0.12
        aurora = d.object(forKey: "aurora") as? Bool ?? true
        codeFont = d.object(forKey: "codeFont") as? Bool ?? true
        glassPanels = d.object(forKey: "glassPanels") as? Bool ?? true
        gridBackdrop = d.object(forKey: "gridBackdrop") as? Bool ?? true
        menuBarMode = MenuBarMode(rawValue: d.string(forKey: "menuBarMode") ?? "") ?? .quota
        if let data = d.data(forKey: "observedPriceBooks"),
           let snapshots = try? JSONDecoder().decode([ObservedPrices].self, from: data) {
            observedPrices = snapshots
        }
        rebuildPriceBook()
        syncFormatting()
    }

    private func rebuildPriceBook() {
        priceBook = PriceBook(rules: rules, usdToCny: usdToCny, display: currency, online: onlinePrices)
        let current = ObservedPrices(date: .now, local: rules, online: onlinePrices)
        if observedPrices.last?.matches(current) != true {
            observedPrices = Array((observedPrices + [current]).suffix(24))
            if let data = try? JSONEncoder().encode(observedPrices) {
                defaults.set(data, forKey: "observedPriceBooks")
            }
        }
        pricingRevision += 1
    }

    func observeMissingPrices(_ models: [String: Date]) {
        priceChecks.missing = models
        guard autoUpdatePrices, !models.isEmpty else { return }
        Task { @MainActor [weak self] in await self?.refreshOnlinePricesIfStale() }
    }

    func refreshOnlinePricesIfStale() async {
        guard autoUpdatePrices, priceChecks.due(lastSuccess: onlinePricesUpdatedAt, now: .now) else { return }
        await refreshOnlinePrices()
    }

    func refreshOnlinePrices(fetch: () async throws -> [PriceRule] = { try await OnlinePricing.fetch() }) async {
        guard !onlinePricesLoading else { return }
        onlinePricesLoading = true
        onlinePricesError = nil
        priceChecks.recordAttempt(at: .now)
        defer { onlinePricesLoading = false }
        do {
            var prices = try await fetch()
            try Task.checkCancellation()
            guard Self.validOfficialRules(prices) else { throw OnlinePricing.Failure.format }
            // Row identity stays stable across identical downloads.
            let oldIDs = Dictionary(uniqueKeysWithValues: onlinePrices.map { ($0.key, $0.id) })
            for index in prices.indices {
                if let existing = oldIDs[prices[index].key] { prices[index].id = existing }
            }
            prices.sort { $0.key < $1.key }
            let now = Date()
            let history = OfficialSchedule.updating(officialHistory, with: prices, at: now)
            let data = try JSONEncoder().encode(PriceCache(checkedAt: now, rules: prices, history: history))
            defaults.set(data, forKey: "officialOpenAIPricing")
            officialHistory = history
            onlinePricesUpdatedAt = now
            if onlinePrices != prices {
                onlinePrices = prices
                rebuildPriceBook()
                onChange?()
            }
        } catch is CancellationError {
            return
        } catch {
            onlinePricesError = error.localizedDescription
        }
    }

    private static func validOfficialRules(_ rules: [PriceRule]) -> Bool {
        guard !rules.isEmpty, rules.count <= 2000, Set(rules.map(\.key)).count == rules.count else { return false }
        return rules.allSatisfy { rule in
            if let factor = rule.publishedFastFactor, !factor.isFinite || factor < 1 { return false }
            if let threshold = rule.longThreshold {
                guard threshold > 0, rule.longInput != nil, rule.longOutput != nil,
                      rule.longCacheRead != nil || rule.longCacheReadUnavailable == true else { return false }
            }
            let rates: [Double?] = [rule.input, rule.output, rule.cacheRead, rule.cacheWrite,
                                    rule.longInput, rule.longOutput, rule.longCacheRead, rule.longCacheWrite,
                                    rule.cacheWrite12h, rule.longCacheWrite12h]
            return !rule.key.isEmpty && rule.vendor == .openai && rule.match == .exact && rule.currency == .usd
                && rates.compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
        }
    }

    var hasCustomRules: Bool {
        rules.count != Pricing.defaults.count || !zip(rules, Pricing.defaults).allSatisfy { $0.hasSameTerms(as: $1) }
    }

    func resetRules() { rules = Pricing.defaults }

    var loadConfig: LoadConfig {
        LoadConfig(claudeEnabled: claudeEnabled, claudePath: claudePath, claudeExtra: claudeExtraPaths,
                   codexEnabled: codexEnabled, codexPath: codexPath, codexArchived: codexArchived,
                   harnessEnabled: harnessEnabled, harnessPath: harnessPath, chatEnabled: chatEnabled,
                   antigravityEnabled: antigravityEnabled, antigravityPath: antigravityPath)
    }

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
        Fmt.currency = displayBook.display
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
                rateError = tr("汇率服务返回了无效数据")
                return
            }
            rateError = nil
            usdToCny = (cny * 10_000).rounded() / 10_000
            rateUpdatedAt = .now
        } catch {
            rateError = tr("更新失败：\(error.localizedDescription)")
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

    private(set) var hasDeepSeekKey: Bool
    // Changing a local build can invalidate a previous Keychain authorization.
    // A view lifecycle event must never decrypt a password, even for a previously allowed app.
    @ObservationIgnored private var cachedKey: String?

    private(set) var deepSeekAccountRevision = 0
    private(set) var refreshingDeepSeekBalance = false
    private(set) var deepSeekBalanceAt: Date?
    @ObservationIgnored private var deepSeekBalanceAttempt: Date?

    /// Clear account-specific observations only after the keychain accepted the change.
    @discardableResult
    func saveDeepSeekKey(_ key: String) -> String {
        guard !AppPreferences.isDemo else { return tr("演示模式仅显示合成数据") }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty || DeepSeekBalanceClient.acceptsKey(trimmed) else {
            return tr("格式不对：DeepSeek 的 API Key 以 sk- 开头")
        }
        let removing = trimmed.isEmpty
        let status = removing ? Keychain.delete("deepseek-api-key") : Keychain.write("deepseek-api-key", trimmed)
        guard status == errSecSuccess || (removing && status == errSecItemNotFound) else { return Keychain.message(status) }

        deepSeekAccountRevision += 1
        hasDeepSeekKey = !removing
        cachedKey = removing ? nil : trimmed
        deepSeekBalance = nil
        deepSeekBalanceAt = nil
        deepSeekBalanceAttempt = nil
        deepSeekError = nil
        refreshingDeepSeekBalance = false
        return removing ? tr("已清除") : tr("已保存到钥匙串")
    }

    func refreshDeepSeekBalance(
        manual: Bool,
        readSecret: @escaping @Sendable () -> String? = { Keychain.read("deepseek-api-key") },
        fetch: (String) async throws(DeepSeekBalance.BalanceError) -> DeepSeekBalance = DeepSeekBalanceClient.fetch(key:)
    ) async {
        guard !AppPreferences.isDemo, hasDeepSeekKey, !refreshingDeepSeekBalance,
              !Task.isCancelled, manual || cachedKey != nil else { return }
        if !manual, let last = deepSeekBalanceAttempt, Date.now.timeIntervalSince(last) < 300 { return }
        deepSeekBalanceAttempt = .now
        let revision = deepSeekAccountRevision
        refreshingDeepSeekBalance = true
        deepSeekError = nil
        defer { if revision == deepSeekAccountRevision { refreshingDeepSeekBalance = false } }

        if cachedKey == nil {
            // Only a direct user action can reach this branch. Keep authorization
            // independent of a transient SwiftUI view's lifetime.
            let key = await Task.detached(priority: .userInitiated) { readSecret() }.value
            guard revision == deepSeekAccountRevision, !Task.isCancelled else { return }
            cachedKey = key
        }
        guard let key = cachedKey else { deepSeekError = tr("未能读取钥匙串中的 API Key"); return }
        do {
            let result = try await fetch(key)
            guard revision == deepSeekAccountRevision, !Task.isCancelled else { return }
            deepSeekBalance = result
            deepSeekBalanceAt = Date()
        } catch {
            guard revision == deepSeekAccountRevision, !Task.isCancelled else { return }
            deepSeekError = error.message
        }
    }

    // Retain legacy budget settings for existing installations. No alerts are scheduled.

    func shouldNotifyBudget(spent: Double, monthKey: String) -> Bool {
        budgetNotify && monthlyBudget > 0 && spent >= monthlyBudget * budgetAlert && lastAlertMonth != monthKey
    }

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

    /// Updates the item in place when it exists. An item left by an earlier (differently signed) build
    /// can refuse deletion, so a delete-then-add would hit errSecDuplicateItem and silently keep the old value.
    @discardableResult
    static func write(_ account: String, _ value: String) -> OSStatus {
        let match: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let data = Data(value.utf8)
        var status = SecItemUpdate(match as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = match
            add[kSecValueData as String] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status
    }

    /// Passive setup only checks metadata, without presenting authentication UI.
    static func exists(_ account: String) -> Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecUseAuthenticationContext as String: context,
                                    kSecAttrAccount as String: account, kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    static func message(_ status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? tr("未知错误")
        return "\(text)（\(status)）"
    }

    @discardableResult
    static func delete(_ account: String) -> OSStatus {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        return SecItemDelete(query as CFDictionary)
    }
}
