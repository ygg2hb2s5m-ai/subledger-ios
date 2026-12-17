import Foundation

/// The month grid and timeline derive every visible occurrence from the same snapshot.
enum CalendarActivity {
    struct Budget {
        let forecast: Decimal
        let limit: Decimal

        var ratio: Double {
            NSDecimalNumber(decimal: min(1, max(0, forecast / limit))).doubleValue
        }
    }

    static func budget(totals: [String: Decimal], budgets: [String: Decimal], rates: LedgerExchangeRates,
                       currency: String) -> Budget? {
        guard let limit = rates.total(budgets, in: currency), limit > 0,
              let planned = rates.total(totals, in: currency) else { return nil }
        return Budget(forecast: planned, limit: limit)
    }

    static func days(in month: LedgerMonth?, snapshot: LedgerSnapshot, today: Date, calendar: Calendar,
                     selectedCurrency: String? = nil, selectedKind: CalendarItemFilter? = nil) -> [Date: CalendarDayActivity] {
        guard let month = month else { return [:] }
        var result: [Date: CalendarDayActivity] = [:]
        // Match either the plan or the quote on this exact occurrence. A
        // review must not leak to other installments or a same-day trial.
        var matchingBills: [UUID: Set<String>] = [:]
        if let currency = selectedCurrency, selectedKind == nil || selectedKind == .charge {
            for review in snapshot.billingReviews where review.currencyCode == currency {
                matchingBills[review.subscriptionID, default: []].insert(review.dateText)
            }
        }
        for event in month.events where selectedKind == nil || selectedKind?.scheduledKind == event.kind {
            if let currency = selectedCurrency, currency != event.subscription.currencyCode {
                guard event.kind == .charge, let dates = matchingBills[event.subscription.id],
                      dates.contains(BillingDay(event.date, calendar: calendar).isoString) else { continue }
            }
            result[calendar.startOfDay(for: event.date), default: CalendarDayActivity()].events.append(event)
        }
        // Link a paid icon to the exact bill, even if the card was charged in
        // a different month or currency. A standalone transaction is not proof
        // that an unrelated charge on its transaction day has been settled.
        if (selectedKind == nil || selectedKind == .charge) && !result.isEmpty
            && (!snapshot.billingReviews.isEmpty || snapshot.payments.contains(where: { $0.billingDay != nil })) {
            let bills = LedgerAnalytics.expectedBills(snapshot, from: month.interval.start,
                through: month.interval.end.addingTimeInterval(-1), asOf: today, calendar: calendar)
            for bill in bills where !bill.isExcludedFromForecast {
                if let code = selectedCurrency, code != bill.currencyCode && code != bill.subscription.currencyCode {
                    continue
                }
                result[calendar.startOfDay(for: bill.date)]?.bills[bill.subscription.id] = bill.summary
            }
        }
        if selectedKind == nil || selectedKind == .payment {
            for payment in snapshot.payments where selectedCurrency == nil || payment.currencyCode == selectedCurrency {
                guard let date = payment.transactionDate(in: calendar),
                      date >= month.interval.start, date < month.interval.end else { continue }
                result[calendar.startOfDay(for: date), default: CalendarDayActivity()].payments.append(payment)
            }
        }
        return result
    }
}

enum CalendarItemFilter: CaseIterable {
    case charge, trialEnd, payment

    var scheduledKind: LedgerCalendarEvent.Kind? {
        switch self {
        case .charge: return .charge
        case .trialEnd: return .trialEnd
        case .payment: return nil
        }
    }

    var title: String {
        switch self {
        case .charge: return LedgerLocalization.text("计划扣费")
        case .trialEnd: return LedgerLocalization.text("试用结束")
        case .payment: return LedgerLocalization.text("支付记录")
        }
    }
}

struct CalendarDayActivity {
    var events: [LedgerCalendarEvent] = []
    var payments: [LedgerPayment] = []
    var bills: [UUID: LedgerBillingSummary] = [:]

    var firstCharge: LedgerCalendarEvent? { events.first { $0.kind == .charge } }

    enum Badge { case none, paid, partial }

    var badge: Badge {
        var hasPayment = false
        var open = false
        var adjusted = false
        for event in events where event.kind == .charge {
            switch bills[event.subscription.id]?.state {
            case .paid?: hasPayment = true
            case .partiallyPaid?: return .partial
            case .notDue?, .unconfirmed?, .failed?, .retrying?, nil: open = true
            default: adjusted = true
            }
        }
        // Refunds and disputes need their own labels in the day detail.
        // A mixed day can only be marked paid when every visible bill was paid.
        guard hasPayment, !adjusted else { return .none }
        return open ? .partial : .paid
    }
}
