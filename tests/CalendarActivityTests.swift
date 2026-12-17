import Foundation

enum CalendarActivityTests {
    static func run() throws {
        let rates = LedgerExchangeRates(date: "2024-03-01", unitsPerUSD: ["USD": 1, "EUR": 2])
        let totals: [String: Decimal] = ["USD": 5, "EUR": 10]
        let net = rates.total(totals, in: "USD")
        let progress = CalendarActivity.budget(expectedNet: net, budgets: ["USD": 15, "EUR": 10],
                                                rates: rates, currency: "USD")!
        precondition(progress.forecast == 10 && progress.limit == 20 && progress.ratio == 0.5)
        let excess = CalendarActivity.budget(expectedNet: net, budgets: ["USD": 5], rates: rates, currency: "USD")!
        precondition(excess.ratio == 1 && excess.forecast - excess.limit == 5)
        for budgets: [String: Decimal] in [[:], ["JPY": 500], ["USD": 0]] {
            precondition(CalendarActivity.budget(expectedNet: net, budgets: budgets, rates: rates, currency: "USD") == nil)
        }
        let zones = ["UTC", "Asia/Taipei", "America/Los_Angeles", "America/Havana", "Pacific/Kiritimati"]
        for zone in zones {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            check(calendar)
            checkNetSpending(calendar)
        }
        print("Calendar payment badges, filters, timelines and combined budgets passed in \(zones.count) time zones")
    }

