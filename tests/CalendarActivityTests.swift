import Foundation

enum CalendarActivityTests {
    static func run() throws {
        let rates = LedgerExchangeRates(date: "2024-03-01", unitsPerUSD: ["USD": 1, "EUR": 2])
        let totals: [String: Decimal] = ["USD": 5, "EUR": 10]
        let progress = CalendarActivity.budget(totals: totals, budgets: ["USD": 15, "EUR": 10],
                                                rates: rates, currency: "USD")!
        precondition(progress.forecast == 10 && progress.limit == 20 && progress.ratio == 0.5)
        let excess = CalendarActivity.budget(totals: totals, budgets: ["USD": 5], rates: rates, currency: "USD")!
        precondition(excess.ratio == 1 && excess.forecast - excess.limit == 5)
        for budgets: [String: Decimal] in [[:], ["JPY": 500], ["USD": 0]] {
            precondition(CalendarActivity.budget(totals: totals, budgets: budgets, rates: rates, currency: "USD") == nil)
        }
        let zones = ["UTC", "Asia/Taipei", "America/Los_Angeles", "America/Havana", "Pacific/Kiritimati"]
        for zone in zones {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            check(calendar)
        }
        print("Calendar payment badges, filters, timelines and combined budgets passed in \(zones.count) time zones")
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
