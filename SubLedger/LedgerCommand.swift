import Foundation

/// Requests stay in memory. No write is performed by a voice shortcut.
struct LedgerCommand: Identifiable {
    enum Kind: String, CaseIterable, Identifiable {
        case upcoming, month, add, payment
        var id: String { rawValue }
        var title: String {
            switch self {
            case .upcoming: return featureText("Upcoming charges", "近期扣费")
            case .month: return featureText("Monthly spending", "本月支出")
            case .add: return featureText("Add a subscription", "添加订阅")
            case .payment: return featureText("Log a payment", "记录付款")
            }
        }
        var icon: String {
            switch self {
            case .upcoming: return "calendar"
            case .month: return "chart.bar"
            case .add: return "plus.circle"
            case .payment: return "checkmark.circle"
            }
        }
        var activity: String { "io.github.ygg2hb2s5m-ai.subledger." + rawValue }
    }

    let id = UUID()
    let kind: Kind
    let name: String
    let amount: Decimal?

    init(_ kind: Kind, service: String = "", amount: Double? = nil) {
        self.kind = kind
        self.name = service.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = amount, value.isFinite, value > 0, value <= 999_999_999 {
            self.amount = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
        } else {
            self.amount = nil
        }
    }

    func uniqueMatch(in snapshot: LedgerSnapshot) -> Subscription? {
        guard !name.isEmpty else { return nil }
        let hits = snapshot.subscriptions.filter {
            !$0.isArchived && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Use the same outstanding balances and settled exchange rates as the app.
    func answer(in snapshot: LedgerSnapshot, rates: LedgerExchangeRates, currency: String,
                now: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> String? {
        func money(_ amount: Decimal?) -> String {
            guard let value = amount else { return featureText("Rate unavailable", "暂无可用汇率") }
            return LedgerFormatting.amount(value, currencyCode: currency) + " " + currency
        }
        switch kind {
        case .upcoming:
            let week = LedgerAnalytics.renewalWeek(snapshot, on: now, calendar: calendar)
            let charges = week.days.flatMap(\.items).filter { $0.balance != nil }
            guard !charges.isEmpty else {
                return featureText("No outstanding charges in the next seven days.", "未来七天没有待付账单。")
            }
            var lines = [LedgerLocalization.text("未来 7 天") + " · " + money(rates.total(week.totals, in: currency))]
            for item in charges.prefix(3) {
                guard let balance = item.balance else { continue }
                let amount = LedgerFormatting.amount(balance.amount, currencyCode: balance.currencyCode)
                lines.append([LedgerLocalization.date(item.event.date), item.event.subscription.name,
                              amount + " " + balance.currencyCode].joined(separator: " · "))
            }
            if charges.count > 3 { lines.append(featureText("Open the calendar for all charges.", "打开日历查看全部扣费。")) }
            return lines.joined(separator: "\n")
        case .month:
            guard let report = LedgerAnalytics.financeOverview(snapshot, on: now, calendar: calendar) else { return nil }
            let totals = LedgerCombinedOverview(report: report, snapshot: snapshot, on: now, calendar: calendar,
                                                rates: rates, currency: currency)
            let net = report.currentMonthActual.isEmpty ? LedgerLocalization.text("暂无记录") : money(totals.paid)
            return [("预计净支出", money(totals.forecast)), ("净支出", net), ("尚待支付", money(totals.remaining))]
                .map { LedgerLocalization.text($0.0) + " · " + $0.1 }.joined(separator: "\n")
        case .add, .payment:
            return nil
        }
    }
}
