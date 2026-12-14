import Foundation

/// A single dated set of quotes for all periods. Never rewrite a ledger entry
/// or combine amounts that were converted using different snapshots.
struct LedgerExchangeRates {
    let date: String
    let unitsPerUSD: [String: Decimal]

    static func displayCurrency(preference: String, systemLocale: Locale) -> String {
        guard let language = LedgerLanguage(rawValue: preference) else {
            if let code = systemLocale.currencyCode, LedgerValidation.currencyCodes.contains(code) { return code }
            return "USD"
        }
        switch language {
        case .simplifiedChinese: return "CNY"
        case .traditionalChinese: return "TWD"
        case .english: return "USD"
        case .french, .german, .spanish: return "EUR"
        case .brazilianPortuguese: return "BRL"
        case .japanese: return "JPY"
        case .korean: return "KRW"
        case .arabic: return "SAR"
        case .hindi: return "INR"
        case .indonesian: return "IDR"
        case .russian: return "RUB"
        }
    }

    // Both the bundled subset and the optional full download use the public
    // @fawazahmed0/currency-api USD format. Ignore non-ledger assets.
    private struct Quotes: Decodable {
        let date: String
        let usd: [String: Decimal]
    }

    static func decode(_ data: Data) -> Self? {
        guard data.count <= 128 * 1024, let table = try? JSONDecoder().decode(Quotes.self, from: data),
              BillingDay(isoString: table.date) != nil, table.usd["usd"] == 1 else { return nil }
        var accepted: [String: Decimal] = [:]
        for code in LedgerValidation.currencyCodes {
            guard let quote = table.usd[code.lowercased()] else { continue }
            guard !quote.isNaN, quote > 0, quote <= 1_000_000_000,
                  quote >= Decimal(1) / 1_000_000 else { return nil }
            accepted[code] = quote
        }
        let targets = LedgerLanguage.allCases.map { displayCurrency(preference: $0.rawValue, systemLocale: .current) }
        guard accepted.count >= 140, targets.allSatisfy({ accepted[$0] != nil }) else { return nil }
        return Self(date: table.date, unitsPerUSD: accepted)
    }

    /// A failed or incomplete refresh must not invalidate an existing estimate.
    func accepts(_ next: Self, today: Date = Date()) -> Bool {
        let latest = BillingDay(today.addingTimeInterval(86_400), calendar: Calendar(identifier: .gregorian))
        return next.date >= date && next.date <= latest.isoString &&
            unitsPerUSD.keys.allSatisfy { next.unitsPerUSD[$0] != nil }
    }

    func quote(from source: String, to target: String) -> Decimal? {
        if source == target { return 1 }
        guard let from = unitsPerUSD[source], from > 0,
              let to = unitsPerUSD[target], to > 0 else { return nil }
        return to / from
    }

    /// Sum before rounding. Native-only amounts keep their original ledger precision.
    /// A missing quote invalidates the entire affected total, never just one line.
    func total(_ amounts: [String: Decimal], in currency: String) -> Decimal? {
        var sum = Decimal.zero
        var converted = false
        for code in amounts.keys.sorted() {
            guard let value = amounts[code], value != 0 else { continue }
            if code == currency {
                sum += value
            } else {
                guard let source = unitsPerUSD[code], source > 0,
                      let target = unitsPerUSD[currency], target > 0 else { return nil }
                sum += value * target / source
                converted = true
            }
        }
        guard !sum.isNaN else { return nil }
        guard converted else { return sum }
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &sum, Self.minorUnits(currency), .plain)
        return rounded
    }

    private static func minorUnits(_ currency: String) -> Int {
        switch currency {
        case "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF",
             "UGX", "VND", "VUV", "XAF", "XOF", "XPF": return 0
        case "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND": return 3
        case "CLF", "UYW": return 4
        default: return 2
        }
    }
}

struct LedgerCombinedOverview {
    let currency: String
    let forecast: Decimal?
    let previous: Decimal?
    let paid: Decimal?
    let remaining: Decimal?
    let budget: Decimal?
    let monthlyCost: Decimal?
    let nextYear: Decimal?
    let trend: [Month]
    let sources: [String]
    let missing: [String]

    struct Month: Identifiable {
        var id: Date { date }
        let date: Date
        let hasRecords: Bool
        let net: Decimal?
    }

    init(report: LedgerFinanceOverview, snapshot: LedgerSnapshot, on date: Date, calendar: Calendar,
         rates: LedgerExchangeRates, currency: String) {
        self.currency = currency
        var codes = Set<String>()
        func sum(_ amounts: [String: Decimal]) -> Decimal? {
            for (code, amount) in amounts where code != currency && amount != 0 { codes.insert(code) }
            return rates.total(amounts, in: currency)
        }
        forecast = sum(report.currentMonth.totals)
        previous = sum(report.previousMonth.totals)
        paid = report.currentMonthActual.isEmpty ? nil : sum(report.currentMonthActual.mapValues(\.net))
        remaining = sum(report.remainingMonth)
        budget = snapshot.budgets.isEmpty ? nil : sum(snapshot.budgets)
        nextYear = sum(report.nextTwelveMonths)
        let started = snapshot.subscriptions.filter { $0.hasStarted(on: date, calendar: calendar) }
        let costs = LedgerAnalytics.totals(LedgerSnapshot(subscriptions: started), on: date, calendar: calendar)
        monthlyCost = sum(Dictionary(uniqueKeysWithValues: costs.map { ($0.currencyCode, $0.monthly) }))
        trend = report.recentMonthlyTrend.map { month in
            let recorded = !month.amounts.isEmpty
            return Month(date: month.interval.start, hasRecords: recorded,
                         net: recorded ? sum(month.amounts.mapValues(\.net)) : nil)
        }
        sources = codes.sorted()
        missing = sources.filter { rates.quote(from: $0, to: currency) == nil }
    }
}
