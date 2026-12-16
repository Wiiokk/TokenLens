import Foundation

/// Language is fixed for the lifetime of a process. This keeps views, background
/// reports and cached summaries in sync, including windows reopened from the menu bar.
enum AppLanguage: String, CaseIterable, Sendable {
    case system, chinese = "zh-Hans", english = "en", korean = "ko"
    case japanese = "ja", spanish = "es", french = "fr", german = "de", brazilianPortuguese = "pt-BR"
    static let preference = "interfaceLanguage"

    static func resolve(_ preference: String?, preferred: [String]) -> AppLanguage {
        func match(_ identifier: String) -> AppLanguage? {
            let components = identifier.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
            // Prefer an exact regional match. Use the available variant for other
            // regions, including pt-PT when Brazilian Portuguese is the only catalog.
            let tag = components.joined(separator: "-")
            let languages = Self.allCases.dropFirst()
            return languages.first { $0.rawValue.lowercased() == tag }
                ?? languages.first { $0.rawValue.split(separator: "-").first == components.first }
        }
        return preference.flatMap(match) ?? preferred.lazy.compactMap(match).first ?? .english
    }

    static let current: Self = {
        let arguments = CommandLine.arguments
        if AppPreferences.isDemo, let i = arguments.firstIndex(of: "--demo-language"), i+1 < arguments.count {
            return resolve(arguments[i+1], preferred: [])
        }
        if arguments.contains(where: { $0.contains(".xctest/") }) { return .chinese }
        return resolve(AppPreferences.defaults.string(forKey: preference), preferred: Locale.preferredLanguages)
    }()

    var name: String {
        switch self {
        case .system: tr("跟随系统")
        case .chinese: "简体中文"
        case .english: "English"
        case .korean: "한국어"
        case .japanese: "日本語"
        case .spanish: "Español"
        case .french: "Français"
        case .german: "Deutsch"
        case .brazilianPortuguese: "Português (Brasil)"
        }
    }

    var defaultUnits: UnitStyle {
        switch self {
        case .chinese, .japanese, .korean: .chinese
        default: .western
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }
    static let displayLocale = current.locale

    func catalog() -> [String:String] {
        // SwiftPM lowercases localization directories. The app copy preserves
        // BCP 47 casing, which matters on case-sensitive volumes.
        let resources = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.resourceURL : Bundle.module.resourceURL
        guard let resources else { return [:] }
        for tag in [rawValue, rawValue.lowercased()] {
            let path = resources.appendingPathComponent(tag + ".lproj/Localizable.strings")
            if let data = try? Data(contentsOf: path),
               let catalog = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String:String] {
                return catalog
            }
        }
        return [:]
    }

    static let strings = current == .chinese ? [:] : current.catalog()
}

/// Keep user data out of translation keys. A project called "{1}" is inserted
/// literally, never parsed again as a format directive.
struct InterfaceText: ExpressibleByStringInterpolation {
    var key: String
    var values: [String]
    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var values = [String]()
        init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity)
            values.reserveCapacity(interpolationCount)
        }
        mutating func appendLiteral(_ text: String) { key += text }
        mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(values.count)}"
            values.append(String(describing: value))
        }
    }
    init(stringLiteral value: String) { key = value; values = [] }
    init(stringInterpolation value: StringInterpolation) { key = value.key; values = value.values }

    func render(in catalog: [String:String]) -> String {
        let template = catalog[key] ?? key
        guard !values.isEmpty else { return template }
        var rest = template[...]
        var result = ""
        while let start = rest.firstIndex(of: "{"), let end = rest[start...].firstIndex(of: "}"),
              let index = Int(rest[rest.index(after: start)..<end]), values.indices.contains(index) {
            result += rest[..<start]
            result += values[index]
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }
}

func tr(_ message: InterfaceText) -> String { message.render(in: AppLanguage.strings) }

/// Use for fixed enum labels only. Raw values remain stable on disk.
func localizedLabel(_ key: String) -> String { AppLanguage.strings[key] ?? key }
