import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum AnnualTests {
    static func main() throws { try run() }

    static func run() throws {
        for zone in ["UTC", "America/Los_Angeles", "Europe/Berlin", "Asia/Kathmandu", "Pacific/Kiritimati"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            verify(calendar)
        }
        print("Annual cash, price history, rankings and documented discounts passed in five time zones")
    }

    private static func verify(_ calendar: Calendar) {
        func day(_ value: String) -> Date { BillingDay(isoString: value)!.date(in: calendar)! }
        let jan = day("2024-01-01"), feb = day("2024-02-29"), now = day("2024-08-28")
        let fx = LedgerExchangeRates(date: "2024-08-27", unitsPerUSD: ["USD": 1, "EUR": 2, "CNY": 7])
        let film = Subscription(name: "Cinema", amount: 20, currencyCode: "EUR", category: .entertainment,
                                renewalDate: jan, archived: true, priceChanges: [
                                    .init(date: day("2023-12-31"), amount: 18, calendar: calendar),
                                    .init(date: jan, amount: 12, calendar: calendar),
                                    .init(date: day("2024-04-01"), amount: 14, calendar: calendar),
                                    .init(date: day("2024-10-01"), amount: 26, calendar: calendar)
                                ], calendar: calendar)
        let code = Subscription(name: "Editor", amount: 9, currencyCode: "USD", category: .productivity,
                                renewalDate: jan, calendar: calendar)
        func payment(_ item: Subscription, _ date: Date, _ amount: Decimal, _ bill: Date? = nil,
                     _ kind: LedgerPayment.Kind = .paid) -> LedgerPayment {
            LedgerPayment(subscriptionID: item.id, subscriptionName: item.name, date: date,
                          amount: amount, currencyCode: item.currencyCode, kind: kind,
                          billingDate: bill, calendar: calendar)
        }
        func report(_ snapshot: LedgerSnapshot, year: Int? = nil, currency: String = "USD") -> AnnualReview {
            AnnualReview(snapshot: snapshot, year: year, today: now, calendar: calendar, rates: fx, currency: currency)
        }
        let old = day("2023-12-31")
        let split = day("2024-02-01")
        var ledger = LedgerSnapshot(subscriptions: [film, code], payments: [
            payment(film, old, 12, jan), payment(film, split, 7, split),
            payment(film, feb, 5, split), payment(film, feb, 2, jan, .refund),
            payment(code, jan, 9), payment(code, now, 9),
            payment(code, day("2024-08-29"), 900), payment(film, day("2025-01-01"), 200)
        ])
        let current = report(ledger)
        precondition(current.years == [2024, 2023] && current.months.count == 12)
        precondition(current.paid == 24 && current.refunded == 1 && current.net == 23)
        precondition(current.months[0] == 9 && current.months[1] == 5 && current.months[2] == nil)
        precondition(current.peak == 0 && current.largest?.id == code.id && current.largest?.amount == 18)
        precondition(current.categories.map(\.category) == [.productivity, .entertainment])
        precondition(current.prices.map(\.from) == [12, 18] && current.prices.map(\.to) == [14, 12])
        precondition(current.savings == 4 && current.discounts.count == 1 && current.discounts[0].date == split)
        let prior = report(ledger, year: 2023)
        precondition(prior.savings == 0 && prior.net == 6 && prior.months[11] == 6)
        precondition(report(ledger, year: 2025).year == 2024)
        var pinned = payment(film, feb, 20)
        pinned.settlement = .init(source: "EUR", currency: "USD", reference: nil, actual: 30)
        ledger.payments.append(pinned)
        precondition(report(ledger).net == 53 && report(ledger).largest?.id == film.id)
        precondition(report(ledger, currency: "CNY").net == 231)
        ledger.subscriptions.remove(at: 0)
        precondition(report(ledger).net == 53 && report(ledger).categories.first?.category == .other)
        precondition(report(ledger).largest?.name == film.name)
        var unknown = payment(film, feb, 30)
        unknown.currencyCode = "JPY"
        ledger.payments.append(unknown)
        let missing = report(ledger)
        precondition(missing.missing == ["JPY"] && missing.net == nil && missing.peak == nil)
        precondition(missing.largest == nil && missing.categories.isEmpty && missing.months[0] == 9)
        let credits = report(LedgerSnapshot(payments: [payment(code, feb, 6, nil, .refund)]))
        precondition(credits.net == -6 && credits.largest == nil && credits.months[1] == -6)
        let empty = report(LedgerSnapshot())
        precondition(!empty.hasEntries && empty.peak == nil && empty.discounts.isEmpty && empty.years == [2024])

        let april = day("2024-04-01"), june = day("2024-06-01")
        let quote = LedgerBillingReview(subscriptionID: film.id, date: april, amount: 14,
                                        currencyCode: "EUR", state: .disputed, calendar: calendar)
        var settled = LedgerSnapshot(subscriptions: [film], payments: [
            payment(film, old, 12, jan), payment(film, split, 11, split),
            payment(film, feb, 12, feb), payment(film, april, 14, april),
            payment(film, june, 14, june), payment(film, june, 14, june)
        ], billingReviews: [quote])
        precondition(report(settled).savings == 4 && report(settled).discounts.first?.date == jan)
        settled.billingReviews.removeAll()
        precondition(report(settled).savings == 7)
        let before = settled
        settled.subscriptions[0].amount = 22
        settled.appendLifecycleEvents(from: before, on: now)
        let edited = report(settled)
        precondition(edited.prices.count == 3 && edited.prices.first?.edited == true)
        precondition(edited.prices.first?.from == 20 && edited.prices.first?.to == 22)
    }
}
