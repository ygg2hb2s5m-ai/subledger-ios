import Foundation

/// Pure, local cash-flow comparison. Fixed expenses contribute to both sides.
/// The three horizons share a single pass through each plan's actual schedule.
struct FutureSimulator {
    enum Horizon: Int, CaseIterable, Identifiable {
        case one = 1, three = 3, five = 5
        var id: Int { rawValue }
    }

    enum Change: Equatable {
        case cancel
        case downgrade(Decimal)
        case increase(Decimal)
        case annual(Decimal)

        var price: Decimal? {
            switch self {
            case .cancel: return nil
            case .downgrade(let value), .increase(let value), .annual(let value): return value
            }
        }
    }

    struct Comparison: Identifiable {
        let horizon: Horizon
        let current: Decimal?
        let proposed: Decimal?
        var id: Horizon { horizon }
        var difference: Decimal? {
            guard let current = current, let proposed = proposed else { return nil }
            return proposed - current
        }
    }

    // Original currency amounts are converted only after summation. Never
    // subtract individually rounded amounts to compute the scenario total.
    fileprivate typealias Amounts = [String: Decimal]

    fileprivate struct Segment {
        var current: Amounts = [:]
        var committed: Amounts = [:]
        var renewals = 0
        var yearly = 0

        func amounts(_ change: Change?, currency: String) -> Amounts {
            guard let change = change else { return current }
            var proposed = committed
            switch change {
            case .cancel: return [:]
            case .downgrade(let amount), .increase(let amount):
                proposed[currency, default: 0] += Decimal(renewals) * amount
            case .annual(let amount):
                proposed[currency, default: 0] += Decimal(yearly) * amount
            }
            return proposed
        }
    }

    struct Option: Identifiable {
        let plan: Subscription
        let nextBalance: Date
        let effective: Date?
        let firstPrice: Decimal?
        let offersAnnual: Bool
        fileprivate let segments: [Horizon: Segment]
        var id: UUID { plan.id }

        func allows(_ change: Change) -> Bool {
            if change == .cancel { return true }
            guard let price = change.price, let start = firstPrice,
                  (try? LedgerValidation.validateBudget(price, currencyCode: plan.currencyCode)) != nil else { return false }
            switch change {
            case .cancel: return true
            case .downgrade: return price < start
            case .increase: return price > start
            case .annual: return offersAnnual && price > 0
            }
        }

        func compare(_ change: Change?, at horizon: Horizon,
                     rates: LedgerExchangeRates, currency: String) -> Comparison {
            let segment = segments[horizon] ?? Segment()
            let valid = change.flatMap { allows($0) ? $0 : nil }
            return Comparison(horizon: horizon, current: rates.total(segment.current, in: currency),
                              proposed: rates.total(segment.amounts(valid, currency: plan.currencyCode), in: currency))
        }
    }

    let start: Date
    let ends: [Horizon: Date]
    let options: [Option]
    private let fixed: [Horizon: Amounts]

