import Foundation

enum LedgerLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case brazilianPortuguese = "pt-BR"
    case japanese = "ja"
    case korean = "ko"
    case arabic = "ar"
    case hindi = "hi"
    case indonesian = "id"
    case russian = "ru"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        case .spanish: return "Español"
        case .french: return "Français"
        case .german: return "Deutsch"
        case .brazilianPortuguese: return "Português (Brasil)"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .arabic: return "العربية"
        case .hindi: return "हिन्दी"
        case .indonesian: return "Bahasa Indonesia"
        case .russian: return "Русский"
        }
    }

    var isRightToLeft: Bool { self == .arabic }

    fileprivate var defaultRegion: String {
        switch self {
        case .simplifiedChinese: return "CN"
        case .traditionalChinese: return "TW"
        case .english: return "US"
        case .spanish: return "ES"
        case .french: return "FR"
        case .german: return "DE"
        case .brazilianPortuguese: return "BR"
        case .japanese: return "JP"
        case .korean: return "KR"
        case .arabic: return "SA"
        case .hindi: return "IN"
        case .indonesian: return "ID"
        case .russian: return "RU"
        }
    }

    fileprivate static func match(_ identifier: String) -> Self? {
        let base = identifier.split(separator: "@", maxSplits: 1).first ?? ""
        let parts = base.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let language = parts.first else { return nil }
        switch language {
        case "zh":
            if parts.contains("hans") || parts.contains("chs") { return .simplifiedChinese }
            if parts.contains("hant") || parts.contains("cht") || parts.contains(where: { ["tw", "hk", "mo"].contains($0) }) {
                return .traditionalChinese
            }
            return .simplifiedChinese
        case "pt": return .brazilianPortuguese
        case "in": return .indonesian
        default: return Self(rawValue: String(language))
        }
    }
}

struct LedgerLocalization: Equatable {
    static let preferenceKey = "ledgerLanguage"

    let language: LedgerLanguage
    let locale: Locale

    static var current: Self {
        resolve(preference: UserDefaults.standard.string(forKey: preferenceKey) ?? "")
    }

    static var locale: Locale { current.locale }

    static func resolve(preference: String, preferredLanguages: [String] = Locale.preferredLanguages,
                        systemLocale: Locale = .current) -> Self {
        let manual = LedgerLanguage(rawValue: preference)
        let language = manual ?? preferredLanguages.lazy.compactMap(LedgerLanguage.match).first ?? .english
        let sameLanguage = LedgerLanguage.match(systemLocale.identifier) == language
        let preserveSystemRegion = manual == nil || sameLanguage
        let region = preserveSystemRegion ? systemLocale.regionCode ?? language.defaultRegion : language.defaultRegion
        // The translation ships as Brazilian Portuguese. Keep that bundle's language tag explicit.
        if language == .brazilianPortuguese {
            return Self(language: language, locale: Locale(identifier: "pt-BR"))
        }
        if sameLanguage, language != .traditionalChinese, language != .simplifiedChinese {
            return Self(language: language, locale: systemLocale)
        }
        return Self(language: language, locale: Locale(identifier: "\(language.rawValue)-\(region)"))
    }

    var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = locale
        value.timeZone = .autoupdatingCurrent
        return value
    }

    static func text(_ key: String, language: LedgerLanguage? = nil) -> String {
        let selected = language ?? current.language
        return translated(key, in: selected) ?? translated(key, in: .english) ?? key
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        let selected = current
        return String(format: text(key, language: selected.language), locale: selected.locale, arguments: arguments)
    }

    static func date(_ date: Date, dateStyle: DateFormatter.Style = .medium,
                     timeStyle: DateFormatter.Style = .none) -> String {
        let formatter = dateFormatter()
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter.string(from: date)
    }

    static func date(_ date: Date, template: String) -> String {
        let formatter = dateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    private static func dateFormatter() -> DateFormatter {
        let selected = current
        let formatter = DateFormatter()
        formatter.locale = selected.locale
        formatter.calendar = selected.calendar
        formatter.timeZone = selected.calendar.timeZone
        return formatter
    }

    private static let bundles: [LedgerLanguage: Bundle] = Dictionary(uniqueKeysWithValues: LedgerLanguage.allCases.compactMap { language in
        guard let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return nil }
        return (language, bundle)
    })

    private static func translated(_ key: String, in language: LedgerLanguage) -> String? {
        guard let bundle = bundles[language] else { return nil }
        let missing = "\u{001f}"
        let value = bundle.localizedString(forKey: key, value: missing, table: nil)
        return value == missing ? nil : value
    }
}
