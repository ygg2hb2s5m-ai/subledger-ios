import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
struct RateTests {
    private static func independentPreferences() {
        let suite = "orbidue.preferences." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        typealias Currency = LedgerCurrencyPreferences
        let local = Locale(identifier: "en_GB")
        precondition(Currency.main(defaults: defaults, systemLocale: local) == "GBP")
        // Upgrade a ledger whose previous main currency followed Chinese.
        defaults.set("", forKey: Currency.mainKey)
        defaults.set("zh-Hans", forKey: LedgerLocalization.preferenceKey)
        precondition(Currency.main(defaults: defaults, systemLocale: local) == "CNY")
        precondition(Currency.newSubscription(defaults: defaults) == "CNY")
        defaults.set("EUR", forKey: Currency.newSubscriptionKey)
        let existing = Subscription(name: "Original", amount: 13,
                                    currencyCode: Currency.newSubscription(defaults: defaults), renewalDate: Date())
        defaults.set("USD", forKey: Currency.newSubscriptionKey)
        for language in LedgerLanguage.allCases.map(\.rawValue) + [""] {
            defaults.set(language, forKey: LedgerLocalization.preferenceKey)
            precondition(Currency.main(defaults: defaults, systemLocale: local) == "CNY")
            precondition(Currency.newSubscription(defaults: defaults) == "USD")
            let locale = LedgerLocalization.resolve(preference: language, systemLocale: local).locale
            for (code, mark) in ["TWD": "NT$", "HKD": "HK$", "USD": "$", "AUD": "A$", "CAD": "CA$",
                                 "CNY": "¥", "EUR": "€", "JPY": "JP¥"] {
                let value = LedgerFormatting.amount(48, currencyCode: code, locale: locale)
                precondition(value.contains(mark), "\(language) \(code) lost its currency: \(value)")
            }
        }
        for identifier in ["zh-Hans-CN", "zh-Hant-TW", "en-US"] {
            let locale = Locale(identifier: identifier)
            let amount = Decimal(265126) / 100
            let twd = LedgerFormatting.amount(amount, currencyCode: "TWD", locale: locale)
            let usd = LedgerFormatting.amount(amount, currencyCode: "USD", locale: locale)
            precondition(twd.contains("NT$") && usd.contains("$") && !usd.contains("NT$") && twd != usd)
        }
        defaults.set("TWD", forKey: Currency.mainKey)
        precondition(Currency.newSubscription(defaults: defaults) == "USD")
        defaults.set("", forKey: Currency.newSubscriptionKey)
        precondition(Currency.newSubscription(defaults: defaults) == "TWD")
        precondition(existing.currencyCode == "EUR" && existing.amount == 13)
    }