    init(_ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) {
        let today = calendar.startOfDay(for: date)
        let limits = Dictionary(uniqueKeysWithValues: Horizon.allCases.map { horizon in
            let anniversary = calendar.date(byAdding: .month, value: 12 * horizon.rawValue, to: today) ?? today
            return (horizon, calendar.startOfDay(for: anniversary))
        })
        let final = (limits[.five] ?? today).addingTimeInterval(-1)
        let payments = Dictionary(grouping: snapshot.payments, by: \.subscriptionID)
        let reviews = Dictionary(grouping: snapshot.billingReviews, by: \.subscriptionID)
        var editable: [Option] = []
        var fixed: [Horizon: Amounts] = [:]

        // Scope events by plan to bound peak memory, including daily schedules.
        for plan in snapshot.subscriptions {
            let scoped = LedgerSnapshot(subscriptions: [plan], payments: payments[plan.id] ?? [],
                                        billingReviews: reviews[plan.id] ?? [])
            let events = LedgerAnalytics.scheduledEvents(scoped, from: today, through: final, calendar: calendar)
                .filter { $0.kind == .charge }
            guard !events.isEmpty else { continue }
            let outstanding = LedgerAnalytics.outstandingEvents(scoped, events: events, today: today, calendar: calendar)
            let firstDue = outstanding.first?.event.date
            let adjustable = !plan.renewalMode.stopsRepeating
            // Don't charge an annual plan over an existing prepayment or
            // rewrite a recorded quote. Use one stable cutover for all spans.
            let linkedDays = scoped.payments.compactMap { entry -> Date? in
                guard let paid = entry.transactionDate(in: calendar), paid <= today else { return nil }
                return entry.billingDay?.date(in: calendar)
            }
            let reviewedDays = scoped.billingReviews.compactMap { BillingDay(isoString: $0.dateText)?.date(in: calendar) }
            let committedThrough = (linkedDays + reviewedDays).filter { $0 <= final }.max() ?? .distantPast
            let effective = events.first { $0.date > committedThrough }?.date
            let canConvert = effective.map {
                plan.effectiveBillingCycle(on: $0, calendar: calendar) != .yearly
                    && (plan.customSchedule?.kind != .dates || plan.customSchedule?.transition != nil)
            } ?? false
            var yearly: [Date] = []
            if let first = effective, adjustable, canConvert {
                // New annual contract starts on the actual next eligible bill.
                // Its anniversaries still respect pauses and termination dates.
                let annual = Subscription(id: plan.id, name: plan.name, amount: plan.amount,
                                          currencyCode: plan.currencyCode, cycle: .yearly,
                                          renewalDate: first, status: plan.status,
                                          lifecycle: plan.lifecycle, calendar: calendar)
                yearly = annual.renewalDates(from: first, through: final, calendar: calendar)
            }
            var segments: [Horizon: Segment] = [:]
            for (span, limit) in limits {
                var segment = Segment()
                for item in outstanding where item.event.date < limit {
                    guard let bill = item.balance else { continue }
                    segment.current[bill.currencyCode, default: 0] += bill.amount
                    if item.event.date <= committedThrough {
                        segment.committed[bill.currencyCode, default: 0] += bill.amount
                    }
                }
                segment.renewals = events.reduce(0) { count, event in
                    count + (event.date > committedThrough && event.date < limit ? 1 : 0)
                }
                segment.yearly = yearly.filter { $0 < limit }.count
                if adjustable {
                    segments[span] = segment
                } else {
                    fixed[span, default: [:]].merge(segment.current, uniquingKeysWith: +)
                }
            }
            if adjustable, let first = firstDue ?? effective {
                editable.append(Option(plan: plan, nextBalance: first, effective: effective,
                                       firstPrice: effective.map { plan.price(on: $0, calendar: calendar) },
                                       offersAnnual: canConvert, segments: segments))
            }
        }
        self.start = today
        self.ends = limits.mapValues { calendar.startOfDay(for: $0.addingTimeInterval(-1)) }
        self.options = editable.sorted {
            if $0.nextBalance != $1.nextBalance { return $0.nextBalance < $1.nextBalance }
            if $0.plan.name == $1.plan.name { return $0.id.uuidString < $1.id.uuidString }
            return $0.plan.name.localizedStandardCompare($1.plan.name) == .orderedAscending
        }
        self.fixed = fixed
    }

    func compare(_ changes: [UUID: Change], at horizon: Horizon,
                 rates: LedgerExchangeRates, currency: String) -> Comparison {
        var base = fixed[horizon] ?? [:]
        var simulation = base
        for option in options {
            guard let segment = option.segments[horizon] else { continue }
            let change = changes[option.id].flatMap { option.allows($0) ? $0 : nil }
            base.merge(segment.current, uniquingKeysWith: +)
            simulation.merge(segment.amounts(change, currency: option.plan.currencyCode), uniquingKeysWith: +)
        }
        return Comparison(horizon: horizon, current: rates.total(base, in: currency),
                          proposed: rates.total(simulation, in: currency))
    }
}
