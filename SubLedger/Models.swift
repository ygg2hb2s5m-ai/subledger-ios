import Foundation

enum SubscriptionCategory: String, Codable, CaseIterable, Identifiable {
    case entertainment, productivity, storage, education, health, utilities, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .entertainment: return "影音娱乐"
        case .productivity: return "效率办公"
        case .storage: return "云存储"
        case .education: return "学习教育"
        case .health: return "健康运动"
        case .utilities: return "生活服务"
        case .other: return "其他"
        }
    }

    var symbol: String {
        switch self {
        case .entertainment: return "play.rectangle.fill"
        case .productivity: return "briefcase.fill"
        case .storage: return "icloud.fill"
        case .education: return "book.fill"
        case .health: return "heart.fill"
        case .utilities: return "bolt.fill"
        case .other: return "square.grid.2x2.fill"
        }
    }
}

enum BillingCycle: String, Codable, CaseIterable, Identifiable {
    case weekly, biweekly, monthly, quarterly, semiannual, yearly, once

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weekly: return "每周"
        case .biweekly: return "每两周"
        case .monthly: return "每月"
        case .quarterly: return "每季度"
        case .semiannual: return "每半年"
        case .yearly: return "每年"
        case .once: return "仅一次"
        }
    }

    fileprivate var daysBetweenCharges: Int? {
        switch self {
        case .weekly: return 7
        case .biweekly: return 14
        case .monthly, .quarterly, .semiannual, .yearly, .once: return nil
        }
    }

    fileprivate var monthsBetweenCharges: Int? {
        switch self {
        case .monthly: return 1
        case .quarterly: return 3
        case .semiannual: return 6
        case .yearly: return 12
        case .weekly, .biweekly, .once: return nil
        }
    }

    fileprivate var chargesPerYear: Decimal {
        switch self {
        case .weekly: return 52
        case .biweekly: return 26
        case .monthly: return 12
        case .quarterly: return 4
        case .semiannual: return 2
        case .yearly: return 1
        case .once: return 0
        }
    }
}

enum SubscriptionStatus: String, Codable, CaseIterable, Identifiable {
    case active, paused, cancelled, completed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active: return "订阅中"
        case .paused: return "已暂停"
        case .cancelled: return "已取消"
        case .completed: return "已完成"
        }
    }
}

enum LedgerCalendar {
    static var current: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }
}

// Billing dates are local calendar days and retain the same day when exported or moved across time zones.
private struct BillingDay: Codable, Equatable {
    let year: Int
    let month: Int
    let day: Int

    init(_ date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        year = components.era == 1 ? components.year ?? 0 : 0
        month = components.month ?? 0
        day = components.day ?? 0
    }

    func date(in calendar: Calendar) -> Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              BillingDay(noon, calendar: calendar) == self else { return nil }
        return calendar.startOfDay(for: noon)
    }

    var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

