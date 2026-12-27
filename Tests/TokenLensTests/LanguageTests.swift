import Foundation
import Testing
@testable import TokenLens

struct LanguageTests {
    @Test func resolvesPreferencesAndSystemLanguagesInOrder() {
        #expect(AppLanguage.resolve("ko", preferred: ["zh-Hans"]) == .korean)
        #expect(AppLanguage.resolve("zh-Hans", preferred: ["en-US"]) == .chinese)
        #expect(AppLanguage.resolve("en", preferred: ["ko-KR"]) == .english)
        #expect(AppLanguage.resolve("system", preferred: ["sv", "KO_kr", "en"]) == .korean)
        #expect(AppLanguage.resolve(nil, preferred: ["zh-Hans-CN", "en"]) == .chinese)
        #expect(AppLanguage.resolve("obsolete", preferred: ["it", "en-GB", "ko"]) == .english)
        #expect(AppLanguage.resolve("ja", preferred: ["de"]) == .japanese)
        #expect(AppLanguage.resolve("system", preferred: ["sv", "ja-JP"]) == .japanese)
        #expect(AppLanguage.resolve("system", preferred: ["es-MX", "en-US"]) == .spanish)
        #expect(AppLanguage.resolve(nil, preferred: ["fr-CA"]) == .french)
        #expect(AppLanguage.resolve("invalid", preferred: ["de-AT", "en"]) == .german)
        #expect(AppLanguage.resolve("pt_BR", preferred: ["en"]) == .brazilianPortuguese)
        #expect(AppLanguage.resolve(nil, preferred: ["pt-PT"]) == .brazilianPortuguese)
        #expect(AppLanguage.japanese.defaultUnits == .chinese)
        #expect(AppLanguage.brazilianPortuguese.defaultUnits == .western)
        #expect(AppLanguage.resolve(nil, preferred: []) == .english)
    }

    @Test func bundledCatalogsShareKeysAndInterpolationSlots() throws {
        let source = AppLanguage.chinese.catalog()
        try #require(!source.isEmpty)
        let keys = Set(source.keys)
        let slot = try NSRegularExpression(pattern: #"\{[0-9]+\}"#)
        let format = try NSRegularExpression(pattern: #"%[+0-9.]*[df@%]"#)
        func arguments(_ text: String) -> [String] {
            format.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).map {
                (text as NSString).substring(with: $0.range)
            }
        }
        func placeholders(_ text: String) -> [String] {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            return slot.matches(in: text, range: range).map {
                (text as NSString).substring(with: $0.range)
            }.sorted()
        }

        for language in AppLanguage.allCases where language != .system {
            let catalog = language.catalog()
            // The short/long trend display uses one fixed-size tile per character.
            for key in ["短", "长", "期"] {
                #expect(catalog[key]?.count == 1, "\(language.rawValue) invalid tile \(key)")
            }
            let differences = keys.symmetricDifference(Set(catalog.keys))
            #expect(differences.isEmpty, "\(language.rawValue) missing or extra keys \(differences.prefix(5))")
            // Translators can reorder slots. Missing and repeated values both matter.
            let invalid = catalog.compactMap { key, text in
                text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                    placeholders(key) != placeholders(text) ||
                    // printf arguments are positional. Keep their order and types.
                    (key.contains("%") && arguments(key) != arguments(text)) ? key : nil
            }
            #expect(invalid.isEmpty, "\(language.rawValue) invalid entries \(invalid.prefix(5))")
        }
    }

    @MainActor @Test func companionGalleryAndCareControlsHaveTranslations() {
        let labels = PetAtlas.shared.items.map(\.name) + ["日常互动", "陪小绫玩", "投喂", "动作图鉴", "专注计时", "1 次调用"]
        for language in AppLanguage.allCases where language != .system {
            let catalog = language.catalog()
            let missing = labels.filter { catalog[$0]?.isEmpty != false }
            #expect(missing.isEmpty, "\(language.rawValue) missing companion labels \(missing)")
        }
    }

    @Test func simulationPricesStayTogetherInEveryLocale() {
        let price = "$12.30"
        let cheaper: InterfaceText = "对比模型少 \(price)"
        let dearer: InterfaceText = "对比模型多 \(price)"
        for language in AppLanguage.allCases where language != .system {
            let catalog = language.catalog()
            let less = cheaper.render(in: catalog)
            let more = dearer.render(in: catalog)
            #expect(less != more && less.contains(price) && more.contains(price))
            if language == .english {
                #expect(less == "The comparison model costs $12.30 less")
                #expect(more == "The comparison model costs $12.30 more")
            }
        }
    }

    @Test func readsRealLabelsAndFormatsCountsInAllLanguages() {
        let count: InterfaceText = "\(24) 次观测"
        let examples: [(AppLanguage, String, String)] = [
            (.chinese, "控制台", "24 次观测"),
            (.english, "Dashboard", "24 readings"),
            (.korean, "대시보드", "관측 24회"),
            (.japanese, "ダッシュボード", "実測 24 回"),
            (.spanish, "Panel", "24 lecturas"),
            (.french, "Tableau de bord", "24 relevés"),
            (.german, "Übersicht", "24 Messwerte"),
            (.brazilianPortuguese, "Painel", "24 leituras")
        ]
        #expect(Set(examples.map { $0.0 }) == Set(AppLanguage.allCases.filter { $0 != .system }))
        for (language, title, expectedCount) in examples {
            let catalog = language.catalog()
            #expect(catalog["控制台"] == title)
            #expect(count.render(in: catalog) == expectedCount)
        }
    }

    @Test func interpolationDoesNotReinterpretProjectNamesOrSessionText() {
        let project = "{1} {0} %@ 100% 🧭"
        let message: InterfaceText = "项目 \(project) · \(7) 条"
        #expect(message.key == "项目 {0} · {1} 条")
        let catalog = ["项目 {0} · {1} 条": "{1} records · {0}"]
        #expect(message.render(in: catalog) == "7 records · \(project)")
        #expect(message.render(in: [:]) == "项目 \(project) · 7 条")
    }
}
