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
        guard var sum = subtotal(amounts, in: currency) else { return nil }
        guard sum.converted else { return sum.amount }
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &sum.amount, Self.minorUnits(currency), .plain)
        return rounded
    }

    private func subtotal(_ amounts: [String: Decimal], in currency: String) -> (amount: Decimal, converted: Bool)? {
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
        return (sum, converted)
    }

    /// Round the whole month once. Allocate leftover minor units in descending
    /// order of fractional remainder so the displayed categories add up exactly.
    fileprivate func apportioned(
        _ groups: [SubscriptionCategory: [String: Decimal]], in currency: String, matching total: Decimal?
    ) -> [SubscriptionCategory: Decimal] {
        guard let total = total else {
            // Retain individually convertible amounts, without a partial grand total.
            return groups.compactMapValues { self.total($0, in: currency) }
        }
        let sums = groups.compactMapValues { subtotal($0, in: currency) }
        guard sums.values.contains(where: { $0.converted }) else { return sums.mapValues { $0.amount } }

        let digits = Self.minorUnits(currency)
        let unit = Decimal(sign: .plus, exponent: -digits, significand: 1)
        var allocated: [SubscriptionCategory: Decimal] = [:]
        var remainders: [SubscriptionCategory: Decimal] = [:]
        var balance = total
        for (category, sum) in sums {
            var raw = sum.amount
            var floor = Decimal.zero
            NSDecimalRound(&floor, &raw, digits, .down)
            allocated[category] = floor
            remainders[category] = raw - floor
            balance -= floor
        }
        let order = remainders.sorted {
            $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value
        }
        for pair in order where balance >= unit {
            allocated[pair.key, default: 0] += unit
            balance -= unit
        }
        return allocated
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

/// Original bills and their display-currency distribution for one Overview metric.
struct LedgerSpendMix {
    struct Entry: Identifiable {
        var id: String { event.id }
        let event: LedgerCalendarEvent
        let amount: Decimal
        let currencyCode: String
    }

    struct Slice: Identifiable {
        let id: SubscriptionCategory
        let entries: [Entry]
        let amount: Decimal?
        let share: Double?
        let previousAmount: Decimal?
    }

    let slices: [Slice]
    let entries: [Entry]
    let total: Decimal?
    let missing: [String]
    let previous: Decimal?
    let currency: String

    init(snapshot: LedgerSnapshot, on date: Date, calendar: Calendar,
         rates: LedgerExchangeRates, currency: String, remaining: Bool) {
        let today = calendar.startOfDay(for: date)
        let month = LedgerAnalytics.month(snapshot, containing: today, calendar: calendar)
        let events = month?.events ?? []
        let comparison: Breakdown?
        if remaining {
            let pending = LedgerAnalytics.outstandingEvents(snapshot, events: events.filter { $0.date >= today },
                                                            today: today, calendar: calendar)
            entries = pending.compactMap { item in
                guard let balance = item.balance else { return nil }
                return Entry(event: item.event, amount: balance.amount, currencyCode: balance.currencyCode)
            }
            comparison = nil
        } else {
            entries = Self.forecast(events)
            comparison = month.flatMap {
                LedgerAnalytics.month(snapshot, containing: $0.interval.start.addingTimeInterval(-1), calendar: calendar)
            }.map { Breakdown(Self.forecast($0.events), rates: rates, currency: currency) }
        }

        let current = Breakdown(entries, rates: rates, currency: currency)
        self.currency = currency
        total = current.total
        previous = comparison?.total
        missing = current.missing.union(comparison?.missing ?? []).sorted()
        slices = current.groups.map { category, bills in
            let amount = current.amounts[category]
            var share: Double?
            if let value = amount, let total = current.total, total > 0 {
                share = NSDecimalNumber(decimal: value / total).doubleValue
            }
            return Slice(id: category, entries: bills, amount: amount, share: share,
                         previousAmount: comparison?.amount(for: category))
        }.sorted {
            if $0.amount == $1.amount { return $0.id.rawValue < $1.id.rawValue }
            return ($0.amount ?? -1) > ($1.amount ?? -1)
        }
    }

    private static func forecast(_ events: [LedgerCalendarEvent]) -> [Entry] {
        events.compactMap { event in
            guard event.kind == .charge else { return nil }
            return Entry(event: event, amount: event.subscription.amount, currencyCode: event.subscription.currencyCode)
        }
    }

    private struct Breakdown {
        let groups: [SubscriptionCategory: [Entry]]
        let amounts: [SubscriptionCategory: Decimal]
        let total: Decimal?
        let missing: Set<String>

        init(_ entries: [Entry], rates: LedgerExchangeRates, currency: String) {
            func sum(_ bills: [Entry]) -> [String: Decimal] {
                bills.reduce(into: [:]) { $0[$1.currencyCode, default: 0] += $1.amount }
            }
            let totals = sum(entries)
            groups = Dictionary(grouping: entries) { $0.event.subscription.category }
            total = rates.total(totals, in: currency)
            amounts = rates.apportioned(groups.mapValues(sum), in: currency, matching: total)
            missing = Set(totals.keys.filter { totals[$0] != 0 && rates.quote(from: $0, to: currency) == nil })
        }

        func amount(for category: SubscriptionCategory) -> Decimal? {
            groups[category] == nil ? 0 : amounts[category]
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

// One clockwise turn starts at noon. Drawing and hit testing use the same
// boundaries, even when a category has rounded to zero in the display currency.
extension LedgerSpendMix {
    struct Sector: Identifiable {
        let id: SubscriptionCategory
        let start: Double
        let end: Double

        var midpoint: Double { (start + end) / 2 }

        func nearestTurn(to position: Double) -> Double {
            midpoint + (position - midpoint).rounded()
        }
    }

    var sectors: [Sector] {
        let visible = slices.filter { ($0.share ?? 0) > 0 }
        var cursor = 0.0
        return visible.compactMap { slice -> Sector? in
            let start = cursor
            cursor = slice.id == visible.last?.id ? 1 : min(1, start + (slice.share ?? 0))
            guard cursor > start else { return nil }
            return Sector(id: slice.id, start: start, end: cursor)
        }
    }

    static func category(at turn: Double, in sectors: [Sector]) -> SubscriptionCategory? {
        guard turn.isFinite else { return nil }
        let phase = turn - floor(turn)
        return sectors.first { phase >= $0.start && phase < $0.end }?.id
    }
}