    static func main() throws {
        let calendar = LedgerCalendar.current
        func day(_ text: String) -> Date { BillingDay(isoString: text)!.date(in: calendar)! }
        let today = day("2026-10-31")
        let previousDay = day("2026-09-15")
        let current = LedgerExchangeRates(date: "2026-10-31", unitsPerUSD: ["USD": 1, "EUR": 0.8, "CNY": 7.2])
        let previous = LedgerExchangeRates(date: "2026-09-13", unitsPerUSD: ["USD": 1, "EUR": 0.7, "CNY": 7])
        let neutral = LedgerExchangeRates(date: "2026-11-04", unitsPerUSD: ["USD": 1])
        independentPreferences()

        let file = try Data(contentsOf: URL(fileURLWithPath: "SubLedger/ExchangeRates.json"))
        let table = LedgerExchangeRates.decode(file)!
        let restored = table.archiveData.flatMap(LedgerExchangeRates.decode)
        precondition(restored?.date == table.date && restored?.unitsPerUSD == table.unitsPerUSD)
        let history = LedgerRateHistory(current: current, earlier: [neutral, previous])
        func use(_ date: Date) -> String { history.table(on: BillingDay(date, calendar: calendar)).date }
        precondition(use(today) == current.date && use(previousDay) == previous.date)
        precondition(use(day("2025-01-01")) == current.date && use(day("2026-10-30")) == previous.date)
        precondition(!LedgerRatePolicy.shouldRefresh(enabled: false, last: nil, now: today, calendar: calendar))
        precondition(LedgerRatePolicy.shouldRefresh(enabled: true, last: nil, now: today, calendar: calendar))
        precondition(!LedgerRatePolicy.shouldRefresh(enabled: true, last: today, now: today.addingTimeInterval(7200), calendar: calendar))
        precondition(LedgerRatePolicy.shouldRefresh(enabled: true, last: today.addingTimeInterval(-1), now: today, calendar: calendar))

        let service = Subscription(name: "Storage", amount: 10, currencyCode: "EUR", renewalDate: previousDay)
        func entry(_ day: Date, _ amount: Decimal, _ currency: String = "EUR",
                   _ kind: LedgerPayment.Kind = .paid, _ fx: LedgerPayment.Settlement? = nil) -> LedgerPayment {
            LedgerPayment(subscriptionID: service.id, subscriptionName: service.name, date: day, amount: amount,
                          currencyCode: currency, kind: kind, settlement: fx, calendar: calendar)
        }
        let earlier = entry(previousDay, 10, "EUR", .paid, previous.lock(from: "EUR", to: "CNY"))
        let booked = entry(day("2026-10-03"), 10, "EUR", .paid, current.lock(from: "EUR", to: "CNY"))
        var input = LedgerSettlementDraft(payment: nil)
        input.choice = .actual
        input.text = "12" + (LedgerLocalization.locale.decimalSeparator ?? ".") + "34"
        let manual = try input.resolve(original: nil, day: booked.transactionDay, amount: 2, kind: .refund,
                                       source: "EUR", target: "CNY", rates: current)
        var credit = entry(today, 2, "EUR", .refund, manual)
        credit.refundOf = booked.id
        precondition(credit.settlement?.actual == Decimal(1234) / 100)
        let ledger = LedgerSnapshot(subscriptions: [service], payments: [earlier, booked, credit])
        let encoded = try LedgerStorage.encodeBackup(ledger)
        let decoded = try LedgerStorage.decodeBackup(encoded)
        precondition(decoded.payments == ledger.payments && decoded.payments.allSatisfy(\.hasValidSettlement))

        func statement(_ rates: LedgerExchangeRates, currency: String = "CNY", filter: LedgerPayment.Kind? = nil,
                       extra: [LedgerPayment] = []) -> LedgerStatement {
            LedgerStatement(payments: ledger.payments + extra, month: today, today: today,
                            calendar: calendar, rates: rates, currency: currency, kind: filter)
        }
        let overview = LedgerAnalytics.financeOverview(ledger, on: today, calendar: calendar)!
        for rates in [previous, current, neutral] {
            let summary = statement(rates)
            let totals = LedgerCombinedOverview(report: overview, snapshot: ledger, on: today, calendar: calendar,
                                                rates: rates, currency: "CNY")
            precondition(summary.net == Decimal(7766) / 100 && summary.paid == 90 && summary.refunded == Decimal(1234) / 100)
            precondition(summary.previousNet == 100 && summary.missing.isEmpty && summary.hasLockedPayments)
            precondition(summary.amounts["EUR"]?.net == 8 && !summary.hasLivePayments)
            precondition(totals.paid == summary.net && totals.trend.last?.net == summary.net)
            precondition(totals.trend.dropLast().last?.net == summary.previousNet)
            let comparison = LedgerMonthComparison(statement: summary, today: today, calendar: calendar, rates: rates)!
            precondition(comparison.points[2].current == 90 && comparison.points[30].current == summary.net)
            let end = comparison.breakdown(through: nil, fullPrevious: true)
            precondition(end.delta == Decimal(-2234) / 100 && end.changes.first?.delta == end.delta && end.missing.isEmpty)
            let filtered = statement(rates, filter: .refund)
            precondition(filtered.net == -Decimal(1234) / 100 && !filtered.usesEstimates)
        }
        precondition(statement(current, currency: "EUR").net == 8)
        precondition(statement(current, currency: "USD").net == 10)
        let mixed = statement(neutral, extra: [entry(today, 1)])
        precondition(mixed.net == nil && mixed.missing == ["EUR"] && mixed.refunded == Decimal(1234) / 100)
        precondition(statement(current, extra: [entry(today, 1)]).net == Decimal(8666) / 100)

        var invalid = credit
        for bad in [
            LedgerPayment.Settlement(source: "EUR", currency: "EUR", reference: nil, actual: 1),
            LedgerPayment.Settlement(source: "USD", currency: "CNY", reference: nil, actual: 1),
            LedgerPayment.Settlement(source: "EUR", currency: "---", reference: nil, actual: 1),
            LedgerPayment.Settlement(source: "EUR", currency: "CNY", reference: nil, actual: -1),
            LedgerPayment.Settlement(source: "EUR", currency: "CNY", reference: nil, actual: 0.00001),
            LedgerPayment.Settlement(source: "EUR", currency: "CNY", reference: booked.settlement?.reference, actual: 1),
            LedgerPayment.Settlement(source: "EUR", currency: "CNY", reference: nil, actual: nil),
            LedgerPayment.Settlement(source: "EUR", currency: "CNY",
                reference: .init(day: booked.transactionDay, fromUnits: 0, toUnits: 1), actual: nil)
        ] {
            invalid.settlement = bad
            precondition(!invalid.hasValidSettlement)
            do { try LedgerValidation.validate(invalid); preconditionFailure("Malformed FX record accepted") }
            catch { }
        }

        let same = LedgerSettlementDraft(payment: booked)
        let locked = try same.resolve(original: booked, day: booked.transactionDay, amount: booked.amount, kind: .paid,
                                     source: "EUR", target: "USD", rates: previous)
        precondition(locked == booked.settlement)
        do {
            _ = try same.resolve(original: booked, day: booked.transactionDay, amount: 11, kind: .paid,
                                 source: "EUR", target: "CNY", rates: current)
            preconditionFailure("A stale quote survived a correction")
        } catch LedgerSettlementDraft.Issue.revise { }
        let legacy = entry(previousDay, 3)
        let migrated = history.changes(for: ledger.payments + [
            legacy, entry(today, 0), entry(today, 2, "CNY"), entry(today, 2, "CAD"), entry(day("2026-11-01"), 8)
        ], target: "CNY", today: today, calendar: calendar)
        precondition(migrated.count == 1 && migrated[legacy.id]?.reference?.day.isoString == previous.date)
        print("Independent currencies, localized symbols, daily refresh, locked settlements, backups, dates, reports and validation passed")
    }
}
