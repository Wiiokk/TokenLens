import Foundation
import Testing
@testable import TokenLens

struct LanguageTests {
    @Test func resolvesPreferencesAndSystemLanguagesInOrder() {
        #expect(AppLanguage.resolve("ko", preferred: ["zh-Hans"]) == .korean)
        #expect(AppLanguage.resolve("zh-Hans", preferred: ["en-US"]) == .chinese)
        #expect(AppLanguage.resolve("en", preferred: ["ko-KR"]) == .english)
        #expect(AppLanguage.resolve("system", preferred: ["fr", "KO_kr", "en"]) == .korean)
        #expect(AppLanguage.resolve(nil, preferred: ["zh-Hans-CN", "en"]) == .chinese)
        #expect(AppLanguage.resolve("obsolete", preferred: ["de", "en-GB", "ko"]) == .english)
        #expect(AppLanguage.resolve(nil, preferred: ["fr-FR"]) == .english)
        #expect(AppLanguage.resolve(nil, preferred: []) == .english)
    }

    @Test func bundledCatalogsShareKeysAndInterpolationSlots() throws {
        let source = AppLanguage.chinese.catalog()
        try #require(!source.isEmpty)
        let keys = Set(source.keys)
        let slot = try NSRegularExpression(pattern: #"\{[0-9]+\}"#)
        func placeholders(_ text: String) -> [String] {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            return slot.matches(in: text, range: range).map {
                (text as NSString).substring(with: $0.range)
            }.sorted()
        }

        for language in AppLanguage.allCases where language != .system {
            let catalog = language.catalog()
            let differences = keys.symmetricDifference(Set(catalog.keys))
            #expect(differences.isEmpty, "\(language.rawValue) missing or extra keys \(differences.prefix(5))")
            // Translators can reorder slots. Missing and repeated values both matter.
            let invalid = catalog.compactMap { key, text in
                text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                    placeholders(key) != placeholders(text) ? key : nil
            }
            #expect(invalid.isEmpty, "\(language.rawValue) invalid entries \(invalid.prefix(5))")
        }
    }

    @Test func readsRealLabelsAndFormatsCountsInAllThreeLanguages() {
        let count: InterfaceText = "\(24) 次观测"
        let examples: [(AppLanguage, String, String)] = [
            (.chinese, "控制台", "24 次观测"),
            (.english, "Dashboard", "24 readings"),
            (.korean, "대시보드", "관측 24회")
        ]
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
