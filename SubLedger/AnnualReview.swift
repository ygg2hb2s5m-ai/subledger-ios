import Foundation

/// A calendar-year statement, separate from the rolling twelve-month forecast.
/// Cash belongs to the transaction day. A paid discount belongs to its bill day.
struct AnnualReview {
    struct SubscriptionTotal {
        let id: UUID
        let name: String
        let amount: Decimal
    }

    struct CategoryTotal: Identifiable {
        let category: SubscriptionCategory
        let amount: Decimal
        var id: String { category.id }
    }

    struct PriceMove: Identifiable {
        let id: String
        let name: String
        let date: Date
        let from: Decimal
        let to: Decimal
        let currency: String
        let newCurrency: String
        let edited: Bool
    }

    struct Discount: Identifiable {
        let id: String
        let name: String
        let date: Date
        let currency: String
        let amount: Decimal
    }

    let year: Int
    let years: [Int]
    let currency: String
    let paid: Decimal?
    let refunded: Decimal?
    let net: Decimal?
    let months: [Decimal?]
    let recordedMonths: Set<Int>
    let largest: SubscriptionTotal?
    let categories: [CategoryTotal]
    let prices: [PriceMove]
    let discounts: [Discount]
    let savings: Decimal?
    let missing: [String]
    let missingSavings: [String]
    let rateDate: String?
    let hasEntries: Bool

    /// The most expensive month with a recorded transaction. Nil months have
    /// no records or cannot be converted, unlike a real zero after refunds.
    var peak: Int? {
        guard missing.isEmpty else { return nil }
        return months.indices.filter { (months[$0] ?? 0) > 0 }.max {
            (months[$0] ?? 0) < (months[$1] ?? 0)
        }
    }