struct Subscription: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var amount: Decimal
    var currencyCode: String
    var category: SubscriptionCategory
    var cycle: BillingCycle
    var status: SubscriptionStatus
    var reminderDays: Int?
    var managementURL: String
    var notes: String
    var archived: Bool?

    private var renewal: BillingDay
    private var trialEnd: BillingDay?

    var isArchived: Bool {
        get { archived == true }
        set { archived = newValue ? true : nil }
    }

    var renewalDate: Date {
        get { renewal.date(in: LedgerCalendar.current) ?? .distantPast }
        set { renewal = BillingDay(newValue, calendar: LedgerCalendar.current) }
    }

    var trialEndDate: Date? {
        get { trialEnding(in: LedgerCalendar.current) }
        set { trialEnd = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }

    fileprivate func trialEnding(in calendar: Calendar) -> Date? {
        trialEnd?.date(in: calendar)
    }

    var hasValidDates: Bool {
        var calendar = LedgerCalendar.current
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        guard renewal.date(in: calendar) != nil else { return false }
        return trialEnd.map { $0.date(in: calendar) != nil } ?? true
    }

    var renewalDateText: String { renewal.isoString }
    var trialEndDateText: String? { trialEnd?.isoString }

    private enum CodingKeys: String, CodingKey {
        case id, name, amount, currencyCode, category, cycle, status, reminderDays, managementURL, notes, archived
        case renewal = "renewalDate"
        case trialEnd = "trialEndDate"
    }

    init(
        id: UUID = UUID(), name: String, amount: Decimal, currencyCode: String = "CNY",
        category: SubscriptionCategory = .other, cycle: BillingCycle = .monthly,
        renewalDate: Date = Date(), status: SubscriptionStatus = .active, reminderDays: Int? = 3,
        trialEndDate: Date? = nil, managementURL: String = "", notes: String = "", archived: Bool? = nil,
        calendar: Calendar = LedgerCalendar.current
    ) {
        self.id = id
        self.name = name
        self.amount = amount
        self.currencyCode = currencyCode
        self.category = category
        self.cycle = cycle
        self.status = status
        self.reminderDays = reminderDays
        self.managementURL = managementURL
        self.notes = notes
        self.archived = archived == true ? true : nil
        renewal = BillingDay(renewalDate, calendar: calendar)
        trialEnd = trialEndDate.map { BillingDay($0, calendar: calendar) }
    }

    func isOverdue(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Bool {
        guard status == .active, cycle == .once, let anchor = renewal.date(in: calendar) else { return false }
        return anchor < calendar.startOfDay(for: date)
    }

    func nextRenewal(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Date? {
        guard status == .active, let anchor = renewal.date(in: calendar) else { return nil }
        let day = calendar.startOfDay(for: date)
        if cycle == .once || day <= anchor { return anchor }

        if let interval = cycle.daysBetweenCharges {
            guard let elapsedDays = calendar.dateComponents([.day], from: anchor, to: day).day else { return nil }
            let fullIntervals = elapsedDays / interval
            guard let candidate = calendar.date(byAdding: .day, value: fullIntervals * interval, to: anchor) else { return nil }
            let candidateDay = calendar.startOfDay(for: candidate)
            if candidateDay >= day { return candidateDay }
            return calendar.date(byAdding: .day, value: (fullIntervals + 1) * interval, to: anchor).map {
                calendar.startOfDay(for: $0)
            }
        }

        guard let interval = cycle.monthsBetweenCharges else { return nil }
        let requested = BillingDay(day, calendar: calendar)
        let elapsedMonths = (requested.year - renewal.year) * 12 + requested.month - renewal.month
        let currentChargeOffset = (elapsedMonths / interval) * interval
        if let candidate = monthlyCharge(offset: currentChargeOffset, calendar: calendar), candidate >= day {
            return candidate
        }
        return monthlyCharge(offset: currentChargeOffset + interval, calendar: calendar)
    }

    func renewalDates(from start: Date, through end: Date, calendar: Calendar = LedgerCalendar.current) -> [Date] {
        let firstDay = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        guard firstDay <= lastDay, var charge = nextRenewal(on: firstDay, calendar: calendar),
              charge >= firstDay else { return [] }

        var dates: [Date] = []
        while charge <= lastDay {
            dates.append(charge)
            guard cycle != .once,
                  let followingDay = calendar.date(byAdding: .day, value: 1, to: charge),
                  let next = nextRenewal(on: followingDay, calendar: calendar), next > charge else { break }
            charge = next
        }
        return dates
    }

    private func monthlyCharge(offset: Int, calendar: Calendar) -> Date? {
        let monthIndex = (renewal.year - 1) * 12 + renewal.month - 1 + offset
        let year = monthIndex / 12 + 1
        let month = monthIndex % 12 + 1
        guard (1...9999).contains(year),
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)),
              let days = calendar.range(of: .day, in: .month, for: first),
              let charge = calendar.date(from: DateComponents(year: year, month: month, day: min(renewal.day, days.count), hour: 12)) else { return nil }
        return calendar.startOfDay(for: charge)
    }
}

struct LedgerSnapshot: Codable, Equatable {
    let version: Int
    var subscriptions: [Subscription]
    var budgets: [String: Decimal]

    init(subscriptions: [Subscription] = [], budgets: [String: Decimal] = [:]) {
        version = 1
        self.subscriptions = subscriptions
        self.budgets = budgets
    }

    mutating func moveCard(_ id: UUID, to target: UUID) {
        guard id != target,
              let sourceIndex = subscriptions.firstIndex(where: { $0.id == id }),
              let targetIndex = subscriptions.firstIndex(where: { $0.id == target }) else { return }
        let moved = subscriptions[sourceIndex]
        guard subscriptions[targetIndex].isArchived == moved.isArchived else { return }

        let range = min(sourceIndex, targetIndex)...max(sourceIndex, targetIndex)
        var positions = range.filter { subscriptions[$0].isArchived == moved.isArchived }
        if sourceIndex > targetIndex { positions.reverse() }
        for (position, next) in zip(positions, positions.dropFirst()) {
            subscriptions[position] = subscriptions[next]
        }
        subscriptions[targetIndex] = moved
    }
}

