import Foundation

/// Device preferences only. No changes here may rewrite the ledger.
enum LedgerCurrencyPreferences {
    static let mainKey = "overviewCurrencyOverride"
    static let newSubscriptionKey = "newSubscriptionCurrency"
    static let cardConversionKey = "showCardConversion"
    static let frequentCodes = ["CNY", "USD", "EUR", "TWD", "HKD", "GBP", "JPY", "KRW",
                                "AUD", "CAD", "SGD", "NZD", "BRL", "INR", "IDR", "SAR", "RUB"]

    /// Pin the effective currency on the first launch after upgrading. In older
    /// versions an empty override meant the user had a language-derived currency.
    static func main(defaults: UserDefaults = .standard, systemLocale: Locale = .current) -> String {
        if let code = defaults.string(forKey: mainKey), LedgerValidation.currencyCodes.contains(code) {
            return code
        }
        let legacy = defaults.string(forKey: LedgerLocalization.preferenceKey) ?? ""
        let code = legacyCurrency(preference: legacy, systemLocale: systemLocale)
        defaults.set(code, forKey: mainKey)
        return code
    }

    /// An empty preference follows the main currency when a new draft is opened.
    static func newSubscription(defaults: UserDefaults = .standard) -> String {
        if let code = defaults.string(forKey: newSubscriptionKey), LedgerValidation.currencyCodes.contains(code) {
            return code
        }
        return main(defaults: defaults)
    }

    private static func legacyCurrency(preference: String, systemLocale: Locale) -> String {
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
}

/// A dated reference table for projections and unlocked transactions.
/// Locked payments retain their own immutable quote or bank settlement.
struct LedgerExchangeRates {
    let date: String
    let unitsPerUSD: [String: Decimal]

    func lock(from source: String, to currency: String) -> LedgerPayment.Settlement? {
        guard source != currency, let day = BillingDay(isoString: date),
              let from = unitsPerUSD[source], from > 0, let to = unitsPerUSD[currency], to > 0 else { return nil }
        return LedgerPayment.Settlement(source: source, currency: currency,
            reference: .init(day: day, fromUnits: from, toUnits: to), actual: nil)
    }

    // Both the bundled subset and the optional full download use the public
    // @fawazahmed0/currency-api USD format. Ignore non-ledger assets.
    private struct Quotes: Codable {
        let date: String
        let usd: [String: Decimal]
    }