    init(snapshot: LedgerSnapshot, year requested: Int? = nil, today: Date = Date(),
         calendar: Calendar = LedgerCalendar.current, rates: LedgerExchangeRates, currency: String) {
        let now = BillingDay(today, calendar: calendar)
        let selected = min(max(1, requested ?? now.year), now.year)
        var years: Set<Int> = [now.year, selected]
        let empty = LedgerCashConversions(currency: currency)
        var annual = empty
        var monthTotals: [Int: LedgerCashConversions] = [:]
        var totals: [UUID: LedgerCashConversions] = [:]
        var categories: [SubscriptionCategory: LedgerCashConversions] = [:]
        var names: [UUID: String] = [:]
        var bills: [BillKey: [LedgerPayment]] = [:]
        let cards = snapshot.subscriptions + snapshot.recentlyDeleted.map(\.subscription)
        let byID = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        for entry in snapshot.payments {
            let day = entry.transactionDay
            guard (day.year, day.month, day.day) <= (now.year, now.month, now.day) else { continue }
            if let due = entry.billingDay, (due.year, due.month, due.day) <= (now.year, now.month, now.day),
               byID[entry.subscriptionID]?.priceChanges?.isEmpty == false {
                years.insert(due.year)
                if due.year == selected {
                    bills[BillKey(id: entry.subscriptionID, day: due), default: []].append(entry)
                }
            }
            years.insert(day.year)
            guard day.year == selected else { continue }
            let card = byID[entry.subscriptionID]
            annual.record(entry)
            monthTotals[day.month, default: empty].record(entry)
            totals[entry.subscriptionID, default: empty].record(entry)
            names[entry.subscriptionID] = card?.name ?? entry.subscriptionName
            categories[card?.category ?? .other, default: empty].record(entry)
        }

        self.year = selected
        self.currency = currency
        hasEntries = !monthTotals.isEmpty
        let missing = annual.liveSources.filter { rates.quote(from: $0, to: currency) == nil }.sorted()
        self.missing = missing
        // A missing rate must not make a partial ranking look definitive.
        paid = annual.total(rates, kind: .paid)
        refunded = annual.total(rates, kind: .refund)
        net = missing.isEmpty ? annual.total(rates) : nil
        recordedMonths = Set(monthTotals.keys.map { $0 - 1 })
        months = (1...12).map { month -> Decimal? in
            guard let cash = monthTotals[month], cash.liveSources.isDisjoint(with: missing) else { return nil }
            return cash.total(rates)
        }
        if missing.isEmpty {
            largest = totals.compactMap { id, total -> SubscriptionTotal? in
                guard let amount = total.total(rates), amount > 0, let name = names[id] else { return nil }
                return SubscriptionTotal(id: id, name: name, amount: amount)
            }.max {
                $0.amount == $1.amount ? $0.id.uuidString > $1.id.uuidString : $0.amount < $1.amount
            }
            self.categories = categories.compactMap { category, total -> CategoryTotal? in
                guard let net = total.total(rates) else { return nil }
                return CategoryTotal(category: category, amount: net)
            }.sorted {
                $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount
            }
        } else {
            largest = nil
            self.categories = []
        }

        let reviews = Dictionary(snapshot.billingReviews.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var savings: [String: Decimal] = [:]
        var discounts: [Discount] = []
        for (key, entries) in bills {
            guard let card = byID[key.id], let due = key.day.date(in: calendar) else { continue }
            let price = card.price(on: due, calendar: calendar)
            let code = card.currencyCode
            // A switch to a different billing interval, a credit or a partial
            // payment isn't evidence of a full cycle at a promotional price.
            guard price > 0, price < card.amount,
                  entries.allSatisfy({ $0.kind == .paid && $0.currencyCode == code }),
                  entries.reduce(Decimal.zero, { $0 + $1.amount }) == price else { continue }
            var historical = card
            historical.status = .active
            historical.lifecycle?.renewalMode = .enabled
            historical.autoRenew = true
            guard historical.nextRenewal(on: due, calendar: calendar) == due else { continue }
            if let shift = card.customSchedule?.transition, shift.effectiveOn.isoString <= key.day.isoString {
                continue
            }
            if let review = reviews[key.identity],
               review.state != .pending || review.currencyCode != code || review.amount != price { continue }
            let saved = card.amount - price
            savings[code, default: 0] += saved
            discounts.append(Discount(id: key.identity, name: card.name, date: due, currency: code, amount: saved))
        }
        self.discounts = discounts.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        self.savings = rates.total(savings, in: currency)
        missingSavings = savings.keys.filter { rates.quote(from: $0, to: currency) == nil }.sorted()
        rateDate = annual.liveSources.isEmpty && savings.keys.allSatisfy({ $0 == currency }) ? nil : rates.date
        prices = Self.priceHistory(cards: cards, events: snapshot.lifecycleEvents, selected: selected,
                                   through: calendar.startOfDay(for: today), years: &years, calendar: calendar)
        self.years = years.sorted(by: >)
    }

    private struct BillKey: Hashable {
        let id: UUID
        let day: BillingDay
        var identity: String { id.uuidString + "-" + day.isoString }
    }

    private static func priceHistory(cards: [Subscription], events: [LedgerLifecycleEvent], selected: Int,
                                     through today: Date, years: inout Set<Int>, calendar: Calendar) -> [PriceMove] {
        var output: [PriceMove] = []
        for card in cards {
            var previous = card.amount
            for price in card.priceChanges ?? [] {
                defer { previous = price.amount }
                guard price.amount != previous, let day = price.effectiveOn.date(in: calendar), day <= today else { continue }
                years.insert(price.effectiveOn.year)
                if price.effectiveOn.year == selected {
                    output.append(PriceMove(id: BillKey(id: card.id, day: price.effectiveOn).identity,
                                            name: card.name, date: day, from: previous, to: price.amount,
                                            currency: card.currencyCode, newCurrency: card.currencyCode, edited: false))
                }
            }
        }

        // Direct plan edits predate scheduled prices. Only show recognized
        // snapshots. Display strings never participate in cash or savings.
        let timestamps = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for event in events where event.kind == .priceChanged && event.effectiveOn == nil {
            guard let old = basePrice(event.before), let new = basePrice(event.after), old != new,
                  let stamp = timestamps.date(from: event.recordedAt) ?? fractional.date(from: event.recordedAt) else { continue }
            let day = calendar.startOfDay(for: stamp)
            guard day <= today else { continue }
            let year = calendar.component(.year, from: day)
            years.insert(year)
            if year == selected {
                output.append(PriceMove(id: event.id.uuidString, name: event.subscriptionName, date: day,
                                        from: old.1, to: new.1, currency: old.0, newCurrency: new.0, edited: true))
            }
        }
        return output.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    private static func basePrice(_ raw: String?) -> (String, Decimal)? {
        guard let fields = raw?.components(separatedBy: " · "), fields.count >= 7,
              BillingDay(isoString: fields[4]) != nil else { return nil }
        let tokens = fields[5].components(separatedBy: " ")
        guard tokens.count == 2, LedgerValidation.currencyCodes.contains(tokens[0]),
              let value = Decimal(string: tokens[1], locale: Locale(identifier: "en_US_POSIX")),
              value >= 0, NSDecimalNumber(decimal: value).stringValue == tokens[1] else { return nil }
        return (tokens[0], value)
    }
}
