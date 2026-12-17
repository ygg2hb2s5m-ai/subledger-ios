import Foundation

/// A rule starts no earlier than the subscription's local charge day.
/// A transition is exclusive of the old rule and anchors the new rule.
struct LedgerCustomSchedule: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case standard, dayInterval, monthInterval, selectedMonths, dates
    }

    struct Transition: Codable, Equatable {
        let effectiveOn: BillingDay
        let cycle: BillingCycle
    }

    static let dayRange = 1...3650
    static let monthRange = 1...120
    static let dateLimit = 96

    let kind: Kind
    var interval: Int?
    var months: [Int]?
    var dates: [BillingDay]?
    var transition: Transition?

    var overridesBaseCycle: Bool { kind != .standard }

    func valid(for cycle: BillingCycle, anchor: BillingDay) -> Bool {
        guard cycle != .once else { return false }
        if let shift = transition {
            guard shift.cycle != .once, shift.effectiveOn.isValid,
                  shift.effectiveOn.isAfter(anchor) else { return false }
        }
        switch kind {
        case .standard:
            return interval == nil && dates == nil && months == nil && transition != nil
        case .dayInterval, .monthInterval:
            let allowed = kind == .dayInterval ? Self.dayRange : Self.monthRange
            return allowed.contains(interval ?? 0) && dates == nil && months == nil
        case .selectedMonths:
            guard let values = months, (1...12).contains(values.count),
                  interval == nil, dates == nil else { return false }
            var previous = 0
            for month in values {
                guard (1...12).contains(month), month > previous else { return false }
                previous = month
            }
            return true
        case .dates:
            guard let values = dates, (1...Self.dateLimit).contains(values.count),
                  interval == nil, months == nil else { return false }
            var previous: BillingDay?
            for value in values {
                guard value.isValid, !anchor.isAfter(value),
                      previous.map({ value.isAfter($0) }) ?? true,
                      transition.map({ $0.effectiveOn.isAfter(value) }) ?? true else { return false }
                previous = value
            }
            return true
        }
    }

    /// Query directly for the next occurrence without enumerating earlier
    /// years. A paused or trial plan can therefore skip across a switch.
    func nextCharge(on date: Date, anchor: BillingDay, first: Date,
                    cycle: BillingCycle, calendar: Calendar) -> Date? {
        let day = max(date, first)
        let cutoff = transition?.effectiveOn.date(in: calendar)
        if let shift = transition {
            guard let cutoff = cutoff, cutoff > first else { return nil }
            if day >= cutoff {
                return Self.recurring(on: day, anchor: shift.effectiveOn, first: cutoff,
                                      days: shift.cycle.daysBetweenCharges,
                                      months: shift.cycle.monthsBetweenCharges, calendar: calendar)
            }
        }
        let next: Date?
        switch kind {
        case .standard:
            next = Self.recurring(on: day, anchor: anchor, first: first,
                                  days: cycle.daysBetweenCharges, months: cycle.monthsBetweenCharges, calendar: calendar)
        case .dayInterval, .monthInterval:
            next = Self.recurring(on: day, anchor: anchor, first: first,
                                  days: kind == .dayInterval ? interval : nil,
                                  months: kind == .monthInterval ? interval : nil, calendar: calendar)
        case .selectedMonths:
            let request = BillingDay(day, calendar: calendar)
            let monthIndex = request.year * 12 + request.month - 1
            // Include the same month next year if this year's date has passed.
            next = (0...12).lazy.compactMap { offset -> Date? in
                let index = monthIndex + offset
                guard months?.contains(index % 12 + 1) == true,
                      let candidate = Self.monthDate(index: index, day: anchor.day, calendar: calendar),
                      candidate >= day else { return nil }
                return candidate
            }.first
        case .dates:
            guard let dates = dates else { return nil }
            let request = BillingDay(day, calendar: calendar)
            var low = 0
            var high = dates.count
            while low < high {
                let mid = (low + high) / 2
                if request.isAfter(dates[mid]) { low = mid + 1 } else { high = mid }
            }
            // A local date can disappear when a region moves across the date line.
            next = dates.dropFirst(low).lazy.compactMap { $0.date(in: calendar) }.first
        }
        if let cutoff = cutoff, next.map({ cutoff <= $0 }) ?? true { return cutoff }
        return next
    }

    static func recurring(on day: Date, anchor: BillingDay, first: Date,
                          days: Int?, months: Int?, calendar: Calendar) -> Date? {
        if day <= first { return first }
        if let interval = days {
            guard dayRange.contains(interval),
                  let elapsed = LedgerCalendar.civilDays(from: first, to: day, calendar: calendar) else { return nil }
            let requested = ((elapsed + interval - 1) / interval) * interval
            guard let date = calendar.date(byAdding: .day, value: requested, to: first),
                  (1...9999).contains(calendar.component(.year, from: date)) else { return nil }
            return calendar.startOfDay(for: date)
        }
        guard let interval = months, monthRange.contains(interval) else { return nil }
        let requested = BillingDay(day, calendar: calendar)
        let startMonth = anchor.year * 12 + anchor.month - 1
        let elapsed = requested.year * 12 + requested.month - 1 - startMonth
        let index = startMonth + (elapsed / interval) * interval
        if let date = monthDate(index: index, day: anchor.day, calendar: calendar), date >= day { return date }
        return monthDate(index: index + interval, day: anchor.day, calendar: calendar)
    }

    private static func monthDate(index: Int, day: Int, calendar: Calendar) -> Date? {
        let year = index / 12
        let month = index % 12 + 1
        guard (1...9999).contains(year),
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)),
              let days = calendar.range(of: .day, in: .month, for: first),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: min(day, days.count), hour: 12))
        else { return nil }
        return calendar.startOfDay(for: date)
    }
}