    /// Persist only recognized currencies. Earlier cache entries are tiny,
    /// bounded and held to the same integrity checks as a fresh download.
    var archiveData: Data? {
        let pairs = unitsPerUSD.map { ($0.key.lowercased(), $0.value) }
        let values = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        return try? JSONEncoder().encode(Quotes(date: date, usd: values))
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
        guard accepted.count >= 140,
              LedgerCurrencyPreferences.frequentCodes.allSatisfy({ accepted[$0] != nil }) else { return nil }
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

    fileprivate func subtotal(_ amounts: [String: Decimal], in currency: String) -> (amount: Decimal, converted: Bool)? {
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

    static func minorUnits(_ currency: String) -> Int {
        switch currency {
        case "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF",
             "UGX", "VND", "VUV", "XAF", "XOF", "XPF": return 0
        case "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND": return 3
        case "CLF", "UYW": return 4
        default: return 2
        }
    }
}

/// At most one automatic refresh per local day, including failed attempts.
/// Returning from a long stay across the date line cannot disable updates.
enum LedgerRatePolicy {
    static let automaticKey = "refreshOverviewQuotesDaily"
    static let lastAttemptKey = "lastOverviewQuotesAttempt"

    static func shouldRefresh(enabled: Bool, last: Date?, now: Date, calendar: Calendar) -> Bool {
        guard enabled else { return false }
        guard let last = last else { return true }
        return !calendar.isDate(last, inSameDayAs: now)
    }
}

/// Shared by Overview, statements, the PDF and date scrubbing. Only the
/// settlement's own target benefits from the lock. A third display currency
/// is independently estimated from the original transaction.
struct LedgerCashConversions {
    let currency: String
    private(set) var unlocked: [String: LedgerActualAmounts] = [:]
    private(set) var locked = LedgerActualAmounts()
    private(set) var lockSources: Set<String> = []
    private var quotedPaid = false
    private var quotedRefund = false

    init(currency: String) { self.currency = currency }

    mutating func record(_ payment: LedgerPayment) {
        if let fx = payment.settlement, fx.currency == currency, fx.source == payment.currencyCode,
           let value = fx.value(for: payment.amount) {
            lockSources.insert(fx.source)
            var item = payment
            item.amount = value
            locked.record(item)
            if fx.reference != nil {
                if item.kind == .paid { quotedPaid = true } else { quotedRefund = true }
            }
        } else {
            unlocked[payment.currencyCode, default: LedgerActualAmounts()].record(payment)
        }
    }

    var liveSources: Set<String> {
        Set(unlocked.compactMap { code, entry in
            code != currency && (entry.paid != 0 || entry.refunded != 0) ? code : nil
        })
    }

    var usesEstimates: Bool { quotedPaid || quotedRefund || !liveSources.isEmpty }

    func total(_ rates: LedgerExchangeRates, kind: LedgerPayment.Kind? = nil) -> Decimal? {
        let field: KeyPath<LedgerActualAmounts, Decimal>
        let quoted: Bool
        switch kind {
        case .paid: field = \.paid; quoted = quotedPaid
        case .refund: field = \.refunded; quoted = quotedRefund
        case nil: field = \.net; quoted = quotedPaid || quotedRefund
        }
        guard let sum = rates.subtotal(unlocked.mapValues { $0[keyPath: field] }, in: currency) else { return nil }
        var result = sum.amount + locked[keyPath: field]
        guard !result.isNaN else { return nil }
        guard sum.converted || quoted else { return result }
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &result, LedgerExchangeRates.minorUnits(currency), .plain)
        return rounded
    }
}

/// Local quote history is optional. A saved payment never depends on it
/// after creation. For missing historical days expose the chosen table's
/// real date rather than representing today's data as the past market price.
struct LedgerRateHistory {
    let current: LedgerExchangeRates
    private let samples: [LedgerExchangeRates]

    init(current: LedgerExchangeRates, earlier: [LedgerExchangeRates] = []) {
        self.current = current
        samples = earlier.filter { $0.date < current.date }.sorted { $0.date > $1.date }
    }

    func table(on day: BillingDay) -> LedgerExchangeRates {
        let date = day.isoString
        guard date < current.date else { return current }
        return samples.first(where: { $0.date <= date }) ?? current
    }

    func changes(for payments: [LedgerPayment], target: String, today: Date, calendar: Calendar)
        -> [UUID: LedgerPayment.Settlement] {
        var updates: [UUID: LedgerPayment.Settlement] = [:]
        var cached: [BillingDay: LedgerExchangeRates] = [:]
        let limit = calendar.startOfDay(for: today)
        for row in payments where row.settlement == nil && row.currencyCode != target && row.amount > 0 {
            guard let date = row.transactionDate(in: calendar), date <= limit else { continue }
            let rates = cached[row.transactionDay] ?? table(on: row.transactionDay)
            cached[row.transactionDay] = rates
            updates[row.id] = rates.lock(from: row.currencyCode, to: target)
        }
        return updates
    }
}

/// An existing row is never revalued merely by editing its label or
/// attaching a refund. Corrections to a locked amount require a decision.
struct LedgerSettlementDraft: Equatable {
    enum Choice: Hashable { case keep, reference, actual, floating }
    var choice: Choice
    var text: String

    init(payment: LedgerPayment?) {
        choice = payment == nil ? .reference : payment?.settlement == nil ? .floating : .keep
        text = ""
    }

    enum Issue: LocalizedError {
        case revise, invalid
        var errorDescription: String? {
            switch self {
            case .revise:
                return featureText("The transaction changed. Choose a new conversion or remove the saved settlement.", "交易已更改。请重新选择换算方式，或移除已锁定的结算。")
            case .invalid:
                return featureText("Enter the actual statement amount in the Overview currency.", "请用概览币种填写实际结算金额。")
            }
        }
    }

