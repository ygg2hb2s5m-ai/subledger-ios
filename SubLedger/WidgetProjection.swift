import Foundation

extension OrbitDigest {
    static func project(_ ledger: LedgerSnapshot, now: Date, rates: LedgerExchangeRates,
                        currency: String, calendar: Calendar, locale: Locale) -> OrbitDigest? {
        let first = calendar.startOfDay(for: now)
        guard let expires = calendar.date(byAdding: .day, value: 30, to: first),
              let end = calendar.date(byAdding: .day, value: 90, to: first) else { return nil }
        let events = LedgerAnalytics.scheduledEvents(ledger, from: first, through: end, calendar: calendar)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        let bills: [(Date, Bill)] = LedgerAnalytics.outstandingEvents(ledger, events: events, today: first, calendar: calendar)
            .compactMap { item in
                guard let balance = item.balance else { return nil }
                let bill = Bill(name: item.event.subscription.name,
                                amount: LedgerFormatting.amount(balance.amount, currencyCode: balance.currencyCode, locale: locale),
                                when: formatter.string(from: item.event.date))
                return (item.event.date, bill)
            }
        func money(_ value: Decimal) -> String {
            LedgerFormatting.amount(value, currencyCode: currency, locale: locale)
        }
        let budget = ledger.budgets.isEmpty ? nil : rates.total(ledger.budgets, in: currency)
        var pages = [Page]()
        var monthEnd = Date.distantPast
        var total: Decimal?
        var title = ""
        var nextBill = bills[...]
        formatter.setLocalizedDateFormatFromTemplate("yMMM")
        for offset in 0..<30 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { break }
            let day = calendar.startOfDay(for: date)
            if day >= monthEnd {
                guard let month = LedgerAnalytics.month(ledger, containing: day, calendar: calendar) else { break }
                monthEnd = month.interval.end
                let outlook = LedgerMonthlyOutlook(month: month, snapshot: ledger, on: first, calendar: calendar)
                total = outlook.expectedNet(in: currency, rates: rates)
                title = formatter.string(from: day) + " · " + currency
            }
            while let row = nextBill.first, row.0 < day { nextBill = nextBill.dropFirst() }
            let available = budget.flatMap { limit in total.map { money(limit - $0) } }
            let preview = nextBill.prefix(5).map { $0.1 }
            pages.append(Page(day: day, month: title, forecast: total.map(money) ?? "—", available: available, bills: preview))
        }
        guard !pages.isEmpty else { return nil }
        return OrbitDigest(zone: calendar.timeZone.identifier, expires: expires, pages: pages,
                           next: featureText("Upcoming", "近期扣费"), balance: featureText("Budget left", "预算余额"),
                           empty: featureText("No upcoming payments", "近期无待付款"),
                           rtl: LedgerLocalization.current.language.isRightToLeft)
    }
}
