import Foundation

/// Language is fixed for the lifetime of a process. This keeps views, background
/// reports and cached summaries in sync, including windows reopened from the menu bar.
enum AppLanguage: String, CaseIterable, Sendable {
    case system, chinese = "zh-Hans", english = "en", korean = "ko"
    static let preference = "interfaceLanguage"

    static func resolve(_ preference: String?, preferred: [String]) -> AppLanguage {
        if let choice = preference.flatMap(Self.init(rawValue:)), choice != .system { return choice }
        for name in preferred {
            switch name.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
            case "zh": return .chinese
            case "en": return .english
            case "ko": return .korean
            default: continue
            }
        }
        return .english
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
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }

    func catalog() -> [String:String] {
        let name = rawValue + ".lproj"
        let app = Bundle.main.resourceURL?.appendingPathComponent(name)
        let path: URL
        if let app, FileManager.default.fileExists(atPath: app.appendingPathComponent("Localizable.strings").path) {
            path = app
        } else {
            // SwiftPM's resources live in a sidecar for swift run and swift test.
            guard Bundle.main.bundleURL.pathExtension != "app",
                  let resources = Bundle.module.resourceURL else { return [:] }
            path = resources.appendingPathComponent(name)
        }
        guard let data = try? Data(contentsOf: path.appendingPathComponent("Localizable.strings")),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String:String]
        else { return [:] }
        return dict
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