private extension BillingDay {
    func isAfter(_ other: Self) -> Bool {
        (year, month, day) > (other.year, other.month, other.day)
    }
}

extension Subscription {
    /// Filtering by cadence must not match the inactive value left in the
    /// standard picker when a custom schedule is in force.
    func effectiveBillingCycle(on date: Date, calendar: Calendar = LedgerCalendar.current) -> BillingCycle? {
        guard let rule = customSchedule else { return cycle }
        if let shift = rule.transition,
           !shift.effectiveOn.isAfter(BillingDay(date, calendar: calendar)) {
            return shift.cycle
        }
        switch rule.kind {
        case .standard: return cycle
        case .dayInterval:
            guard let step = rule.interval else { return nil }
            return BillingCycle.allCases.first { $0.daysBetweenCharges == step }
        case .monthInterval:
            guard let step = rule.interval else { return nil }
            return BillingCycle.allCases.first { $0.monthsBetweenCharges == step }
        case .selectedMonths:
            guard let months = rule.months, let first = months.first, 12.isMultiple(of: months.count) else { return nil }
            let step = 12 / months.count
            guard months.enumerated().allSatisfy({ first + $0.offset * step == $0.element }) else { return nil }
            return BillingCycle.allCases.first { $0.monthsBetweenCharges == step }
        case .dates: return nil
        }
    }

    /// Compact display names for cards. A future switch remains visible until
    /// the new day is reached. The original rule stays in the backup.
    var billingCycleTitle: String {
        guard let rule = customSchedule else { return cycle.title }
        if let shift = rule.transition,
           !shift.effectiveOn.isAfter(BillingDay(Date(), calendar: LedgerCalendar.current)) {
            return shift.cycle.title
        }
        let title: String
        switch rule.kind {
        case .standard: title = cycle.title
        case .dayInterval, .monthInterval:
            let count = rule.interval ?? 1
            let daily = rule.kind == .dayInterval
            #if canImport(Darwin)
            let formatter = DateComponentsFormatter()
            formatter.calendar = LedgerCalendar.current
            formatter.allowedUnits = daily ? [.day] : [.month]
            formatter.unitsStyle = .short
            let parts = daily ? DateComponents(day: count) : DateComponents(month: count)
            title = formatter.string(from: parts) ?? "P\(count)" + (daily ? "D" : "M")
            #else
            title = "P\(count)" + (daily ? "D" : "M")
            #endif
        case .selectedMonths:
            let months = rule.months ?? []
            let symbols = LedgerCalendar.current.shortMonthSymbols
            if months.count == 12 { title = BillingCycle.monthly.title }
            else if months.count <= 3 {
                title = months.compactMap { (1...12).contains($0) ? symbols[$0 - 1] : nil }.joined(separator: " / ")
            } else {
                title = LedgerLocalization.format("%lld 笔计划扣费", months.count) + " / " + BillingCycle.yearly.title
            }
        case .dates:
            title = LedgerLocalization.format("%lld 笔计划扣费", rule.dates?.count ?? 0)
        }
        return title + (rule.transition.map { " → " + $0.cycle.title } ?? "")
    }

    /// Descriptions used in CSV exports and lifecycle history retain all
    /// effective dates and do not depend on the language when exporting.
    var scheduleDescription: String {
        guard let rule = customSchedule else { return cycle.titleKey }
        let detail: String
        switch rule.kind {
        case .standard: detail = cycle.titleKey
        case .dayInterval: detail = "P\(rule.interval ?? 0)D"
        case .monthInterval: detail = "P\(rule.interval ?? 0)M"
        case .selectedMonths: detail = "BYMONTH=" + (rule.months ?? []).map(String.init).joined(separator: ",")
        case .dates: detail = "RDATE=" + (rule.dates ?? []).map(\.isoString).joined(separator: ",")
        }
        return detail + (rule.transition.map { " → " + $0.effectiveOn.isoString + " " + $0.cycle.rawValue } ?? "")
    }
}