    func resolve(original: LedgerPayment?, day: BillingDay, amount: Decimal, kind: LedgerPayment.Kind,
                 source: String, target: String, rates: LedgerExchangeRates) throws -> LedgerPayment.Settlement? {
        switch choice {
        case .keep:
            guard let entry = original, entry.amount == amount, entry.currencyCode == source,
                  entry.kind == kind, entry.transactionDay == day else { throw Issue.revise }
            return entry.settlement
        case .reference:
            guard amount > 0 else { return nil }
            return rates.lock(from: source, to: target)
        case .actual:
            guard source != target, amount > 0, let value = LedgerValidation.parseAmount(text) else { throw Issue.invalid }
            return LedgerPayment.Settlement(source: source, currency: target, reference: nil, actual: value)
        case .floating: return nil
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
            return Entry(event: event, amount: event.planAmount, currencyCode: event.subscription.currencyCode)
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

/// Cash belongs to its transaction month, including refunds of earlier bills.
/// A prepaid or refunded occurrence cannot reopen a balance. Preserve each
/// cash settlement until the display currency is known.
struct LedgerMonthlyOutlook {
    let payments: [LedgerPayment]
    let remaining: [String: Decimal]

    init(month: LedgerMonth, snapshot: LedgerSnapshot, on date: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: date)
        let stamp = BillingDay(month.interval.start, calendar: calendar)
        payments = snapshot.payments.filter { payment in
            let day = payment.transactionDay
            guard day.year == stamp.year, day.month == stamp.month,
                  let transaction = payment.transactionDate(in: calendar) else { return false }
            return transaction <= today
        }
        let events = month.events.filter { $0.kind == .charge && $0.date >= today }
        let unpaid = LedgerAnalytics.outstandingEvents(snapshot, events: events, today: today, calendar: calendar)
        remaining = unpaid.reduce(into: [:]) { byCode, item in
            if let balance = item.balance { byCode[balance.currencyCode, default: 0] += balance.amount }
        }
    }

    // Round each of the two displayed operands once, before adding them.
    // No transactions means zero paid. An unavailable rate must stay unknown.
    static func expectedNet(paid: Decimal?, remaining: Decimal?) -> Decimal? {
        guard let paid = paid, let remaining = remaining else { return nil }
        return paid + remaining
    }

    func expectedNet(in currency: String, rates: LedgerExchangeRates) -> Decimal? {
        var cash = LedgerCashConversions(currency: currency)
        for payment in payments { cash.record(payment) }
        return Self.expectedNet(paid: cash.total(rates), remaining: rates.total(remaining, in: currency))
    }

    var originalAmounts: [String: Decimal] {
        payments.reduce(into: remaining) { sums, payment in
            sums[payment.currencyCode, default: 0] += payment.kind == .paid ? payment.amount : -payment.amount
        }
    }

    func usesForeignCurrency(_ currency: String) -> Bool {
        remaining.keys.contains { $0 != currency } || payments.contains { $0.currencyCode != currency }
    }
}

/// The default analysis is a conversion of the complete ledger. Choosing an
/// original currency (even the display currency itself) filters the sources.
struct LedgerAnalysisCurrency {
    let source: String?
    let display: String
    let rates: LedgerExchangeRates
    var currency: String { source ?? display }

    func includes(_ code: String) -> Bool { source == nil || code == source }

    func total(_ amounts: [String: Decimal]) -> Decimal? {
        if let code = source { return amounts[code, default: 0] }
        return rates.total(amounts, in: display)
    }

    func expectedNet(_ outlook: LedgerMonthlyOutlook) -> Decimal? {
        if let code = source { return outlook.originalAmounts[code, default: 0] }
        return outlook.expectedNet(in: display, rates: rates)
    }

    func categories(_ charges: [UpcomingRenewal]) -> (total: Decimal?, amounts: [SubscriptionCategory: Decimal]) {
        let rows = charges.filter { includes($0.subscription.currencyCode) }
        let groups = Dictionary(grouping: rows) { $0.subscription.category }
        let total = rates.total(LedgerAnalytics.expenses(for: rows), in: currency)
        let categories = groups.mapValues { LedgerAnalytics.expenses(for: $0) }
        return (total, rates.apportioned(categories, in: currency, matching: total))
    }
}

struct LedgerCombinedOverview {
    let currency: String
    let forecast: Decimal?
    let plan: Decimal?
    let previous: Decimal?
    let paid: Decimal?
    let remaining: Decimal?
    let budget: Decimal?
    let monthlyCost: Decimal?
    let nextYear: Decimal?
    let trend: [Month]
    let sources: [String]
    let missing: [String]
    let hasLockedPayments: Bool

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
        plan = sum(report.currentMonth.totals)
        previous = sum(report.previousMonth.totals)
        remaining = sum(report.remainingMonth)
        budget = snapshot.budgets.isEmpty ? nil : sum(snapshot.budgets)
        nextYear = sum(report.nextTwelveMonths)
        let started = snapshot.subscriptions.filter { $0.hasStarted(on: date, calendar: calendar) }
        let costs = LedgerAnalytics.totals(LedgerSnapshot(subscriptions: started), on: date, calendar: calendar)
        monthlyCost = sum(Dictionary(uniqueKeysWithValues: costs.map { ($0.currencyCode, $0.monthly) }))
        var actual: [Int: LedgerCashConversions] = [:]
        func key(_ day: BillingDay) -> Int { day.year * 12 + day.month }
        if snapshot.payments.contains(where: { $0.settlement?.currency == currency }) {
            let cutoff = BillingDay(date, calendar: calendar)
            let last = key(cutoff)
            for payment in snapshot.payments {
                let day = payment.transactionDay
                let stamp = key(day)
                guard (last - 5...last).contains(stamp), stamp < last || day.day <= cutoff.day,
                      day.date(in: calendar) != nil else { continue }
                actual[stamp, default: LedgerCashConversions(currency: currency)].record(payment)
            }
        }
        hasLockedPayments = actual.values.contains { !$0.lockSources.isEmpty }
        let months = report.recentMonthlyTrend.map { month -> Month in
            let recorded = !month.amounts.isEmpty
            if let entries = actual[key(BillingDay(month.interval.start, calendar: calendar))] {
                codes.formUnion(entries.liveSources)
                return Month(date: month.interval.start, hasRecords: recorded, net: entries.total(rates))
            }
            return Month(date: month.interval.start, hasRecords: recorded,
                         net: recorded ? sum(month.amounts.mapValues(\.net)) : nil)
        }
        trend = months
        paid = report.currentMonthActual.isEmpty ? 0 : months.last?.net
        forecast = LedgerMonthlyOutlook.expectedNet(paid: paid, remaining: remaining)
        sources = codes.sorted()
        missing = sources.filter { rates.quote(from: $0, to: currency) == nil }
    }
}

/// Cash flow by local transaction day. The receipt, the PDF and Overview
/// use the same amounts even if the subscription was repriced or deleted.
struct LedgerStatement {
    let month: Date?
    let currency: String
    let rateDate: String
    let rows: [LedgerPayment]
    let previousRows: [LedgerPayment]
    let futureRows: [LedgerPayment]
    let amounts: [String: LedgerActualAmounts]
    let paidCount: Int
    let refundCount: Int
    let paid: Decimal?
    let refunded: Decimal?
    let net: Decimal?
    let previousNet: Decimal?
    let sources: [String]
    let missing: [String]
    let converted: Bool
    let usesEstimates: Bool
    let hasLockedPayments: Bool
    let hasLockedComparison: Bool
    let hasLivePayments: Bool
    let hasLiveComparison: Bool
    let isFiltered: Bool
    let isScoped: Bool
    let isFutureMonth: Bool
    let canCompare: Bool

