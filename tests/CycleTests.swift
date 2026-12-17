import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum CycleTests {
    typealias Rule = LedgerCustomSchedule

    static func main() throws {
        let zones = ["UTC", "America/Los_Angeles", "America/Havana", "America/Santiago",
                     "Asia/Kathmandu", "Pacific/Kiritimati", "Europe/Berlin", "Australia/Lord_Howe"]
        for zone in zones {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            try check(calendar)
        }
        print("Custom billing, switches, dated pricing, lifecycle and backup checks passed in \(zones.count) time zones")
    }

    private static func check(_ calendar: Calendar) throws {
        func day(_ value: String) -> BillingDay { BillingDay(isoString: value)! }
        func date(_ value: String) -> Date { day(value).date(in: calendar)! }
        func label(_ value: Date) -> String { BillingDay(value, calendar: calendar).isoString }
        let first = date("2024-01-31")
        let end = date("2024-12-31")
        func make(_ rule: Rule) -> Subscription {
            Subscription(name: "Station", amount: 10, currencyCode: "USD", renewalDate: first,
                         customSchedule: rule, calendar: calendar)
        }
        func dates(_ plan: Subscription, through limit: Date) -> [String] {
            plan.renewalDates(from: first, through: limit, calendar: calendar).map(label)
        }

        for n in [1, 10, 28, 45, 365, 3650] {
            let plan = make(Rule(kind: .dayInterval, interval: n))
            try LedgerValidation.validate(plan)
            precondition(plan.effectiveBillingCycle(on: first, calendar: calendar) == nil)
            let bills = plan.renewalDates(from: first, through: end, calendar: calendar)
            let expected = stride(from: 0, through: 335, by: n).map { index in
                calendar.startOfDay(for: calendar.date(byAdding: .day, value: index, to: first)!)
            }
            precondition(bills == expected, "Respect local midnight and DST for \(n)-day periods")
            let pick = date("2024-07-15")
            let next = plan.nextRenewal(on: pick, calendar: calendar)!
            precondition(next >= pick && calendar.isDate(next, inSameDayAs:
                calendar.date(byAdding: .day, value: ((166 + n - 1) / n) * n, to: first)!))
        }
        let bimonthly = make(Rule(kind: .monthInterval, interval: 2))
        precondition(dates(bimonthly, through: end) == [
            "2024-01-31", "2024-03-31", "2024-05-31", "2024-07-31", "2024-09-30", "2024-11-30"
        ])
        let selected = make(Rule(kind: .selectedMonths, months: [2, 4, 10]))
        precondition(dates(selected, through: date("2025-03-01")) == [
            "2024-02-29", "2024-04-30", "2024-10-31", "2025-02-28"
        ], "Only selected months may charge. February never shifts April's anchor")
        let annual = make(Rule(kind: .selectedMonths, months: [2]))
        precondition(annual.effectiveBillingCycle(on: first, calendar: calendar) == .yearly)
        precondition(selected.effectiveBillingCycle(on: first, calendar: calendar) == nil)
        precondition(annual.nextRenewal(on: date("2028-01-01"), calendar: calendar) == date("2028-02-29"))

        let customDays = ["2024-02-04", "2024-04-13", "2024-05-16"]
        var finite = make(Rule(kind: .dates, dates: customDays.map(day)))
        precondition(dates(finite, through: end) == customDays)
        precondition(finite.nextRenewal(on: date("2024-05-17"), calendar: calendar) == nil)
        precondition(LedgerAnalytics.totals(.init(subscriptions: [finite]), on: first, calendar: calendar).first?.yearly == 30)
        finite.lifecycle = .init(pausedOn: date("2024-04-01"), resumesOn: date("2024-05-15"), calendar: calendar)
        precondition(dates(finite, through: end) == [customDays[0], customDays[2]])
        finite.lifecycle?.pauseBilling = false
        precondition(dates(finite, through: end) == customDays)

        let transition = Rule.Transition(effectiveOn: day("2024-03-31"), cycle: .yearly)
        var switched = make(Rule(kind: .standard, transition: transition))
        precondition(switched.effectiveBillingCycle(on: first, calendar: calendar) == .monthly)
        precondition(switched.effectiveBillingCycle(on: date("2024-03-31"), calendar: calendar) == .yearly)
        switched.priceChanges = [LedgerPriceChange(date: date("2024-03-31"), amount: 80, calendar: calendar)]
        precondition(dates(switched, through: date("2025-04-01")) == [
            "2024-01-31", "2024-02-29", "2024-03-31", "2025-03-31"
        ], "A charge on the switch day must only occur once")
        let snapshot = LedgerSnapshot(subscriptions: [switched])
        let bills = LedgerAnalytics.scheduledEvents(snapshot, from: first, through: end, calendar: calendar)
        precondition(bills.map(\.planAmount) == [10, 10, 80])
        precondition(LedgerAnalytics.totals(snapshot, on: first, calendar: calendar).first?.yearly == 100)
        let data = try LedgerStorage.encodeBackup(snapshot)
        let restored = try LedgerStorage.decodeBackup(data)
        precondition(restored.subscriptions == [switched])
        let csv = String(decoding: LedgerStorage.exportCSV(snapshot), as: UTF8.self)
        precondition(csv.contains("2024-03-31 yearly"))
        var changed = snapshot
        changed.subscriptions[0].customSchedule = nil
        changed.appendLifecycleEvents(from: snapshot, on: first)
        precondition(changed.lifecycleEvents.contains { $0.kind == .renewalChanged && $0.before?.contains("2024-03-31 yearly") == true })

        let independent = Rule.Transition(effectiveOn: day("2024-06-11"), cycle: .quarterly)
        finite.customSchedule?.transition = independent
        precondition(dates(finite, through: end) == customDays + ["2024-06-11", "2024-09-11", "2024-12-11"])
        var trial = Subscription(name: "Trial", amount: 7, renewalDate: first, trialEndDate: date("2024-02-29"),
                                 customSchedule: Rule(kind: .dayInterval, interval: 10, transition: transition), calendar: calendar)
        precondition(dates(trial, through: end) == ["2024-03-01", "2024-03-11", "2024-03-21", "2024-03-31"])
        trial.lifecycle = .init(terminatedOn: date("2024-03-31"), calendar: calendar)
        precondition(dates(trial, through: end) == ["2024-03-01", "2024-03-11", "2024-03-21"])
        trial.lifecycle = .init(pausedOn: date("2024-03-20"), resumesOn: date("2024-06-01"), calendar: calendar)
        precondition(dates(trial, through: date("2025-04-01")) == ["2024-03-01", "2024-03-11", "2025-03-31"])
        switched.autoRenew = false
        precondition(dates(switched, through: end) == ["2024-01-31"])

        let invalid: [Rule] = [
            .init(kind: .standard),
            .init(kind: .standard, transition: .init(effectiveOn: day("2024-03-31"), cycle: .once)),
            .init(kind: .dayInterval, interval: 0), .init(kind: .dayInterval, interval: 3651),
            .init(kind: .monthInterval, interval: 121), .init(kind: .monthInterval, interval: -1),
            .init(kind: .selectedMonths, months: []), .init(kind: .selectedMonths, months: [1, 4, 4]),
            .init(kind: .selectedMonths, months: [1, 13]), .init(kind: .selectedMonths, months: [10, 2]),
            .init(kind: .dates, dates: []), .init(kind: .dates, dates: [day("2024-01-30")]),
            .init(kind: .dates, dates: [day("2024-03-31")], transition: transition),
            .init(kind: .dates, dates: [day("2024-01-31"), day("2024-01-31")]),
            .init(kind: .dayInterval, interval: 10, months: [3]),
            .init(kind: .standard, transition: .init(effectiveOn: day("2024-01-30"), cycle: .monthly))
        ]
        for rule in invalid {
            let item = make(rule)
            precondition(!item.hasValidCustomSchedule)
            do {
                try LedgerValidation.validate(item)
                preconditionFailure("Invalid schedule passed ledger validation")
            } catch {}
        }
        var once = bimonthly
        once.cycle = .once
        precondition(!once.hasValidCustomSchedule)
    }
}