    private static func checkNetSpending(_ calendar: Calendar) {
        func cents(_ value: Int) -> Decimal { Decimal(value) / 100 }
        let today = BillingDay(isoString: "2026-12-18")!.date(in: calendar)!
        let future = BillingDay(isoString: "2026-12-23")!.date(in: calendar)!
        let rates = LedgerExchangeRates(date: "2026-12-18",
            unitsPerUSD: ["USD": 1, "EUR": cents(80), "CNY": cents(668), "TWD": cents(3153), "JPY": 149])
        let radio = Subscription(name: "Vinyl Radio", amount: cents(1099), currencyCode: "USD",
                                 category: .other, renewalDate: today, calendar: calendar)
        let drive = Subscription(name: "Storage", amount: 28, currencyCode: "CNY",
                                 category: .storage, renewalDate: today, calendar: calendar)
        let guide = Subscription(name: "Guide", amount: 13, currencyCode: "EUR",
                                 category: .education, renewalDate: future, calendar: calendar)
        let studio = Subscription(name: "Studio", amount: cents(39373), currencyCode: "CNY",
                                  category: .other, renewalDate: future, calendar: calendar)
        let payments = [radio, drive].map { plan in
            LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: today,
                          amount: plan.amount, currencyCode: plan.currencyCode, billingDate: today, calendar: calendar)
        }
        let refund = LedgerPayment(subscriptionID: radio.id, subscriptionName: radio.name, date: today,
                                   amount: 5, currencyCode: "USD", kind: .refund, billingDate: today,
                                   refundOf: payments[0].id, calendar: calendar)
        var ledger = LedgerSnapshot(subscriptions: [radio, drive, guide, studio],
                                    budgets: ["CNY": 580], payments: payments + [refund])
        func totals(_ code: String) -> LedgerCombinedOverview {
            let report = LedgerAnalytics.financeOverview(ledger, on: today, calendar: calendar)!
            let overview = LedgerCombinedOverview(report: report, snapshot: ledger, on: today, calendar: calendar,
                                                  rates: rates, currency: code)
            let month = LedgerMonthlyOutlook(month: report.currentMonth, snapshot: ledger, on: today, calendar: calendar)
            precondition(overview.forecast == overview.paid! + overview.remaining!)
            let net = month.expectedNet(in: code, rates: rates)
            precondition(net == overview.forecast)
            let progress = CalendarActivity.budget(expectedNet: net, budgets: ledger.budgets, rates: rates, currency: code)
            precondition(progress?.forecast == net && progress?.limit == overview.budget)
            let all = LedgerAnalysisCurrency(source: nil, display: code, rates: rates)
            precondition(all.expectedNet(month) == net)
            return overview
        }
        let converted = totals("CNY")
        precondition(converted.plan == cents(60369) && converted.paid == cents(6801) && converted.remaining == cents(50228))
        precondition(converted.forecast == cents(57029) && converted.budget == 580)
        for code in ["USD", "TWD", "JPY"] { _ = totals(code) }
        let report = LedgerAnalytics.financeOverview(ledger, on: today, calendar: calendar)!
        let month = LedgerMonthlyOutlook(month: report.currentMonth, snapshot: ledger, on: today, calendar: calendar)
        let amounts = month.originalAmounts
        precondition(amounts == ["CNY": cents(42173), "USD": cents(599), "EUR": 13])
        let charges = LedgerAnalytics.renewals(ledger, from: today, through: future, calendar: calendar)
        let all = LedgerAnalysisCurrency(source: nil, display: "CNY", rates: rates)
        let planned = all.categories(charges)
        precondition(planned.total == cents(60369) && planned.amounts.values.reduce(Decimal.zero, +) == planned.total)
        let original = LedgerAnalysisCurrency(source: "CNY", display: "CNY", rates: rates)
        precondition(original.expectedNet(month) == cents(42173) && original.categories(charges).total == cents(42173))
        let usd = LedgerAnalysisCurrency(source: "USD", display: "CNY", rates: rates)
        precondition(usd.expectedNet(month) == cents(599) && usd.categories(charges).total == cents(1099))
        let missing = LedgerExchangeRates(date: rates.date, unitsPerUSD: ["CNY": cents(668), "USD": 1])
        precondition(month.expectedNet(in: "CNY", rates: missing) == nil)
        precondition(CalendarActivity.budget(expectedNet: nil, budgets: ledger.budgets, rates: rates, currency: "CNY") == nil)
        ledger.payments[0].settlement = .init(source: "USD", currency: "CNY", reference: nil, actual: 75)
        ledger.payments[2].settlement = .init(source: "USD", currency: "CNY", reference: nil, actual: 30)
        precondition(totals("CNY").forecast == cents(57528))
        ledger.payments = payments
        precondition(totals("CNY").forecast == cents(60369))
        ledger.payments = []
        let blank = totals("CNY")
        precondition(blank.paid == 0 && blank.remaining == blank.forecast)
    }

    private static func check(_ calendar: Calendar) {
        func date(_ day: String) -> Date { BillingDay(isoString: day)!.date(in: calendar)! }
        let prepaid = date("2024-02-29")
        let due = date("2024-03-10")
        let first = Subscription(name: "Library", amount: 12, currencyCode: "USD", renewalDate: due,
                                 trialEndDate: due, customSchedule: LedgerCustomSchedule(kind: .dayInterval, interval: 7),
                                 calendar: calendar)
        let second = Subscription(name: "Backup", amount: 6, currencyCode: "USD", renewalDate: due, calendar: calendar)
        let quote = LedgerBillingReview(subscriptionID: first.id, date: due, amount: 10, currencyCode: "EUR", calendar: calendar)
        let advance = LedgerPayment(subscriptionID: first.id, subscriptionName: first.name, date: prepaid, amount: 10,
                                    currencyCode: "EUR", billingDate: due, calendar: calendar)
        let unrelated = LedgerPayment(subscriptionID: second.id, subscriptionName: second.name, date: due, amount: 6,
                                      currencyCode: "USD", calendar: calendar)
        var ledger = LedgerSnapshot(subscriptions: [first, second], payments: [advance, unrelated], billingReviews: [quote])
        func days(_ filter: CalendarItemFilter? = nil, _ currency: String? = nil,
                  month: Date? = nil) -> [Date: CalendarDayActivity] {
            CalendarActivity.days(in: LedgerAnalytics.month(ledger, containing: month ?? due, calendar: calendar),
                                  snapshot: ledger, today: due, calendar: calendar,
                                  selectedCurrency: currency, selectedKind: filter)
        }

        let day = days()[due]!
        precondition(day.events.count == 3 && day.badge == .partial)
        precondition(day.bills[first.id]?.state == .paid && day.bills[second.id]?.state == .unconfirmed)
        precondition(day.payments.map(\.id) == [unrelated.id])
        precondition(days(.payment, month: prepaid)[prepaid]?.payments.map(\.id) == [advance.id])
        let euros = days(nil, "EUR")
        precondition(euros.count == 1 && euros[due]?.badge == .paid)
        precondition(euros[due]?.events.count == 1 && euros[due]?.firstCharge?.subscription.id == first.id)
        precondition(euros[due]?.bills.count == 1)
        precondition(days(.trialEnd, "EUR").isEmpty && days(.trialEnd, "USD")[due]?.events.count == 1)
        precondition(days(.payment)[due]?.events.isEmpty == true)
        precondition(days(.charge)[due]?.payments.isEmpty == true)

        ledger.payments.removeAll()
        precondition(days()[due]!.badge == .none)
        for part in [4, 6] {
            ledger.payments.append(LedgerPayment(subscriptionID: first.id, subscriptionName: first.name, date: due,
                amount: Decimal(part), currencyCode: "EUR", billingDate: due, calendar: calendar))
            precondition(days(.charge, "EUR")[due]?.badge == (part == 4 ? .partial : .paid))
        }
        ledger.payments.append(LedgerPayment(subscriptionID: second.id, subscriptionName: second.name, date: due,
            amount: 6, currencyCode: "USD", billingDate: due, calendar: calendar))
        precondition(days()[due]?.badge == .paid)
        ledger.payments.append(LedgerPayment(subscriptionID: second.id, subscriptionName: second.name, date: due,
            amount: 6, currencyCode: "USD", kind: .refund, billingDate: due, calendar: calendar))
        precondition(days()[due]!.badge == .none, "A refund cannot present the day as fully paid")
    }
}