    var isPartial: Bool { isScoped || isFiltered }
    var hasEntries: Bool { !rows.isEmpty || !futureRows.isEmpty }
    var showsRateDate: Bool { !sources.isEmpty && missing.isEmpty }

    // Paid and refunded must not change when switching filters. The net
    // matches Overview, which converts the difference and rounds once.
    var roundingAdjustment: Decimal? {
        guard let paid = paid, let refunded = refunded, let net = net else { return nil }
        let difference = net - (paid - refunded)
        return difference == 0 ? nil : difference
    }

    func adjustmentText(localization: LedgerLocalization) -> String? {
        guard let delta = roundingAdjustment else { return nil }
        let amount = LedgerFormatting.amount(delta, currencyCode: currency, locale: localization.locale)
        let label = LedgerLocalization.text("汇率换算舍入差额 %@", language: localization.language)
        return String(format: label, locale: localization.locale, (delta > 0 ? "+" : "") + amount)
    }

    init(payments: [LedgerPayment], month: Date?, today: Date, calendar: Calendar,
         rates: LedgerExchangeRates, currency: String, query: String = "", kind: LedgerPayment.Kind? = nil,
         subscriptionID: UUID? = nil) {
        let cutoff = calendar.startOfDay(for: today)
        let start = month.flatMap { Self.month(byAdding: 0, to: $0, calendar: calendar) }
        let previous = start.flatMap { Self.month(byAdding: -1, to: $0, calendar: calendar) }
        let firstMonth = (previous ?? start).map { BillingDay($0, calendar: calendar) }
        let lastMonth = start.map { BillingDay($0, calendar: calendar) }
        let terms = Self.normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
        self.month = start
        self.currency = currency
        rateDate = rates.date
        isFiltered = !terms.isEmpty || kind != nil
        isScoped = subscriptionID != nil
        isFutureMonth = start.map { $0 > cutoff } ?? false

        typealias Entry = (day: Date, id: String, payment: LedgerPayment)
        var current: [Entry] = []
        var earlier: [Entry] = []
        var future: [Entry] = []
        var totals: [String: LedgerActualAmounts] = [:]
        var cash = LedgerCashConversions(currency: currency)
        var prior = LedgerCashConversions(currency: currency)
        // Search runs while typing. Discard unrelated months before doing
        // calendar work, then resolve each distinct civil day just once.
        var resolved: [BillingDay: Date] = [:]
        for payment in payments {
            if let id = subscriptionID, payment.subscriptionID != id { continue }
            guard kind == nil || payment.kind == kind else { continue }
            let key = payment.transactionDay
            if month != nil {
                guard let first = firstMonth, let last = lastMonth,
                      (key.year, key.month) >= (first.year, first.month),
                      (key.year, key.month) <= (last.year, last.month) else { continue }
            }
            if !terms.isEmpty {
                let text = Self.normalized([payment.subscriptionName, payment.currencyCode,
                                            payment.paymentMethod ?? ""].joined(separator: " "))
                guard terms.allSatisfy({ text.contains($0) }) else { continue }
            }
            guard let day = resolved[key] ?? key.date(in: calendar) else { continue }
            resolved[key] = day
            // Generate the stable tie-breaker once, even when a large import
            // puts thousands of transactions on the same local day.
            let entry = (day, payment.id.uuidString, payment)
            if day > cutoff {
                // Future entries may be present in backups. Keep them editable
                // under All but outside statements, comparisons and exports.
                if month == nil { future.append(entry) }
            } else if let start = start, day < start {
                earlier.append(entry)
                prior.record(payment)
            } else {
                current.append(entry)
                cash.record(payment)
                totals[payment.currencyCode, default: LedgerActualAmounts()].record(payment)
            }
        }
        func newest(_ a: Entry, _ b: Entry) -> Bool {
            if a.day != b.day { return a.day > b.day }
            return a.id < b.id
        }
        rows = current.sorted(by: newest).map(\.payment)
        previousRows = earlier.sorted(by: newest).map(\.payment)
        canCompare = previous != nil && !isFutureMonth && (!current.isEmpty || !earlier.isEmpty)
        futureRows = future.sorted(by: newest).map(\.payment)
        amounts = totals
        paidCount = totals.values.reduce(0) { $0 + $1.paidCount }
        refundCount = totals.values.reduce(0) { $0 + $1.refundCount }

        let balance = current.isEmpty ? nil : cash.total(rates)
        let comparison = balance == nil || earlier.isEmpty ? nil : prior.total(rates)
        net = balance
        previousNet = comparison
        var codes = cash.liveSources
        let unavailable = codes.filter { rates.quote(from: $0, to: currency) == nil }
        hasLockedPayments = !cash.lockSources.isEmpty
        hasLockedComparison = !prior.lockSources.isEmpty
        hasLivePayments = !codes.isEmpty
        hasLiveComparison = !prior.liveSources.isEmpty
        usesEstimates = cash.usesEstimates
        converted = codes.count > unavailable.count || hasLockedPayments
        missing = unavailable.sorted()
        codes.formUnion(cash.lockSources)
        if comparison != nil {
            codes.formUnion(prior.lockSources)
            codes.formUnion(prior.liveSources)
        }
        sources = codes.sorted()

        paid = current.isEmpty ? nil : cash.total(rates, kind: .paid)
        refunded = current.isEmpty ? nil : cash.total(rates, kind: .refund)
    }

