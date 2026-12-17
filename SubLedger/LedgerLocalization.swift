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

extension LedgerLifecycleEvent.Kind {
    // Older ledgers store a display string. Translate only known system fields
    // at read time so a language change never rewrites a record or user text.
    func displayValue(_ raw: String) -> String {
        let separator = " · "
        var fields = raw.components(separatedBy: separator)
        func dated(_ text: String, labels: [String: String]) -> String {
            let pair = text.split(separator: " ", maxSplits: 1)
            guard pair.count == 2, let key = labels[String(pair[0])],
                  BillingDay(isoString: String(pair[1])) != nil else { return text }
            return "\(LedgerLocalization.text(key)) \(pair[1])"
        }
        switch self {
        case .archived:
            return ["已归档", "未归档"].contains(raw) ? LedgerLocalization.text(raw) : raw
        case .tracking:
            return ["追踪已暂停", "追踪中"].contains(raw) ? LedgerLocalization.text(raw) : raw
        case .restored where raw == "最近删除":
            return LedgerLocalization.text(raw)
        case .reviewed:
            guard let state = LedgerBillingReview.State.allCases.first(where: {
                $0.titleKey == fields[0] || $0.rawValue == fields[0]
            }) else { return raw }
            fields[0] = state.title
            for index in fields.indices.dropFirst(2) {
                fields[index] = dated(fields[index], labels: ["重试": "预计重试日", "宽限结束": "宽限期结束日"])
            }
        case .paid, .refund:
            guard fields.count >= 2, let kind = LedgerPayment.Kind.allCases.first(where: { $0.titleKey == fields[0] })
            else { return raw }
            fields[0] = kind.title
            // The optional payment method can contain arbitrary text.
            if fields.count == 4 { fields[3] = dated(fields[3], labels: ["账单": "账单日期"]) }
        default:
            guard fields.count >= 7, BillingDay(isoString: fields[4]) != nil,
                  let status = SubscriptionStatus.allCases.first(where: { $0.titleKey == fields[1] }),
                  let cycle = BillingCycle.allCases.first(where: { $0.titleKey == fields[2] }),
                  let mode = SubscriptionLifecycle.RenewalMode.allCases.first(where: { $0.titleKey == fields[3] })
            else { return raw }
            fields[1] = status.title
            fields[2] = cycle.title
            fields[3] = mode.title
            // Work backwards past generated terms. Leave the name, plan and
            // payment method before the reminder untouched, even if they look like keys.
            func leadDays(_ value: String) -> Int? {
                let parts = value.split(separator: " ")
                guard parts.count == 3, parts[0] == "提前", parts[2] == "天提醒",
                      let days = Int(parts[1]), (0...30).contains(days) else { return nil }
                return days
            }
            guard let reminder = fields.indices.dropFirst(6).last(where: {
                fields[$0] == "未设置提醒" || leadDays(fields[$0]) != nil
            }) else { return raw }
            if let days = leadDays(fields[reminder]) {
                fields[reminder] = LedgerLocalization.format("提前 %lld 天提醒", days)
            } else {
                fields[reminder] = LedgerLocalization.text("未设置提醒")
            }
            let terms = SubscriptionLifecycle.Entitlement.allCases.map(\.titleKey)
                + SubscriptionLifecycle.Verification.allCases.map(\.titleKey)
                + ["暂停期间暂不扣费", "暂停期间仍预计扣费"]
            for i in fields.indices.dropFirst(reminder + 1) {
                let value = fields[i]
                fields[i] = terms.contains(value) ? LedgerLocalization.text(value) :
                    dated(value, labels: ["权益结束": "权益结束", "试用开始": "试用开始", "暂停": "服务暂停日",
                                          "恢复": "服务恢复日", "终止": "终止日期", "宽限期结束": "宽限期结束"])
            }
        }
        return fields.joined(separator: separator)
    }
}

/// Resolve release additions through the selected bundle with a readable
/// fallback for older language packs and command-line tools.
func featureText(_ english: String, _ simplified: String) -> String {
    let language = LedgerLocalization.current.language
    if language == .simplifiedChinese { return simplified }
    let localized = LedgerLocalization.text(english, language: language)
    if language == .traditionalChinese && localized == english { return simplified }
    return localized
}
