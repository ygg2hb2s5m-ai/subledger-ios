import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum FutureTests {
    #if !LEDGER_INTEGRATION
    static func main() throws { try run() }
    #endif

    static func run() throws {
        let zones = ["UTC", "America/Los_Angeles", "Asia/Taipei", "Australia/Lord_Howe"]
        for name in zones {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: name)!
            check(calendar)
        }
        print("Future spending scenarios, commitments, dates and FX passed in \(zones.count) time zones")
    }

    private static func check(_ calendar: Calendar) {
        func date(_ value: String) -> Date {
            BillingDay(isoString: value)!.date(in: calendar)!
        }
        let rates = LedgerExchangeRates(date: "2024-01-01", unitsPerUSD: ["USD": 1, "EUR": 0.5, "CAD": 3])
        let first = date("2024-01-31")
        func plan(_ name: String, _ amount: Decimal, in code: String = "USD",
                  cycle: BillingCycle = .monthly) -> Subscription {
            Subscription(name: name, amount: amount, currencyCode: code, cycle: cycle,
                         renewalDate: first, calendar: calendar)
        }
        let radio = plan("Radio", 10)
        let tv = plan("TV", 20)
        let gym = plan("Gym", 7)
        let games = plan("Games", 5, in: "EUR")
        let oneOff = plan("Book", 13, cycle: .once)
        var stopped = plan("Past", 50)
        stopped.status = .cancelled
        let original = LedgerSnapshot(subscriptions: [radio, tv, gym, games, oneOff, stopped])
        let simulator = FutureSimulator(original, on: first.addingTimeInterval(1_200), calendar: calendar)
        let changes: [UUID: FutureSimulator.Change] = [radio.id: .annual(90), tv.id: .downgrade(8),
                                                       gym.id: .increase(9), games.id: .cancel]
        precondition(simulator.options.count == 4)
        for horizon in FutureSimulator.Horizon.allCases {
            let years = Decimal(horizon.rawValue)
            let report = simulator.compare(changes, at: horizon, rates: rates, currency: "USD")
            precondition(report.current == 564 * years + 13 && report.proposed == 294 * years + 13)
            precondition(report.difference == -270 * years)
            precondition(simulator.compare([:], at: horizon, rates: rates, currency: "USD").difference == 0)
            let option = simulator.options.first { $0.id == radio.id }!
            precondition(option.compare(.annual(90), at: horizon, rates: rates, currency: "USD").difference == -30 * years)
        }
        precondition(original.subscriptions == [radio, tv, gym, games, oneOff, stopped])
        let invalid: [UUID: FutureSimulator.Change] = [radio.id: .annual(-1), tv.id: .downgrade(21),
                                                        gym.id: .increase(6), games.id: .increase(Decimal.nan)]
        precondition(simulator.compare(invalid, at: .five, rates: rates, currency: "USD").difference == 0)
        let gap = simulator.compare(changes, at: .one, rates: .init(date: "", unitsPerUSD: [:]), currency: "USD")
        precondition(gap.current == nil && gap.difference == nil && gap.proposed == 307)

        // Reviewed foreign-currency quote, partial prepayment, dated repricing and cadence switch.
        var change = radio
        let march = date("2024-03-31")
        change.customSchedule = .init(kind: .monthInterval, interval: 2,
                                      transition: .init(effectiveOn: BillingDay(march, calendar: calendar), cycle: .yearly))
        change.priceChanges = [LedgerPriceChange(date: march, amount: 80, calendar: calendar)]
        let paid = LedgerPayment(subscriptionID: change.id, subscriptionName: change.name, date: first,
                                 amount: 4, currencyCode: "EUR", billingDate: first, calendar: calendar)
        let quote = LedgerBillingReview(subscriptionID: change.id, date: first, amount: 14,
                                        currencyCode: "EUR", calendar: calendar)
        let trial = FutureSimulator(.init(subscriptions: [change], payments: [paid], billingReviews: [quote]),
                                    on: first, calendar: calendar)
        let modified = trial.options[0]
        precondition(modified.effective == march && !modified.offersAnnual && modified.firstPrice == 80)
        let offer = modified.compare(.downgrade(60), at: .three, rates: rates, currency: "USD")
        precondition(offer.current == 260 && offer.proposed == 200)
        precondition(modified.compare(.cancel, at: .one, rates: rates, currency: "USD").difference == -100)

        // Free trial, skipped invoice and termination cap both original and annual dates.
        var limited = plan("Trial", 10)
        limited.trialEndDate = date("2024-02-15")
        limited.lifecycle = .init(terminatedOn: date("2024-06-01"), calendar: calendar)
        let skip = LedgerBillingReview(subscriptionID: limited.id, date: date("2024-02-29"), amount: 10,
                                       currencyCode: "USD", state: .skipped, calendar: calendar)
        let short = FutureSimulator(.init(subscriptions: [limited], billingReviews: [skip]), on: first, calendar: calendar)
        precondition(short.options[0].effective == march)
        let capped = short.compare([limited.id: .annual(99)], at: .five, rates: rates, currency: "USD")
        precondition(capped.current == 30 && capped.proposed == 99 && capped.difference == 69)

        let leap = date("2024-02-29")
        let leapPlan = Subscription(name: "Leap", amount: 20, currencyCode: "USD", renewalDate: leap, calendar: calendar)
        let leapSim = FutureSimulator(.init(subscriptions: [leapPlan]), on: leap, calendar: calendar)
        precondition(leapSim.ends[.one] == date("2025-02-27"))
        precondition(leapSim.compare([leapPlan.id: .annual(90)], at: .five, rates: rates, currency: "USD").proposed == 450)
        var prepaid = plan("Paid", 10)
        prepaid.customSchedule = .init(kind: .dates, dates: [BillingDay(first, calendar: calendar), BillingDay(march, calendar: calendar)])
        let full = LedgerPayment(subscriptionID: prepaid.id, subscriptionName: prepaid.name, date: first,
                                 amount: 10, currencyCode: "USD", billingDate: first, calendar: calendar)
        let finite = FutureSimulator(.init(subscriptions: [prepaid], payments: [full]), on: first, calendar: calendar)
        precondition(!finite.options[0].offersAnnual && finite.options[0].nextBalance == march)
        precondition(finite.compare([prepaid.id: .cancel], at: .five, rates: rates, currency: "USD").difference == -10)

        // The aggregate rounds once. Two tiny items must not be individually rounded down.
        let small = FutureSimulator(.init(subscriptions: [plan("A", 0.01, in: "CAD", cycle: .once),
                                                          plan("B", 0.01, in: "CAD", cycle: .once)]),
                                    on: first, calendar: calendar)
        precondition(small.compare([:], at: .one, rates: rates, currency: "USD").current == 0.01)
    }
}