    static func month(byAdding offset: Int, to date: Date, calendar: Calendar) -> Date? {
        let day = BillingDay(date, calendar: calendar)
        guard (1...9999).contains(day.year) else { return nil }
        let index = (day.year - 1) * 12 + day.month - 1
        guard offset >= -index, offset < 9999 * 12 - index else { return nil }
        let target = index + offset
        let first = DateComponents(era: 1, year: target / 12 + 1, month: target % 12 + 1, day: 1, hour: 12)
        return calendar.date(from: first).map { calendar.startOfDay(for: $0) }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Two adjacent periods from the same statement, including its search,
/// payment type and subscription filters. Only real transaction dates count.
struct LedgerMonthComparison {
    struct Point {
        let day: Int
        let current: Decimal?
        let previous: Decimal?
        let currentCount: Int
        let previousCount: Int
    }

    struct Change: Identifiable {
        let id: UUID
        let name: String
        let current: Decimal?
        let previous: Decimal?
        let delta: Decimal?
        fileprivate let magnitude: Decimal

        // Scrubbing only moves slice boundaries. Materialize a transaction
        // list when the user actually opens a subscription.
        fileprivate let recent: ArraySlice<LedgerPayment>
        fileprivate let earlier: ArraySlice<LedgerPayment>
        var currentCount: Int { recent.count }
        var previousCount: Int { earlier.count }
        var currentRows: [LedgerPayment] { Array(recent) }
        var previousRows: [LedgerPayment] { Array(earlier) }
    }

    struct Breakdown {
        let current: Decimal?
        let previous: Decimal?
        let delta: Decimal?
        let currentDay: Int
        let previousDay: Int
        let currentCount: Int
        let previousCount: Int
        let changes: [Change]
        let missing: [String]
        let roundingAdjustment: Decimal?
    }

    let currentMonth: Date
    let previousMonth: Date
    let currency: String
    let lastDay: Int
    let currentLength: Int
    let priorLength: Int
    let points: [Point]
    let priorSeries: [Decimal?]

    private let current: History
    private let previous: History
    private let services: [(id: UUID, current: History, previous: History)]

    init?(statement: LedgerStatement, today: Date, calendar: Calendar, rates: LedgerExchangeRates) {
        guard statement.canCompare, let start = statement.month, start <= today,
              let prior = LedgerStatement.month(byAdding: -1, to: start, calendar: calendar),
              let length = calendar.range(of: .day, in: .month, for: start)?.last,
              let priorLength = calendar.range(of: .day, in: .month, for: prior)?.last else { return nil }
        currentMonth = start
        previousMonth = prior
        currentLength = length
        self.priorLength = priorLength
        currency = statement.currency
        let isThisMonth = calendar.isDate(start, equalTo: today, toGranularity: .month)
        lastDay = isThisMonth ? calendar.component(.day, from: today) : length

        func history(_ rows: [LedgerPayment]) -> History {
            History(rows, rates: rates, currency: statement.currency)
        }
        let recent = history(statement.rows)
        let earlier = history(statement.previousRows)
        current = recent
        previous = earlier
        points = (1...lastDay).map { day in
            let a = recent.total(through: day)
            let b = earlier.total(through: min(priorLength, day))
            return Point(day: day, current: a.amount, previous: b.amount,
                         currentCount: a.count, previousCount: b.count)
        }
        priorSeries = (1...priorLength).map { earlier.total(through: $0).amount }

        // Group by stable identity. Two accounts may share a label, and
        // older entries may use a different name for the same service.
        let a = Dictionary(grouping: statement.rows, by: \.subscriptionID)
        let b = Dictionary(grouping: statement.previousRows, by: \.subscriptionID)
        let ids = Set(a.keys).union(b.keys).map { (key: $0.uuidString, id: $0) }.sorted { $0.key < $1.key }
        services = ids.map { ($0.id, history(a[$0.id] ?? []), history(b[$0.id] ?? [])) }
    }

    func breakdown(through day: Int?, fullPrevious: Bool) -> Breakdown {
        let end = max(1, min(day ?? lastDay, lastDay))
        let priorEnd = fullPrevious ? priorLength : min(end, priorLength)
        let a = current.total(through: end)
        let b = previous.total(through: priorEnd)
        // A missing month is not proof that spending rose or fell. In
        // contrast, a payment followed by an equal refund is a real zero.
        let delta = a.count > 0 && b.count > 0 ? a.difference(from: b) : nil
        var remainder = delta
        var changes: [Change] = []
        changes.reserveCapacity(services.count)
        for service in services {
            let now = service.current.total(through: end)
            let then = service.previous.total(through: priorEnd)
            let recent = service.current.rows.suffix(now.count)
            let earlier = service.previous.rows.suffix(then.count)
            guard let entry = recent.first ?? earlier.first else { continue }
            let change = now.difference(from: then)
            if let amount = change, let balance = remainder {
                remainder = balance - amount
            } else {
                remainder = nil
            }
            changes.append(Change(id: service.id, name: entry.subscriptionName,
                                  current: now.amount, previous: then.amount, delta: change,
                                  magnitude: change.map(abs) ?? -1,
                                  recent: recent, earlier: earlier))
        }
        // Equal absolute changes retain the stable ID ordering above.
        changes.sort { $0.magnitude > $1.magnitude }
        return Breakdown(current: a.amount, previous: b.amount, delta: delta,
                         currentDay: end, previousDay: priorEnd, currentCount: a.count, previousCount: b.count,
                         changes: changes, missing: a.missing.union(b.missing).sorted(),
                         roundingAdjustment: remainder == 0 ? nil : remainder)
    }

    private struct Total {
        static let empty = Total(day: 0, count: 0, amount: 0, missing: [])
        let day: Int
        let count: Int
        let amount: Decimal?
        let missing: Set<String>

        func difference(from other: Total) -> Decimal? {
            guard let lhs = amount, let rhs = other.amount else { return nil }
            return lhs - rhs
        }
    }

    /// Statement rows are newest first. Walk them in reverse once, saving
    /// a cumulative balance only on days with activity. Both the combined
    /// and per-service totals round once after netting each source currency.
    private struct History {
        let rows: [LedgerPayment]
        private var totals: [Total] = []

        init(_ rows: [LedgerPayment], rates: LedgerExchangeRates, currency: String) {
            self.rows = rows
            var amounts = LedgerCashConversions(currency: currency)
            var missing: Set<String> = []
            var checked: Set<String> = [currency]
            for index in rows.indices.reversed() {
                let entry = rows[index]
                let code = entry.currencyCode
                let day = entry.transactionDay.day
                if entry.amount != 0 && entry.settlement?.currency != currency &&
                    checked.insert(code).inserted && rates.quote(from: code, to: currency) == nil {
                    missing.insert(code)
                }
                amounts.record(entry)
                if index == 0 || rows[index - 1].transactionDay.day != day {
                    let amount = amounts.total(rates)
                    totals.append(Total(day: day, count: rows.count - index, amount: amount, missing: missing))
                }
            }
        }

        func total(through day: Int) -> Total {
            totals.last { $0.day <= day } ?? .empty
        }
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