struct UpcomingRenewal: Identifiable {
    var id: String { "\(subscription.id.uuidString)-\(date.timeIntervalSinceReferenceDate)" }
    let subscription: Subscription
    let date: Date
    let isOverdue: Bool
}

struct CurrencyTotals: Identifiable {
    var id: String { currencyCode }
    let currencyCode: String
    let monthly: Decimal
    let yearly: Decimal
    let budget: Decimal?
}

struct LedgerCalendarEvent: Identifiable {
    enum Kind: String {
        case charge, trialEnd

        fileprivate var forecastTitle: String {
            switch self {
            case .charge: return "预计扣费"
            case .trialEnd: return "试用结束"
            }
        }
    }

    let id: String
    let subscription: Subscription
    let date: Date
    let kind: Kind
    fileprivate let day: String

    fileprivate init(subscription: Subscription, date: Date, kind: Kind, calendar: Calendar) {
        day = BillingDay(date, calendar: calendar).isoString
        id = "\(subscription.id.uuidString)-\(kind.rawValue)-\(day)"
        self.subscription = subscription
        self.date = date
        self.kind = kind
    }
}

struct LedgerMonth {
    let interval: DateInterval
    let events: [LedgerCalendarEvent]
    let totals: [String: Decimal]
}

enum LedgerAnalytics {
    static func upcoming(
        _ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> [UpcomingRenewal] {
        let today = calendar.startOfDay(for: date)
        return snapshot.subscriptions.compactMap { subscription in
            guard let next = subscription.nextRenewal(on: today, calendar: calendar) else { return nil }
            return UpcomingRenewal(subscription: subscription, date: next, isOverdue: next < today)
        }.sorted(by: sortsBefore)
    }

    static func renewals(
        _ snapshot: LedgerSnapshot, from start: Date, through end: Date, calendar: Calendar = LedgerCalendar.current
    ) -> [UpcomingRenewal] {
        snapshot.subscriptions.flatMap { subscription in
            subscription.renewalDates(from: start, through: end, calendar: calendar).map { date in
                UpcomingRenewal(subscription: subscription, date: date, isOverdue: false)
            }
        }.sorted(by: sortsBefore)
    }

    static func expenses(for charges: [UpcomingRenewal]) -> [String: Decimal] {
        charges.reduce(into: [:]) { totals, renewal in
            totals[renewal.subscription.currencyCode, default: 0] += renewal.subscription.amount
        }
    }

    static func scheduledEvents(
        _ snapshot: LedgerSnapshot, from start: Date, through end: Date, calendar: Calendar = LedgerCalendar.current
    ) -> [LedgerCalendarEvent] {
        let firstDay = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        guard firstDay <= lastDay else { return [] }

        var events: [LedgerCalendarEvent] = []
        for subscription in snapshot.subscriptions where subscription.status == .active {
            let dates = subscription.renewalDates(from: firstDay, through: lastDay, calendar: calendar)
            events.append(contentsOf: dates.map {
                LedgerCalendarEvent(subscription: subscription, date: $0, kind: .charge, calendar: calendar)
            })
            if let trial = subscription.trialEnding(in: calendar), (firstDay...lastDay).contains(trial) {
                events.append(LedgerCalendarEvent(subscription: subscription, date: trial, kind: .trialEnd, calendar: calendar))
            }
        }
        return events.sorted { left, right in
            if left.date != right.date { return left.date < right.date }
            if left.kind != right.kind { return left.kind == .trialEnd }
            let names = left.subscription.name.localizedStandardCompare(right.subscription.name)
            if names != .orderedSame { return names == .orderedAscending }
            return left.id < right.id
        }
    }

    static func month(
        _ snapshot: LedgerSnapshot, containing date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> LedgerMonth? {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
        let events = scheduledEvents(snapshot, from: interval.start, through: interval.end.addingTimeInterval(-1), calendar: calendar)
        var totals: [String: Decimal] = [:]
        for event in events where event.kind == .charge {
            totals[event.subscription.currencyCode, default: 0] += event.subscription.amount
        }
        return LedgerMonth(interval: interval, events: events, totals: totals)
    }

    static func forecastICalendar(
        _ snapshot: LedgerSnapshot, startingOn date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> Data {
        let lineBreak = "\r\n"
        var output = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//SubLedger//90 Day Forecast//ZH-CN", "CALSCALE:GREGORIAN"]
            .joined(separator: lineBreak) + lineBreak
        let stamp = BillingDay(date, calendar: calendar).isoString.replacingOccurrences(of: "-", with: "") + "T000000Z"
        for event in forecastEvents(snapshot, startingOn: date, calendar: calendar) {
            let day = event.day.replacingOccurrences(of: "-", with: "")
            let uid = "\(event.subscription.id.uuidString.lowercased())-\(event.kind.rawValue)-\(day)@subledger.local"
            let summary = iCalendarText("\(event.kind.forecastTitle) · \(event.subscription.name)")
            let lines = ["BEGIN:VEVENT", "UID:\(uid)", "DTSTAMP:\(stamp)", "DTSTART;VALUE=DATE:\(day)",
                         "SUMMARY:\(summary)", "TRANSP:TRANSPARENT", "END:VEVENT"]
            output += lines.map(foldICalendarLine).joined(separator: lineBreak) + lineBreak
        }
        output += "END:VCALENDAR" + lineBreak
        return Data(output.utf8)
    }

    static func forecastCSV(
        _ snapshot: LedgerSnapshot, startingOn date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> Data {
        var output = "\u{FEFF}" + csvLine(["日期", "类型", "名称", "币种", "金额"])
        for event in forecastEvents(snapshot, startingOn: date, calendar: calendar) {
            let subscription = event.subscription
            let isCharge = event.kind == .charge
            let currency = isCharge ? subscription.currencyCode : ""
            let amount = isCharge ? NSDecimalNumber(decimal: subscription.amount).stringValue : ""
            output += csvLine([event.day, event.kind.forecastTitle, subscription.name, currency, amount])
        }
        return Data(output.utf8)
    }

    private static func csvLine(_ fields: [String]) -> String {
        fields.map(LedgerFormatting.csvCell).joined(separator: ",") + "\r\n"
    }

    private static func forecastEvents(
        _ snapshot: LedgerSnapshot, startingOn date: Date, calendar: Calendar
    ) -> [LedgerCalendarEvent] {
        let start = calendar.startOfDay(for: date)
        let year = BillingDay(start, calendar: calendar).year
        guard (1...9999).contains(year),
              let end = calendar.date(byAdding: .day, value: 89, to: start),
              let lastSupportedDay = calendar.date(from: DateComponents(year: 9999, month: 12, day: 31, hour: 12)) else { return [] }
        return scheduledEvents(snapshot, from: start, through: min(end, lastSupportedDay), calendar: calendar)
            .sorted { left, right in
                if left.day != right.day { return left.day < right.day }
                if left.kind != right.kind { return left.kind == .trialEnd }
                return left.id < right.id
            }
    }

    private static func iCalendarText(_ value: String) -> String {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var escaped = ""
        for scalar in normalized.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case ";": escaped += "\\;"
            case ",": escaped += "\\,"
            case "\n": escaped += "\\n"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F { escaped += " " }
                else { escaped.unicodeScalars.append(scalar) }
            }
        }
        return escaped
    }

    private static func foldICalendarLine(_ line: String) -> String {
        var folded = ""
        var length = 0
        for scalar in line.unicodeScalars {
            let width = String(scalar).utf8.count
            if length + width > 75 {
                folded += "\r\n "
                length = 1
            }
            folded.unicodeScalars.append(scalar)
            length += width
        }
        return folded
    }

    static func totals(_ snapshot: LedgerSnapshot) -> [CurrencyTotals] {
        var yearly: [String: Decimal] = [:]
        for subscription in snapshot.subscriptions where subscription.status == .active {
            yearly[subscription.currencyCode, default: 0] += subscription.amount * subscription.cycle.chargesPerYear
        }
        let currencies = Set(yearly.keys).union(snapshot.budgets.keys).sorted()
        return currencies.map { code in
            let annual = yearly[code, default: 0]
            return CurrencyTotals(currencyCode: code, monthly: annual / 12, yearly: annual, budget: snapshot.budgets[code])
        }
    }

    private static func sortsBefore(_ left: UpcomingRenewal, _ right: UpcomingRenewal) -> Bool {
        if left.date != right.date { return left.date < right.date }
        let names = left.subscription.name.localizedStandardCompare(right.subscription.name)
        if names != .orderedSame { return names == .orderedAscending }
        return left.id < right.id
    }
}

enum LedgerFormatting {
    static func csvCell(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
        let startsWithFormula = trimmed.unicodeScalars.first.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false
        let startsWithControl = value.unicodeScalars.first.map { "\t\r\n".unicodeScalars.contains($0) } ?? false
        let safe = (startsWithFormula || startsWithControl ? "'" : "") + value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func amount(_ value: Decimal, currencyCode: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.maximumFractionDigits = 4
        let number = NSDecimalNumber(decimal: value)
        return formatter.string(from: number) ?? "\(currencyCode) \(number.stringValue)"
    }
}
