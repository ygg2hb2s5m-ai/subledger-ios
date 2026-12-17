import Foundation

// Store local clock minutes, independent of the day or time zone in which
// the person picked them. Preserve the original 9 AM default for older ledgers.
struct LedgerReminderClock {
    static let preferenceKey = "renewalReminderMinutes"
    static let defaultMinutes = 9 * 60
    let minutes: Int

    init(minutes: Int?) {
        self.minutes = minutes.flatMap { (0..<1440).contains($0) ? $0 : nil } ?? Self.defaultMinutes
    }

    static var preferred: Self {
        Self(minutes: UserDefaults.standard.object(forKey: preferenceKey) as? Int)
    }

    static func canDefer(_ subscription: Subscription) -> Bool {
        subscription.status == .active && subscription.reminderDays != nil && !subscription.isTrackingPaused
    }

    // Resolve an action against today's ledger, even on a cold launch from
    // an old banner. Recheck just its subscription and original event day.
    static func isCurrent(_ key: String, in snapshot: LedgerSnapshot, snoozing: Bool,
                          allowOvernight: Bool = false, now: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Bool {
        currentEvent(key, in: snapshot, snoozing: snoozing, allowOvernight: allowOvernight,
                     now: now, calendar: calendar) != nil
    }

    static func currentEvent(_ key: String, in snapshot: LedgerSnapshot, snoozing: Bool,
                             allowOvernight: Bool = false, now: Date = Date(), calendar: Calendar = LedgerCalendar.current,
                             clock: LedgerReminderClock = .preferred) -> LedgerReminderEvent? {
        let parts = key.split(separator: ".")
        let earliest = allowOvernight ? now.addingTimeInterval(-3600) : now
        guard parts.count >= 3, let id = UUID(uuidString: String(parts[0])),
              let day = BillingDay(isoString: String(parts[1]))?.date(in: calendar),
              day >= calendar.startOfDay(for: earliest),
              let plan = snapshot.subscriptions.first(where: { $0.id == id }),
              !snoozing || canDefer(plan) else { return nil }
        // Late-entered retries use their creation time to choose the lead.
        // Revalidation at delivery must reproduce the planner's decision.
        let scoped = LedgerSnapshot(subscriptions: [plan], payments: snapshot.payments.filter { $0.subscriptionID == id },
                                    billingReviews: snapshot.billingReviews.filter { $0.subscriptionID == id },
                                    lifecycleEvents: snapshot.lifecycleEvents.filter { $0.subscriptionID == id && $0.kind == .reviewed })
        return LedgerAnalytics.reminderEvents(scoped, from: day, through: day, asOf: now, calendar: calendar, clock: clock)
            .first { $0.id == key }
    }

    func date(for event: Date, lead: Int, calendar: Calendar) -> Date? {
        guard lead >= 0, let day = calendar.date(byAdding: .day, value: -lead, to: event) else { return nil }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day,
                             matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }
}

enum SubscriptionCategory: String, Codable, CaseIterable, Identifiable {
    case entertainment, productivity, storage, education, health, utilities, other

    var id: String { rawValue }

    var title: String { LedgerLocalization.text(titleKey) }

    var titleKey: String {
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

    var title: String { LedgerLocalization.text(titleKey) }

    var titleKey: String {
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

    var daysBetweenCharges: Int? {
        switch self {
        case .weekly: return 7
        case .biweekly: return 14
        case .monthly, .quarterly, .semiannual, .yearly, .once: return nil
        }
    }

    var monthsBetweenCharges: Int? {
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

    var title: String { LedgerLocalization.text(titleKey) }

    var titleKey: String {
        switch self {
        case .active: return "订阅中"
        case .paused: return "已暂停"
        case .cancelled: return "已取消"
        case .completed: return "已完成"
        }
    }
}

enum LedgerCalendar {
    static var current: Calendar { LedgerLocalization.current.calendar }

    // Count local dates, not complete 24-hour intervals. A day that starts
    // at 01:00 still has exactly one tomorrow, at the following midnight.
    static func civilDays(from start: Date, to end: Date, calendar: Calendar) -> Int? {
        if let first = calendar.ordinality(of: .day, in: .era, for: start),
           let last = calendar.ordinality(of: .day, in: .era, for: end) {
            return last - first
        }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                       to: calendar.startOfDay(for: end)).day
    }
}

// Billing dates are local calendar days and retain the same day when exported or moved across time zones.
struct BillingDay: Codable, Hashable {
    let year: Int
    let month: Int
    let day: Int

    init(_ date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        year = components.era == 1 ? components.year ?? 0 : 0
        month = components.month ?? 0
        day = components.day ?? 0
    }

    init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].utf8.count == 4, parts[1].utf8.count == 2, parts[2].utf8.count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        self.year = year
        self.month = month
        self.day = day
        guard self.isoString == isoString, isValid else { return nil }
    }

    func date(in calendar: Calendar) -> Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              BillingDay(noon, calendar: calendar) == self else { return nil }
        return calendar.startOfDay(for: noon)
    }

    var isValid: Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return date(in: calendar) != nil
    }

    var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

struct SubscriptionLifecycle: Codable, Equatable {
    enum RenewalMode: String, Codable, CaseIterable, Identifiable {
        case enabled, disabled, manual, pendingCancellation, unknown, notApplicable
        var id: String { rawValue }
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .enabled: return "已开启"
            case .disabled: return "已关闭"
            case .manual: return "手动续费"
            case .pendingCancellation: return "待关闭"
            case .unknown: return "未知"
            case .notApplicable: return "不适用"
            }
        }
        var stopsRepeating: Bool { self == .disabled || self == .manual || self == .notApplicable }
    }

    enum Entitlement: String, Codable, CaseIterable, Identifiable {
        case unknown, valid, grace, limited, suspended, expired
        var id: String { rawValue }
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .unknown: return "待确认"
            case .valid: return "有效"
            case .grace: return "宽限期内"
            case .limited: return "部分受限"
            case .suspended: return "暂停使用"
            case .expired: return "已失效"
            }
        }
    }

    enum Verification: String, Codable, CaseIterable, Identifiable {
        case userConfirmed, dateEstimate, unknown
        var id: String { rawValue }
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .userConfirmed: return "用户已确认"
            case .dateEstimate: return "按日期估算"
            case .unknown: return "待确认"
            }
        }
    }

    var renewalMode: RenewalMode?
    var entitlement: Entitlement?
    var verification: Verification?
    var trackingPaused: Bool?
    var pauseBilling: Bool?
    fileprivate var end: BillingDay?
    fileprivate var trialStart: BillingDay?
    fileprivate var pause: BillingDay?
    fileprivate var resume: BillingDay?
    fileprivate var termination: BillingDay?
    fileprivate var graceEnd: BillingDay?

    var endsOn: Date? {
        get { end?.date(in: LedgerCalendar.current) }
        set { end = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var trialStartsOn: Date? {
        get { trialStart?.date(in: LedgerCalendar.current) }
        set { trialStart = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var pausedOn: Date? {
        get { pause?.date(in: LedgerCalendar.current) }
        set { pause = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var resumesOn: Date? {
        get { resume?.date(in: LedgerCalendar.current) }
        set { resume = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var terminatedOn: Date? {
        get { termination?.date(in: LedgerCalendar.current) }
        set { termination = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var graceEndsOn: Date? {
        get { graceEnd?.date(in: LedgerCalendar.current) }
        set { graceEnd = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }

    var isEmpty: Bool {
        renewalMode == nil && entitlement == nil && verification == nil && trackingPaused == nil && pauseBilling == nil &&
            [end, trialStart, pause, resume, termination, graceEnd].allSatisfy { $0 == nil }
    }

    private enum CodingKeys: String, CodingKey {
        case renewalMode, entitlement, verification, trackingPaused, pauseBilling
        case end = "endsOn", trialStart = "trialStartsOn", pause = "pausedOn", resume = "resumesOn"
        case termination = "terminatedOn", graceEnd = "graceEndsOn"
    }

    init(renewalMode: RenewalMode? = nil, endsOn: Date? = nil, trialStartsOn: Date? = nil,
         pausedOn: Date? = nil, resumesOn: Date? = nil, terminatedOn: Date? = nil, graceEndsOn: Date? = nil,
         entitlement: Entitlement? = nil, verification: Verification? = nil,
         trackingPaused: Bool? = nil, pauseBilling: Bool? = nil, calendar: Calendar = LedgerCalendar.current) {
        self.renewalMode = renewalMode
        self.entitlement = entitlement
        self.verification = verification
        self.trackingPaused = trackingPaused
        self.pauseBilling = pauseBilling
        end = endsOn.map { BillingDay($0, calendar: calendar) }
        trialStart = trialStartsOn.map { BillingDay($0, calendar: calendar) }
        pause = pausedOn.map { BillingDay($0, calendar: calendar) }
        resume = resumesOn.map { BillingDay($0, calendar: calendar) }
        termination = terminatedOn.map { BillingDay($0, calendar: calendar) }
        graceEnd = graceEndsOn.map { BillingDay($0, calendar: calendar) }
    }
}

struct CardAppearance: Codable, Equatable {
    static let maximumImageBytes = 160 * 1_024
    static let maximumImageDimension = 1_280

    var preset: String? = nil
    var imageData: Data? = nil
    var zoom: Double? = nil
    var panX: Double? = nil
    var panY: Double? = nil
    var rotation: Double? = nil
    var brightness: Double? = nil
    var contrast: Double? = nil
    var saturation: Double? = nil
    var blur: Double? = nil
    var overlay: String? = nil
    var overlayOpacity: Double? = nil
    var textTone: String? = nil

    var hasValidValues: Bool {
        let controls: [(Double?, ClosedRange<Double>)] = [
            (zoom, 1...3), (panX, -1...1), (panY, -1...1), (rotation, -180...180),
            (brightness, -0.35...0.35), (contrast, 0.7...1.4), (saturation, 0...1.6),
            (blur, 0...12), (overlayOpacity, 0...0.8)
        ]
        return (preset.map(Self.isPresetIdentifier) ?? true)
            && (overlay.map { ["dark", "light"].contains($0) } ?? true)
            && (textTone.map { ["auto", "light", "dark"].contains($0) } ?? true)
            && controls.allSatisfy { value, allowed in value.map { $0.isFinite && allowed.contains($0) } ?? true }
            && (imageData.map(Self.isPortableJPEG) ?? true)
    }

    static func isPresetIdentifier(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            (97...122).contains(byte) || (48...57).contains(byte) || byte == 45
        }
    }

    // Read a JPEG frame header before any raster decode. Its dimensions bound
    // the memory needed when an imported cover is opened on an older device.
    private static func isPortableJPEG(_ data: Data) -> Bool {
        guard (12...maximumImageBytes).contains(data.count) else { return false }
        return data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard bytes[0] == 0xff, bytes[1] == 0xd8,
                  bytes[bytes.count - 2] == 0xff, bytes[bytes.count - 1] == 0xd9 else { return false }
            var cursor = 2
            while cursor < bytes.count - 4 {
                guard bytes[cursor] == 0xff else { return false }
                repeat { cursor += 1 } while cursor < bytes.count && bytes[cursor] == 0xff
                guard cursor + 2 < bytes.count else { return false }
                let marker = bytes[cursor]
                cursor += 1
                let length = (Int(bytes[cursor]) << 8) | Int(bytes[cursor + 1])
                guard length >= 2, length <= bytes.count - cursor else { return false }
                if [UInt8(0xc0), 0xc1, 0xc2].contains(marker) {
                    guard length >= 8, bytes[cursor + 2] == 8,
                          [UInt8(1), 3].contains(bytes[cursor + 7]) else { return false }
                    let height = (Int(bytes[cursor + 3]) << 8) | Int(bytes[cursor + 4])
                    let width = (Int(bytes[cursor + 5]) << 8) | Int(bytes[cursor + 6])
                    return (1...maximumImageDimension).contains(height) && (1...maximumImageDimension).contains(width)
                }
                if marker == 0xda || marker == 0xd9 { return false }
                cursor += length
            }
            return false
        }
    }
}

/// A price takes effect on the first charge at or after this civil day.
/// Changing a price never changes the billing anchor or creates a charge.
struct LedgerPriceChange: Codable, Hashable, Identifiable {
    static let limit = 48
    var effectiveOn: BillingDay
    var amount: Decimal
    var id: BillingDay { effectiveOn }

    init(date: Date, amount: Decimal, calendar: Calendar = LedgerCalendar.current) {
        self.effectiveOn = BillingDay(date, calendar: calendar)
        self.amount = amount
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
    var reminderStages: [ReminderStage]?
    var advisory: SubscriptionAdvice?
    var family: FamilySplit?
    var managementURL: String
    var notes: String
    var archived: Bool?
    var planName: String?
    var paymentMethod: String?
    var autoRenew: Bool?
    var lifecycle: SubscriptionLifecycle?
    var cardTheme: SubscriptionCategory?
    var appearance: CardAppearance?
    var customSchedule: LedgerCustomSchedule?
    var priceChanges: [LedgerPriceChange]?

    private var renewal: BillingDay
    private var trialEnd: BillingDay?
    private var start: BillingDay?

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

    var startsOn: Date? {
        get { start?.date(in: LedgerCalendar.current) }
        set { start = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }

    func trialEnding(in calendar: Calendar) -> Date? {
        trialEnd?.date(in: calendar)
    }

    func price(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Decimal {
        guard priceChanges?.isEmpty == false else { return amount }
        return price(on: BillingDay(date, calendar: calendar))
    }

    fileprivate func price(on day: BillingDay) -> Decimal {
        guard let changes = priceChanges, let index = currentPriceIndex(on: day) else { return amount }
        return changes[index].amount
    }

    /// Nil while the base price still applies.
    func currentPriceIndex(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Int? {
        guard priceChanges?.isEmpty == false else { return nil }
        return currentPriceIndex(on: BillingDay(date, calendar: calendar))
    }

    // The validator requires strictly increasing dates. Compare their civil
    // components directly so midnight shifts never move a rate to another day.
    fileprivate func currentPriceIndex(on day: BillingDay) -> Int? {
        guard let changes = priceChanges else { return nil }
        var lower = 0
        var upper = changes.count
        while lower < upper {
            let middle = (lower + upper) / 2
            let start = changes[middle].effectiveOn
            if (start.year, start.month, start.day) <= (day.year, day.month, day.day) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower == 0 ? nil : lower - 1
    }

    var hasValidDates: Bool {
        let life = lifecycle
        return [renewal, trialEnd, start, life?.end, life?.trialStart, life?.pause, life?.resume, life?.termination, life?.graceEnd]
            .allSatisfy { $0?.isValid ?? true }
    }

    var hasValidCustomSchedule: Bool {
        customSchedule?.valid(for: cycle, anchor: renewal) ?? true
    }

    var hasConsistentLifecycleDates: Bool {
        guard let life = lifecycle else { return true }
        if let end = life.end, let start = start, end.isoString < start.isoString { return false }
        if let trialStart = life.trialStart, let trialEnd = trialEnd, trialStart.isoString > trialEnd.isoString { return false }
        if let resume = life.resume {
            if let pause = life.pause { return resume.isoString > pause.isoString }
            return status == .paused
        }
        return true
    }

    var isTrackingPaused: Bool { lifecycle?.trackingPaused == true }

    var renewalMode: SubscriptionLifecycle.RenewalMode {
        if cycle == .once { return .notApplicable }
        if let mode = lifecycle?.renewalMode { return mode }
        switch autoRenew {
        case true?: return .enabled
        case false?: return .disabled
        case nil: return .unknown
        }
    }

    var renewalDateText: String { renewal.isoString }
    var trialEndDateText: String? { trialEnd?.isoString }
    fileprivate var startDateText: String? { start?.isoString }

    private enum CodingKeys: String, CodingKey {
        case id, name, amount, currencyCode, category, cycle, status, reminderDays, reminderStages, advisory, managementURL, notes, archived
        case planName, paymentMethod, autoRenew, lifecycle, cardTheme, appearance, priceChanges
        case customSchedule, family
        case renewal = "renewalDate"
        case trialEnd = "trialEndDate"
        case start = "startsOn"
    }

    init(
        id: UUID = UUID(), name: String, amount: Decimal, currencyCode: String = "CNY",
        category: SubscriptionCategory = .other, cycle: BillingCycle = .monthly,
        renewalDate: Date = Date(), status: SubscriptionStatus = .active, reminderDays: Int? = 3, reminderStages: [ReminderStage]? = nil,
        trialEndDate: Date? = nil, managementURL: String = "", notes: String = "", archived: Bool? = nil,
        planName: String? = nil, paymentMethod: String? = nil, startsOn: Date? = nil, autoRenew: Bool? = nil,
        lifecycle: SubscriptionLifecycle? = nil, cardTheme: SubscriptionCategory? = nil, appearance: CardAppearance? = nil,
        customSchedule: LedgerCustomSchedule? = nil,
        priceChanges: [LedgerPriceChange]? = nil, advisory: SubscriptionAdvice? = nil, family: FamilySplit? = nil,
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
        self.reminderStages = reminderStages
        self.advisory = advisory
        self.family = family
        self.managementURL = managementURL
        self.notes = notes
        self.archived = archived == true ? true : nil
        self.planName = planName
        self.paymentMethod = paymentMethod
        self.autoRenew = autoRenew
        self.lifecycle = lifecycle
        self.cardTheme = cardTheme
        self.appearance = appearance
        self.customSchedule = customSchedule
        self.priceChanges = priceChanges
        renewal = BillingDay(renewalDate, calendar: calendar)
        trialEnd = trialEndDate.map { BillingDay($0, calendar: calendar) }
        start = startsOn.map { BillingDay($0, calendar: calendar) }
    }

    func hasStarted(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Bool {
        guard let start = start?.date(in: calendar) else { return true }
        return start <= calendar.startOfDay(for: date)
    }

    func isOverdue(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Bool {
        guard cycle == .once, let anchor = nextRenewal(on: date, calendar: calendar) else { return false }
        return anchor < calendar.startOfDay(for: date)
    }

    func nextRenewal(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Date? {
        guard status != .cancelled, status != .completed else { return nil }
        let day = calendar.startOfDay(for: date)
        let firstEligibleDay = [start?.date(in: calendar), trialEnding(in: calendar)].compactMap { $0 }.max()
        let searchDay = firstEligibleDay.map { max(day, $0) } ?? day
        guard var charge = nextAnchoredCharge(on: searchDay, calendar: calendar),
              firstEligibleDay.map({ charge >= $0 }) ?? true else { return nil }
        if lifecycle?.pauseBilling != false && isServicePaused(on: charge, calendar: calendar) {
            guard cycle != .once, let resume = lifecycle?.resume?.date(in: calendar),
                  let resumedCharge = nextAnchoredCharge(on: resume, calendar: calendar) else { return nil }
            charge = resumedCharge
        }
        return withinBillingLifetime(charge, calendar: calendar) ? charge : nil
    }

    fileprivate func isServicePaused(on date: Date, calendar: Calendar) -> Bool {
        let pause = lifecycle?.pause?.date(in: calendar)
        guard pause != nil || status == .paused else { return false }
        let resume = lifecycle?.resume?.date(in: calendar)
        return (pause.map { $0 <= date } ?? true) && (resume.map { date < $0 } ?? true)
    }

    private func withinBillingLifetime(_ date: Date, calendar: Calendar) -> Bool {
        if let termination = lifecycle?.termination?.date(in: calendar), date >= termination { return false }
        let end = lifecycle?.end?.date(in: calendar)
        if lifecycle?.entitlement == .expired { return end.map { date < $0 } ?? false }
        if renewalMode.stopsRepeating, let end = end, date >= end { return false }
        return true
    }

    func shouldProjectTrial(_ date: Date, calendar: Calendar) -> Bool {
        guard status != .cancelled, status != .completed, !isServicePaused(on: date, calendar: calendar) else { return false }
        if let termination = lifecycle?.termination?.date(in: calendar), date >= termination { return false }
        let end = lifecycle?.end?.date(in: calendar)
        if lifecycle?.entitlement == .expired { return end.map { date <= $0 } ?? false }
        if renewalMode.stopsRepeating, let end = end, date > end { return false }
        return true
    }

    private func nextAnchoredCharge(on day: Date, calendar: Calendar) -> Date? {
        guard let anchor = renewal.date(in: calendar) else { return nil }
        if cycle == .once { return anchor }
        if let schedule = customSchedule {
            let next = schedule.nextCharge(on: day, anchor: renewal, first: anchor, cycle: cycle, calendar: calendar)
            return !renewalMode.stopsRepeating || next == anchor ? next : nil
        }
        if day <= anchor { return anchor }
        guard !renewalMode.stopsRepeating else { return nil }
        return LedgerCustomSchedule.recurring(on: day, anchor: renewal, first: anchor,
                                              days: cycle.daysBetweenCharges, months: cycle.monthsBetweenCharges,
                                              calendar: calendar)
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
}

struct LedgerPayment: Codable, Equatable, Identifiable {
    /// A quote is a pair of USD-based units, as published by the provider.
    /// Storing both avoids rounding a rate before multiplying the original amount.
    /// An actual statement amount is independent of any published quote.
    struct Settlement: Codable, Equatable {
        struct Reference: Codable, Equatable {
            let day: BillingDay
            let fromUnits: Decimal
            let toUnits: Decimal
        }

        let source: String
        let currency: String
        let reference: Reference?
        let actual: Decimal?

        func value(for amount: Decimal) -> Decimal? {
            if let actual = actual { return actual }
            guard let quote = reference, quote.fromUnits > 0, quote.toUnits > 0 else { return nil }
            return amount * quote.toUnits / quote.fromUnits
        }
    }

    enum Kind: String, Codable, CaseIterable, Identifiable {
        case paid, refund

        var id: String { rawValue }

        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .paid: return "已支付"
            case .refund: return "退款"
            }
        }
    }

    let id: UUID
    let subscriptionID: UUID
    var subscriptionName: String
    var amount: Decimal
    var currencyCode: String
    var kind: Kind
    var paymentMethod: String?
    // Explicit links only. A matching date, service or currency is not
    // enough to identify a particular payment in an older ledger.
    var refundOf: UUID?
    var settlement: Settlement?

    var hasValidSettlement: Bool {
        guard let token = settlement else { return true }
        guard token.source == currencyCode, token.currency != currencyCode,
              LedgerValidation.currencyCodes.contains(token.currency), amount > 0 else { return false }
        switch (token.reference, token.actual) {
        case let (.some(quote), nil):
            let low = Decimal(1) / 1_000_000
            return quote.day.isValid && [quote.fromUnits, quote.toUnits].allSatisfy {
                !$0.isNaN && $0 >= low && $0 <= 1_000_000_000
            } && (token.source != "USD" || quote.fromUnits == 1) &&
                (token.currency != "USD" || quote.toUnits == 1)
        case let (nil, .some(value)):
            guard !value.isNaN, value >= 0, value <= 999_999_999 else { return false }
            var input = value
            var rounded = Decimal.zero
            NSDecimalRound(&rounded, &input, 4, .plain)
            return rounded == value
        default: return false
        }
    }

    private(set) var transactionDay: BillingDay
    private(set) var billingDay: BillingDay?

    var date: Date {
        get { transactionDate(in: LedgerCalendar.current) ?? .distantPast }
        set { transactionDay = BillingDay(newValue, calendar: LedgerCalendar.current) }
    }

    var billingDate: Date? {
        get { billingDay?.date(in: LedgerCalendar.current) }
        set { billingDay = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }

    var hasValidDate: Bool { transactionDay.isValid && (billingDay?.isValid ?? true) }
    var dateText: String { transactionDay.isoString }

    // An identical cash movement is a reason to ask, never a reason to
    // silently merge records. Different explicit bills can be paid together.
    func resembles(_ other: LedgerPayment) -> Bool {
        guard subscriptionID == other.subscriptionID, kind == other.kind,
              currencyCode == other.currencyCode, amount == other.amount,
              transactionDay == other.transactionDay else { return false }
        if let a = billingDay, let b = other.billingDay, a != b { return false }
        if let a = refundOf, let b = other.refundOf, a != b { return false }
        return true
    }

    func needsDuplicateCheck(in payments: [LedgerPayment]) -> Bool {
        var matches = false
        for other in payments where resembles(other) {
            if other.id == id { return false } // Editing notes or attaching an old refund.
            matches = true
        }
        return matches
    }

    func transactionDate(in calendar: Calendar) -> Date? {
        transactionDay.date(in: calendar)
    }

    private enum CodingKeys: String, CodingKey {
        case id, subscriptionID, subscriptionName, amount, currencyCode, kind, paymentMethod, refundOf, settlement
        case transactionDay = "date"
        case billingDay = "billingDate"
    }

    init(
        id: UUID = UUID(), subscriptionID: UUID, subscriptionName: String, date: Date = Date(),
        amount: Decimal, currencyCode: String, kind: Kind = .paid, paymentMethod: String? = nil,
        billingDate: Date? = nil, refundOf: UUID? = nil, settlement: Settlement? = nil,
        calendar: Calendar = LedgerCalendar.current
    ) {
        self.id = id
        self.subscriptionID = subscriptionID
        self.subscriptionName = subscriptionName
        self.amount = amount
        self.currencyCode = currencyCode
        self.kind = kind
        self.paymentMethod = paymentMethod
        self.refundOf = refundOf
        self.settlement = settlement
        transactionDay = BillingDay(date, calendar: calendar)
        billingDay = billingDate.map { BillingDay($0, calendar: calendar) }
    }
}

/// Build from the full ledger, including other months and filtered-out rows.
/// References are offsets into an immutable snapshot so editing a draft never
/// consumes more credit or changes what the original payment was worth.
struct LedgerRefundIndex {
    let payments: [LedgerPayment]
    private var positions: [UUID: Int] = [:]
    private var credits: [UUID: [Int]] = [:]
    private var totals: [UUID: Decimal] = [:]

    init(payments: [LedgerPayment]) {
        self.payments = payments
        positions.reserveCapacity(payments.count)
        for (index, payment) in payments.enumerated() {
            positions[payment.id] = index
            if payment.kind == .refund, let id = payment.refundOf {
                credits[id, default: []].append(index)
                totals[id, default: 0] += payment.amount
            }
        }
    }

    var hasDuplicateIDs: Bool { positions.count != payments.count }

    func candidates(subscriptionID: UUID, excluding entryID: UUID?, currency: String?,
                    billingDate: Date?, today: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> [LedgerPayment] {
        let due = billingDate.map { BillingDay($0, calendar: calendar) }
        let end = BillingDay(today, calendar: calendar)
        return payments.filter { row in
            guard row.kind == .paid, row.id != entryID, row.subscriptionID == subscriptionID,
                  currency == nil || row.currencyCode == currency, due == nil || row.billingDay == due,
                  remaining(for: row) > 0 else { return false }
            let day = row.transactionDay
            return (day.year, day.month, day.day) <= (end.year, end.month, end.day)
        }.sorted { lhs, rhs in
            let a = lhs.transactionDay, b = rhs.transactionDay
            return a == b ? lhs.id.uuidString < rhs.id.uuidString : (a.year, a.month, a.day) > (b.year, b.month, b.day)
        }
    }

    func source(for refund: LedgerPayment) -> LedgerPayment? {
        guard refund.kind == .refund, let id = refund.refundOf, let i = positions[id],
              payments[i].kind == .paid else { return nil }
        return payments[i]
    }

    func remaining(for payment: LedgerPayment, excluding refundID: UUID? = nil) -> Decimal {
        guard payment.kind == .paid, let i = positions[payment.id], payments[i].kind == .paid else { return 0 }
        var spent = totals[payment.id] ?? 0
        if let id = refundID, let row = positions[id], payments[row].kind == .refund,
           payments[row].refundOf == payment.id {
            spent -= payments[row].amount
        }
        return max(0, payments[i].amount - spent)
    }

    func refunds(for payment: LedgerPayment) -> [LedgerPayment] {
        guard payment.kind == .paid, let rows = credits[payment.id] else { return [] }
        return rows.map { payments[$0] }.sorted {
            let lhs = $0.transactionDay, rhs = $1.transactionDay
            if lhs == rhs { return $0.id.uuidString < $1.id.uuidString }
            return (lhs.year, lhs.month, lhs.day) > (rhs.year, rhs.month, rhs.day)
        }
    }
}

struct LedgerBillingReview: Codable, Equatable, Identifiable {
    enum State: String, Codable, CaseIterable, Identifiable {
        case pending, failed, retrying, skipped, voided, refundPending, disputed
        var id: String { rawValue }
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .pending: return "待确认"
            case .failed: return "扣款失败"
            case .retrying: return "重新扣款中"
            case .skipped: return "已跳过"
            case .voided: return "已作废"
            case .refundPending: return "退款处理中"
            case .disputed: return "存在争议"
            }
        }
        var blocksProjection: Bool { self == .skipped || self == .voided }
        var allowsRetry: Bool { self == .failed || self == .retrying }
    }

    let subscriptionID: UUID
    var amount: Decimal
    var currencyCode: String
    var state: State
    var note: String?
    fileprivate var dueDay: BillingDay
    fileprivate var retry: BillingDay?
    fileprivate var graceEnd: BillingDay?

    var id: String { Self.identity(of: subscriptionID, on: dueDay) }
    var dateText: String { dueDay.isoString }
    var date: Date {
        get { dueDay.date(in: LedgerCalendar.current) ?? .distantPast }
        set { dueDay = BillingDay(newValue, calendar: LedgerCalendar.current) }
    }
    var retryOn: Date? {
        get { retry?.date(in: LedgerCalendar.current) }
        set { retry = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var graceEndsOn: Date? {
        get { graceEnd?.date(in: LedgerCalendar.current) }
        set { graceEnd = newValue.map { BillingDay($0, calendar: LedgerCalendar.current) } }
    }
    var hasValidDates: Bool {
        dueDay.isValid && [retry, graceEnd].allSatisfy { ($0?.isValid ?? true) && ($0.map { $0.isoString >= dateText } ?? true) }
    }

    fileprivate static func identity(of subscriptionID: UUID, on day: BillingDay) -> String {
        "\(subscriptionID.uuidString)-\(day.isoString)"
    }

    private enum CodingKeys: String, CodingKey {
        case subscriptionID, amount, currencyCode, state, note
        case dueDay = "date", retry = "retryOn", graceEnd = "graceEndsOn"
    }

    init(subscriptionID: UUID, date: Date, amount: Decimal, currencyCode: String, state: State = .pending,
         retryOn: Date? = nil, graceEndsOn: Date? = nil, note: String? = nil, calendar: Calendar = LedgerCalendar.current) {
        self.subscriptionID = subscriptionID
        self.amount = amount
        self.currencyCode = currencyCode
        self.state = state
        self.note = note
        dueDay = BillingDay(date, calendar: calendar)
        retry = retryOn.map { BillingDay($0, calendar: calendar) }
        graceEnd = graceEndsOn.map { BillingDay($0, calendar: calendar) }
    }
}

struct LedgerLifecycleEvent: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case created, edited, reviewed, paid, refund, tracking, archived, removed
        case restored, priceChanged, planChanged, paymentMethodChanged, renewalChanged, lifecycleChanged
        var id: String { rawValue }
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .created: return "创建订阅"
            case .edited: return "更新订阅"
            case .reviewed: return "更新账单状态"
            case .paid: return "更新支付记录"
            case .refund: return "更新退款记录"
            case .tracking: return "更新追踪设置"
            case .archived: return "更新归档状态"
            case .removed: return "删除本地订阅"
            case .restored: return "恢复订阅"
            case .priceChanged: return "调整订阅价格"
            case .planChanged: return "修改订阅套餐"
            case .paymentMethodChanged: return "更换支付方式"
            case .renewalChanged: return "调整续费与提醒"
            case .lifecycleChanged: return "更新订阅生命周期"
            }
        }
    }

    enum Source: String, Codable, CaseIterable, Identifiable {
        case user, imported
        var id: String { rawValue }
        var title: String { LedgerLocalization.text(self == .user ? "用户记录" : "导入") }
    }

    let id: UUID
    let subscriptionID: UUID
    let subscriptionName: String
    let kind: Kind
    let recordedAt: String
    let note: String?
    let before: String?
    let after: String?
    let linkedPaymentID: UUID?
    let source: Source
    fileprivate let effectiveDay: BillingDay?

    var effectiveOn: Date? { effectiveDay?.date(in: LedgerCalendar.current) }
    var hasValidDates: Bool { (effectiveDay?.isValid ?? true) && Self.timestampDate(recordedAt) != nil }

    fileprivate static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    fileprivate static func timestampDate(_ value: String) -> Date? {
        guard value.hasSuffix("Z") || value.hasSuffix("+00:00") else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    private enum CodingKeys: String, CodingKey {
        case id, subscriptionID, subscriptionName, kind, recordedAt, note, before, after, linkedPaymentID, source
        case effectiveDay = "effectiveOn"
    }

    init(id: UUID = UUID(), subscriptionID: UUID, subscriptionName: String, kind: Kind, recordedAt: String,
         effectiveOn: Date? = nil, note: String? = nil, before: String? = nil, after: String? = nil,
         linkedPaymentID: UUID? = nil, source: Source = .user, calendar: Calendar = LedgerCalendar.current) {
        self.id = id
        self.subscriptionID = subscriptionID
        self.subscriptionName = subscriptionName
        self.kind = kind
        self.recordedAt = recordedAt
        self.note = note
        self.before = before
        self.after = after
        self.linkedPaymentID = linkedPaymentID
        self.source = source
        effectiveDay = effectiveOn.map { BillingDay($0, calendar: calendar) }
    }
}

struct LedgerDeletedSubscription: Codable, Equatable, Identifiable {
    let subscription: Subscription
    let deletedOn: String

    var id: UUID { subscription.id }
    var hasValidDate: Bool { BillingDay(isoString: deletedOn) != nil }

    init(subscription: Subscription, deletedOn: String) {
        self.subscription = subscription
        self.deletedOn = deletedOn
    }

    init(subscription: Subscription, deletedOn date: Date, calendar: Calendar = LedgerCalendar.current) {
        self.init(subscription: subscription, deletedOn: BillingDay(date, calendar: calendar).isoString)
    }

    func date(in calendar: Calendar = LedgerCalendar.current) -> Date? {
        BillingDay(isoString: deletedOn)?.date(in: calendar)
    }
}

struct LedgerSnapshot: Codable, Equatable {
    static let formatVersion = 8
    let version: Int
    var subscriptions: [Subscription]
    var budgets: [String: Decimal]
    var payments: [LedgerPayment]
    var billingReviews: [LedgerBillingReview]
    var lifecycleEvents: [LedgerLifecycleEvent]
    var actionCenter: LedgerActionSettings?
    var recentlyDeleted: [LedgerDeletedSubscription]

    private enum CodingKeys: String, CodingKey {
        case version, subscriptions, budgets, payments, billingReviews, lifecycleEvents, actionCenter, recentlyDeleted
    }

    init(subscriptions: [Subscription] = [], budgets: [String: Decimal] = [:], payments: [LedgerPayment] = [],
         billingReviews: [LedgerBillingReview] = [], lifecycleEvents: [LedgerLifecycleEvent] = [],
         actionCenter: LedgerActionSettings? = nil, recentlyDeleted: [LedgerDeletedSubscription] = []) {
        version = Self.formatVersion
        self.subscriptions = subscriptions
        self.budgets = budgets
        self.payments = payments
        self.billingReviews = billingReviews
        self.lifecycleEvents = lifecycleEvents
        self.actionCenter = actionCenter
        self.recentlyDeleted = recentlyDeleted
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try values.decode(Int.self, forKey: .version)
        version = (1...Self.formatVersion).contains(storedVersion) ? Self.formatVersion : storedVersion
        subscriptions = try values.decode([Subscription].self, forKey: .subscriptions)
        budgets = try values.decode([String: Decimal].self, forKey: .budgets)
        payments = try values.decodeIfPresent([LedgerPayment].self, forKey: .payments) ?? []
        billingReviews = try values.decodeIfPresent([LedgerBillingReview].self, forKey: .billingReviews) ?? []
        lifecycleEvents = try values.decodeIfPresent([LedgerLifecycleEvent].self, forKey: .lifecycleEvents) ?? []
        actionCenter = try values.decodeIfPresent(LedgerActionSettings.self, forKey: .actionCenter)
        recentlyDeleted = try values.decodeIfPresent([LedgerDeletedSubscription].self, forKey: .recentlyDeleted) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(subscriptions, forKey: .subscriptions)
        try values.encode(budgets, forKey: .budgets)
        if !payments.isEmpty { try values.encode(payments, forKey: .payments) }
        if !billingReviews.isEmpty { try values.encode(billingReviews, forKey: .billingReviews) }
        if !lifecycleEvents.isEmpty { try values.encode(lifecycleEvents, forKey: .lifecycleEvents) }
        try values.encodeIfPresent(actionCenter, forKey: .actionCenter)
        if !recentlyDeleted.isEmpty { try values.encode(recentlyDeleted, forKey: .recentlyDeleted) }
    }

    @discardableResult
    mutating func moveCard(_ id: UUID, to target: UUID, startingOrder: [UUID]? = nil) -> Bool {
        guard id != target, let source = subscriptions.first(where: { $0.id == id }) else { return false }
        let positions = subscriptions.indices.filter { subscriptions[$0].isArchived == source.isArchived }
        var cards = positions.map { subscriptions[$0] }
        if let order = startingOrder {
            guard order.count == cards.count else { return false }
            // A drag can start on the date-sorted deck. Consume each ID exactly
            // once so stale, filtered or duplicated input cannot replace a card.
            var byID = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            cards = order.compactMap { byID.removeValue(forKey: $0) }
            guard cards.count == positions.count else { return false }
        }
        guard let from = cards.firstIndex(where: { $0.id == id }),
              let to = cards.firstIndex(where: { $0.id == target }) else { return false }
        let moved = cards.remove(at: from)
        cards.insert(moved, at: to)
        for (position, card) in zip(positions, cards) { subscriptions[position] = card }
        return true
    }
}

extension LedgerSnapshot {
    // Prepayments preserve the old quote for their due day, even when
    // recorded before that day's price took effect.
    mutating func preserveLinkedQuotes(from old: Subscription, on date: Date,
                                       calendar: Calendar = LedgerCalendar.current) {
        guard !payments.isEmpty, let edited = subscriptions.first(where: { $0.id == old.id }),
              edited.amount != old.amount || edited.currencyCode != old.currencyCode ||
                edited.priceChanges != old.priceChanges else { return }
        let today = calendar.startOfDay(for: date)
        var pinned = Set(billingReviews.lazy.filter { $0.subscriptionID == old.id }.map(\.id))
        for payment in payments where payment.subscriptionID == old.id && payment.kind == .paid &&
            payment.amount > 0 && payment.currencyCode == old.currencyCode {
            guard let day = payment.billingDay,
                  edited.currencyCode != old.currencyCode || edited.price(on: day) != old.price(on: day),
                  let paid = payment.transactionDate(in: calendar), paid <= today,
                  pinned.insert(LedgerBillingReview.identity(of: old.id, on: day)).inserted,
                  let due = day.date(in: calendar), old.nextRenewal(on: due, calendar: calendar) == due else { continue }
            billingReviews.append(LedgerBillingReview(subscriptionID: old.id, date: due,
                                                       amount: old.price(on: day), currencyCode: old.currencyCode, calendar: calendar))
        }
    }

    mutating func appendLifecycleEvents(from previous: LedgerSnapshot, on date: Date = Date(), reason: String? = nil) {
        let timestamp = LedgerLifecycleEvent.timestamp(date)
        let oldSubscriptions = Dictionary(previous.subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let subscriptionsByID = Dictionary(subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let previouslyDeleted = Set(previous.recentlyDeleted.map(\.id))
        let paymentNames = Dictionary((payments + previous.payments).map { ($0.subscriptionID, $0.subscriptionName) },
                                      uniquingKeysWith: { first, _ in first })
        var events: [LedgerLifecycleEvent] = []

        func record(_ id: UUID, _ kind: LedgerLifecycleEvent.Kind, name: String? = nil, effectiveOn: Date? = nil,
                    note: String? = nil, before: String? = nil, after: String? = nil, paymentID: UUID? = nil) {
            let name = name ?? subscriptionsByID[id]?.name ?? oldSubscriptions[id]?.name ?? paymentNames[id] ?? "订阅记录"
            events.append(LedgerLifecycleEvent(subscriptionID: id, subscriptionName: name, kind: kind, recordedAt: timestamp,
                                               effectiveOn: effectiveOn, note: reason ?? note,
                                               before: before, after: after, linkedPaymentID: paymentID))
        }

        for subscription in subscriptions {
            let id = subscription.id
            guard let old = oldSubscriptions[id] else {
                if previouslyDeleted.contains(id) {
                    record(id, .restored, before: "最近删除", after: Self.lifecycleDescription(subscription))
                } else {
                    record(id, .created, effectiveOn: subscription.startsOn, after: Self.lifecycleDescription(subscription))
                }
                continue
            }
            if old.isArchived != subscription.isArchived {
                record(id, .archived, before: old.isArchived ? "已归档" : "未归档",
                       after: subscription.isArchived ? "已归档" : "未归档")
            }
            if old.isTrackingPaused != subscription.isTrackingPaused {
                record(id, .tracking, before: old.isTrackingPaused ? "追踪已暂停" : "追踪中",
                       after: subscription.isTrackingPaused ? "追踪已暂停" : "追踪中")
            }
            let changes = Self.subscriptionChanges(from: old, to: subscription)
            if !changes.isEmpty {
                let before = Self.lifecycleDescription(old)
                let after = Self.lifecycleDescription(subscription)
                for kind in changes {
                    if kind == .priceChanged, old.priceChanges != subscription.priceChanges {
                        let changedDays = Set(Set(old.priceChanges ?? [])
                            .symmetricDifference(subscription.priceChanges ?? []).map(\.effectiveOn))
                        let effective = changedDays.count == 1 ? changedDays.first?.date(in: LedgerCalendar.current) : nil
                        record(id, kind, effectiveOn: effective,
                               before: Self.priceDescription(old, days: changedDays),
                               after: Self.priceDescription(subscription, days: changedDays))
                        continue
                    }
                    let effective = kind == .lifecycleChanged ? Self.changedEffectiveDate(from: old, to: subscription) : nil
                    record(id, kind, effectiveOn: effective, before: before, after: after)
                }
            }
        }
        for subscription in previous.subscriptions where subscriptionsByID[subscription.id] == nil {
            record(subscription.id, .removed, before: Self.lifecycleDescription(subscription))
        }

        let previousReviews = Dictionary(previous.billingReviews.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentReviewIDs = Set(billingReviews.map(\.id))
        for review in billingReviews where previousReviews[review.id] != review {
            let old = previousReviews[review.id]
            record(review.subscriptionID, .reviewed, effectiveOn: review.date, note: review.note,
                   before: old.map(Self.reviewDescription), after: Self.reviewDescription(review))
        }
        for review in previous.billingReviews where !currentReviewIDs.contains(review.id) {
            record(review.subscriptionID, .reviewed, effectiveOn: review.date, before: Self.reviewDescription(review))
        }

        let previousPayments = Dictionary(previous.payments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentPaymentIDs = Set(payments.map(\.id))
        for payment in payments where previousPayments[payment.id] != payment {
            record(payment.subscriptionID, payment.kind == .paid ? .paid : .refund,
                   name: payment.subscriptionName, effectiveOn: payment.date,
                   before: previousPayments[payment.id].map(Self.paymentDescription),
                   after: Self.paymentDescription(payment), paymentID: payment.id)
        }
        for payment in previous.payments where !currentPaymentIDs.contains(payment.id) {
            record(payment.subscriptionID, payment.kind == .paid ? .paid : .refund,
                   name: payment.subscriptionName, effectiveOn: payment.date, before: Self.paymentDescription(payment), paymentID: payment.id)
        }
        lifecycleEvents.append(contentsOf: events)
    }

    private static func subscriptionChanges(from old: Subscription, to updated: Subscription) -> [LedgerLifecycleEvent.Kind] {
        var changes: [LedgerLifecycleEvent.Kind] = []
        if old.amount != updated.amount || old.currencyCode != updated.currencyCode ||
            (old.priceChanges ?? []) != (updated.priceChanges ?? []) { changes.append(.priceChanged) }
        if old.planName != updated.planName { changes.append(.planChanged) }
        if old.paymentMethod != updated.paymentMethod { changes.append(.paymentMethodChanged) }
        if old.customSchedule != updated.customSchedule ||
            old.cycle != updated.cycle || old.renewalDateText != updated.renewalDateText || old.reminderDays != updated.reminderDays ||
            old.reminderStages != updated.reminderStages ||
            old.renewalMode != updated.renewalMode {
            changes.append(.renewalChanged)
        }
        if old.status != updated.status || old.startDateText != updated.startDateText || old.trialEndDateText != updated.trialEndDateText ||
            serviceTerms(old.lifecycle) != serviceTerms(updated.lifecycle) {
            changes.append(.lifecycleChanged)
        }
        if old.name != updated.name || old.category != updated.category || old.notes != updated.notes || old.managementURL != updated.managementURL {
            changes.append(.edited)
        }
        return changes
    }

    private static func serviceTerms(_ lifecycle: SubscriptionLifecycle?) -> SubscriptionLifecycle? {
        var terms = lifecycle
        terms?.trackingPaused = nil
        terms?.renewalMode = nil
        return terms?.isEmpty == false ? terms : nil
    }

    private static func changedEffectiveDate(from old: Subscription, to updated: Subscription) -> Date? {
        let before = old.lifecycle
        let after = updated.lifecycle
        if before?.termination != after?.termination { return after?.terminatedOn }
        if before?.pause != after?.pause { return after?.pausedOn }
        if before?.resume != after?.resume { return after?.resumesOn }
        if old.startDateText != updated.startDateText { return updated.startsOn }
        return nil
    }

    // Show only the affected prices. Even a full schedule replacement must
    // fit inside the lifecycle field limit, independently of the plan's name.
    private static func priceDescription(_ subscription: Subscription, days: Set<BillingDay>) -> String {
        var fields = ["\(subscription.currencyCode) \(NSDecimalNumber(decimal: subscription.amount).stringValue)"]
        // Adding or removing a single milestone may reveal a previous
        // scheduled price instead of the base price on that day.
        let active = days.count == 1 ? days.first.flatMap { subscription.currentPriceIndex(on: $0) } : nil
        for (index, change) in (subscription.priceChanges ?? []).enumerated()
            where index == active || days.contains(change.effectiveOn) {
            fields.append("\(change.effectiveOn.isoString) \(NSDecimalNumber(decimal: change.amount).stringValue)")
        }
        return fields.joined(separator: " · ")
    }

    private static func lifecycleDescription(_ subscription: Subscription) -> String {
        var fields = [subscription.name, subscription.status.titleKey, subscription.cycle.titleKey,
                      subscription.renewalMode.titleKey, subscription.renewalDateText,
                      "\(subscription.currencyCode) \(NSDecimalNumber(decimal: subscription.amount).stringValue)"]
        if subscription.customSchedule != nil { fields.append(subscription.scheduleDescription) }
        if let plan = subscription.planName { fields.append(plan) }
        if let payment = subscription.paymentMethod { fields.append(payment) }
        if let start = subscription.startDateText { fields.append("开始 \(start)") }
        if let trialEnd = subscription.trialEndDateText { fields.append("试用结束 \(trialEnd)") }
        fields.append(subscription.reminderDays.map { "提前 \($0) 天提醒" } ?? "未设置提醒")
        if let entitlement = subscription.lifecycle?.entitlement { fields.append(entitlement.titleKey) }
        if let life = subscription.lifecycle {
            if let verification = life.verification { fields.append(verification.titleKey) }
            if let pauseBilling = life.pauseBilling { fields.append(pauseBilling ? "暂停期间暂不扣费" : "暂停期间仍预计扣费") }
            let dates = [("权益结束", life.end), ("试用开始", life.trialStart), ("暂停", life.pause),
                         ("恢复", life.resume), ("终止", life.termination), ("宽限期结束", life.graceEnd)]
            fields.append(contentsOf: dates.compactMap { label, day in day.map { "\(label) \($0.isoString)" } })
        }
        return fields.joined(separator: " · ")
    }

    private static func reviewDescription(_ review: LedgerBillingReview) -> String {
        var fields = [review.state.titleKey, "\(review.currencyCode) \(NSDecimalNumber(decimal: review.amount).stringValue)"]
        if let retry = review.retry { fields.append("重试 \(retry.isoString)") }
        if let grace = review.graceEnd { fields.append("宽限结束 \(grace.isoString)") }
        return fields.joined(separator: " · ")
    }

    private static func paymentDescription(_ payment: LedgerPayment) -> String {
        var fields = [payment.kind.titleKey, "\(payment.currencyCode) \(NSDecimalNumber(decimal: payment.amount).stringValue)"]
        if let method = payment.paymentMethod { fields.append(method) }
        if let day = payment.billingDay { fields.append("账单 \(day.isoString)") }
        return fields.joined(separator: " · ")
    }
}

struct UpcomingRenewal: Identifiable {
    var id: String { "\(subscription.id.uuidString)-\(date.timeIntervalSinceReferenceDate)" }
    let subscription: Subscription
    let date: Date
    let isOverdue: Bool
    let planAmount: Decimal

    init(subscription: Subscription, date: Date, isOverdue: Bool, calendar: Calendar = LedgerCalendar.current) {
        self.subscription = subscription
        self.date = date
        self.isOverdue = isOverdue
        self.planAmount = subscription.price(on: date, calendar: calendar)
    }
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
    let planAmount: Decimal
    fileprivate let day: String

    fileprivate init(subscription: Subscription, date: Date, kind: Kind, calendar: Calendar) {
        let billingDay = BillingDay(date, calendar: calendar)
        day = billingDay.isoString
        planAmount = kind == .charge ? subscription.price(on: billingDay) : 0
        id = "\(subscription.id.uuidString)-\(kind.rawValue)-\(day)"
        self.subscription = subscription
        self.date = date
        self.kind = kind
    }
}

// A deferred reminder belongs to a specific event, not just the card. Its
// identity survives time-zone and language changes without storing any names.
struct LedgerReminderEvent {
    enum Kind: Int {
        case charge = 0, entitlementEnd = 1, trial = 2, retry = 3, graceEnd = 4

        var title: String {
            switch self {
            case .charge: return LedgerLocalization.text("预计扣费")
            case .entitlementEnd: return LedgerLocalization.text("本期权益结束")
            case .trial: return LedgerLocalization.text("试用结束")
            case .retry: return LedgerLocalization.text("预计重新扣款")
            case .graceEnd: return LedgerLocalization.text("宽限期结束")
            }
        }
    }

    let id: String
    let name: String
    let date: Date
    let kind: Kind
    var lead: Int
    var recordedAt: Date? = nil
}

struct LedgerMonth {
    let interval: DateInterval
    let events: [LedgerCalendarEvent]
    let totals: [String: Decimal]
}

struct LedgerActualAmounts: Equatable {
    fileprivate(set) var paid: Decimal = 0
    fileprivate(set) var refunded: Decimal = 0
    fileprivate(set) var paidCount = 0
    fileprivate(set) var refundCount = 0

    var net: Decimal { paid - refunded }

    mutating func record(_ payment: LedgerPayment) {
        switch payment.kind {
        case .paid:
            paid += payment.amount
            paidCount += 1
        case .refund:
            refunded += payment.amount
            refundCount += 1
        }
    }
}

struct LedgerMonthlyActual: Identifiable {
    var id: Date { interval.start }
    let interval: DateInterval
    let amounts: [String: LedgerActualAmounts]
}

/// Seven local dates, independent of calendar week and month boundaries.
/// Keep original balances until the final display conversion.
struct LedgerRenewalWeek {
    struct Item: Identifiable {
        let event: LedgerCalendarEvent
        let balance: (currencyCode: String, amount: Decimal)?
        var id: String { event.id }
        fileprivate var isRecurringCharge: Bool { balance != nil && !event.subscription.renewalMode.stopsRepeating }
    }

    struct Day: Identifiable {
        let date: Date
        let items: [Item]
        var id: Date { date }
        var chargeCount: Int { items.filter { $0.balance != nil }.count }
        var trialCount: Int { items.count - chargeCount }
        var totals: [String: Decimal] {
            items.reduce(into: [:]) { amounts, item in
                if let balance = item.balance { amounts[balance.currencyCode, default: 0] += balance.amount }
            }
        }
    }

    let days: [Day]
    var chargeCount: Int { days.reduce(0) { $0 + $1.chargeCount } }
    var trialCount: Int { days.reduce(0) { $0 + $1.trialCount } }
    var totals: [String: Decimal] {
        days.reduce(into: [:]) { amounts, day in
            for (code, amount) in day.totals { amounts[code, default: 0] += amount }
        }
    }
}

/// Today through the end of the eleventh following month. The first month
/// can be partial. Empty months keep their position on the dial.
struct LedgerRenewalYear {
    struct Month: Identifiable {
        let date: Date
        let days: [LedgerRenewalWeek.Day]
        let totals: [String: Decimal]
        let chargeCount: Int
        let trialCount: Int
        var id: Date { date }

        // Scrubbing the dial should only need the monthly aggregates.
        init(date: Date, days: [LedgerRenewalWeek.Day]) {
            self.date = date
            self.days = days
            var amounts: [String: Decimal] = [:]
            var charges = 0
            var trials = 0
            for day in days {
                for item in day.items {
                    if let balance = item.balance {
                        charges += 1
                        amounts[balance.currencyCode, default: 0] += balance.amount
                    } else {
                        trials += 1
                    }
                }
            }
            totals = amounts
            chargeCount = charges
            trialCount = trials
        }
    }

    let months: [Month]
    var chargeCount: Int { months.reduce(0) { $0 + $1.chargeCount } }
    var trialCount: Int { months.reduce(0) { $0 + $1.trialCount } }
    var totals: [String: Decimal] {
        months.reduce(into: [:]) { amounts, month in
            for (code, amount) in month.totals { amounts[code, default: 0] += amount }
        }
    }

    struct Option: Identifiable {
        let subscription: Subscription
        let totals: [String: Decimal]
        var id: UUID { subscription.id }
    }

    /// A single plan can have reviewed charges in multiple currencies.
    /// Offer it once, ordered by the first remaining charge.
    var options: [Option] {
        var amounts: [UUID: [String: Decimal]] = [:]
        var plans: [Subscription] = []
        for month in months {
            for day in month.days {
                for item in day.items where item.isRecurringCharge {
                    guard let balance = item.balance else { continue }
                    let plan = item.event.subscription
                    if amounts[plan.id] == nil { plans.append(plan) }
                    amounts[plan.id, default: [:]][balance.currencyCode, default: 0] += balance.amount
                }
            }
        }
        return plans.map { Option(subscription: $0, totals: amounts[$0.id] ?? [:]) }
    }

    var candidates: [Subscription] { options.map(\.subscription) }

    func savings(excluding ids: Set<UUID>) -> [String: Decimal] {
        guard !ids.isEmpty else { return [:] }
        var saved: [String: Decimal] = [:]
        for option in options where ids.contains(option.id) {
            for (code, amount) in option.totals { saved[code, default: 0] += amount }
        }
        return saved
    }

    func preview(excluding ids: Set<UUID>) -> Self {
        guard !ids.isEmpty else { return self }
        return Self(months: months.map { month in
            let days = month.days.compactMap { day -> LedgerRenewalWeek.Day? in
                let kept = day.items.filter { !($0.isRecurringCharge && ids.contains($0.event.subscription.id)) }
                return kept.isEmpty ? nil : LedgerRenewalWeek.Day(date: day.date, items: kept)
            }
            return Month(date: month.date, days: days)
        })
    }

    /// Rank converted monthly balances only when all required quotes are known.
    func peakIndex(convert: ([String: Decimal]) -> Decimal?) -> Int? {
        var highest = Decimal.zero
        var index: Int?
        for (offset, month) in months.enumerated() where !month.totals.isEmpty {
            guard let amount = convert(month.totals), !amount.isNaN else { return nil }
            if amount > highest {
                highest = amount
                index = offset
            }
        }
        return index
    }
}

struct LedgerFinanceOverview {
    let currentMonth: LedgerMonth
    let previousMonth: LedgerMonth
    let currentMonthActual: [String: LedgerActualAmounts]
    let remainingMonth: [String: Decimal]
    let nextTwelveMonths: [String: Decimal]
    let recentMonthlyTrend: [LedgerMonthlyActual]
    let activeCount: Int
    let upcomingWeek: [LedgerCalendarEvent]
    let upcomingBalances: [String: (currencyCode: String, amount: Decimal)]

    func monthlyPlan(in currency: String, excluding selection: [LedgerSavingsOption]) -> Decimal {
        let forecast = currentMonth.totals[currency, default: 0]
        let reduction = selection.lazy.filter { $0.currencyCode == currency }
            .reduce(Decimal.zero) { $0 + $1.planReduction }
        return max(0, forecast - reduction)
    }
}

struct LedgerSavingsOption: Identifiable {
    var id: String { "\(subscription.id.uuidString)-\(currencyCode)" }
    let subscription: Subscription
    let currencyCode: String
    let firstChargeDate: Date
    let chargeCount: Int
    let nextTwelveMonths: Decimal
    let remainingMonth: Decimal
    let planReduction: Decimal
    // Sparse local month starts. A rolling year may include two partial months.
    let monthlyAmounts: [Date: Decimal]
}

struct LedgerBillingSummary {
    enum State: String {
        case notDue, unconfirmed, paid, partiallyPaid, failed, retrying, skipped, voided
        case refundPending, partiallyRefunded, refunded, refundRecorded, disputed

        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .notDue: return "尚未到期"
            case .unconfirmed: return "待确认"
            case .paid: return "已支付"
            case .partiallyPaid: return "部分支付"
            case .failed: return "扣款失败"
            case .retrying: return "重新扣款中"
            case .skipped: return "已跳过"
            case .voided: return "已作废"
            case .refundPending: return "退款处理中"
            case .partiallyRefunded: return "部分退款"
            case .refunded: return "已退款"
            case .refundRecorded: return "已记录退款"
            case .disputed: return "存在争议"
            }
        }

        fileprivate var isIssue: Bool { self == .failed || self == .retrying || self == .disputed || self == .refundPending }
        fileprivate var settled: Bool {
            self == .paid || self == .skipped || self == .voided || self == .refunded || self == .partiallyRefunded
        }
        fileprivate var isOpenReview: Bool {
            switch self {
            case .unconfirmed, .partiallyPaid, .failed, .retrying, .refundPending, .disputed: return true
            default: return false
            }
        }
    }

    let state: State
    let review: LedgerBillingReview?
    let dueDate: Date
    let quotedAmount: Decimal
    let currencyCode: String
    let paid: Decimal
    let refunded: Decimal

    fileprivate var isSettled: Bool {
        state.settled || (paid > 0 && paid >= quotedAmount)
    }

    // A review keeps its original dates for history, even after a payment
    // settles the bill or the review changes to a dispute or refund.
    fileprivate var pendingRetry: LedgerBillingReview? {
        guard !isSettled, let review = review, review.state.allowsRetry else { return nil }
        return review
    }
}

struct LedgerExpectedBill: Identifiable {
    let id: String
    let subscription: Subscription
    let date: Date
    let summary: LedgerBillingSummary
    let isScheduled: Bool

    var amount: Decimal { summary.quotedAmount }
    var currencyCode: String { summary.currencyCode }
    var isExcludedFromForecast: Bool { !isScheduled || summary.review?.state.blocksProjection == true }
}

struct SubscriptionLifecycleState {
    enum Phase: String {
        case scheduled, trial, active, paused, expired, terminated, cancelled, completed
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .scheduled: return "待生效"
            case .trial: return "免费试用"
            case .active: return "订阅中"
            case .paused: return "已暂停"
            case .expired: return "已到期"
            case .terminated: return "已终止"
            case .cancelled: return "已取消"
            case .completed: return "已完成"
            }
        }
    }

    enum Primary: String {
        case scheduled, trial, trialEnding, active, renewalSoon, renewalToday, renewalUnconfirmed, expiring, autoRenewOff
        case paused, expired, terminated, cancelled, completed, paymentIssue, graceEnding
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .scheduled: return "待生效"
            case .trial: return "免费试用"
            case .trialEnding: return "试用即将结束"
            case .active: return "订阅中"
            case .renewalSoon: return "即将续费"
            case .renewalToday: return "今日续费"
            case .renewalUnconfirmed: return "续费待确认"
            case .expiring: return "权益即将到期"
            case .autoRenewOff: return "已关闭自动续费"
            case .paused: return "已暂停"
            case .expired: return "已到期"
            case .terminated: return "已终止"
            case .cancelled: return "已取消"
            case .completed: return "已完成"
            case .paymentIssue: return "支付异常"
            case .graceEnding: return "宽限期即将结束"
            }
        }
    }

    enum FocusKind: String {
        case start, trialEnd, retry, graceEnd, charge, rightsEnd, terminated, resume
        var title: String { LedgerLocalization.text(titleKey) }

        var titleKey: String {
            switch self {
            case .start: return "预计生效"
            case .trialEnd: return "试用结束"
            case .retry: return "预计重试"
            case .graceEnd: return "宽限期结束"
            case .charge: return "预计扣费"
            case .rightsEnd: return "权益结束"
            case .terminated: return "终止日期"
            case .resume: return "预计恢复"
            }
        }
    }

    let phase: Phase
    let primary: Primary
    let renewalMode: SubscriptionLifecycle.RenewalMode
    let entitlement: SubscriptionLifecycle.Entitlement
    let verification: SubscriptionLifecycle.Verification
    let nextChargeDate: Date?
    let nextBillQuote: (amount: Decimal, currencyCode: String)?
    let focusDate: Date?
    let focusKind: FocusKind?
    let daysRemaining: Int?
    let trackingPaused: Bool
    let billing: LedgerBillingSummary?
    let retryDate: Date?
    let graceEndDate: Date?
    let trialBalancePreview: (date: Date, amount: Decimal, currencyCode: String)?

    var isActive: Bool { phase == .active || phase == .trial }

    var primaryTitle: String {
        if primary == .paymentIssue { return billing?.state.title ?? primary.title }
        if primary == .renewalUnconfirmed, billing?.state == .partiallyPaid {
            return LedgerBillingSummary.State.partiallyPaid.title
        }
        if primary == .expired && verification != .userConfirmed { return LedgerLocalization.text("预计已到期") }
        if primary == .autoRenewOff && renewalMode != .disabled { return renewalMode.title }
        if renewalMode == .notApplicable {
            switch primary {
            case .renewalToday: return LedgerLocalization.text("今日扣费")
            case .renewalSoon: return LedgerLocalization.text("即将扣费")
            case .renewalUnconfirmed: return LedgerLocalization.text("扣费待确认")
            default: break
            }
        }
        return primary.title
    }
    var warningTitle: String? {
        switch primary {
        case .paymentIssue, .graceEnding, .trialEnding, .renewalUnconfirmed, .renewalToday, .expiring, .renewalSoon:
            return primaryTitle
        default: return nil
        }
    }
}

extension Subscription {
    func lifecycleState(on date: Date = Date(), calendar: Calendar = LedgerCalendar.current,
                        billing: LedgerBillingSummary? = nil) -> SubscriptionLifecycleState {
        resolveLifecycle(on: date, calendar: calendar, billing: billing, nextCharge: nextRenewal(on: date, calendar: calendar))
    }

    fileprivate func resolveLifecycle(on date: Date, calendar: Calendar, billing: LedgerBillingSummary?, nextCharge: Date?,
                                      lookupBill: (Date) -> LedgerBillingSummary? = { _ in nil }) -> SubscriptionLifecycleState {
        typealias Phase = SubscriptionLifecycleState.Phase
        typealias Primary = SubscriptionLifecycleState.Primary
        typealias FocusKind = SubscriptionLifecycleState.FocusKind
        let today = calendar.startOfDay(for: date)
        let life = lifecycle
        let mode = renewalMode
        let end = life?.end?.date(in: calendar)
        let terminated = life?.termination?.date(in: calendar)
        let trialEnd = trialEnding(in: calendar)
        let start = self.start?.date(in: calendar)
        let trialStart = life?.trialStart?.date(in: calendar) ?? start
        func upcoming(_ date: Date?) -> Date? {
            date.flatMap { $0 >= today ? $0 : nil }
        }
        let pendingRetry = billing?.pendingRetry
        let retryDate = upcoming(pendingRetry?.retry?.date(in: calendar))
        let reviewGrace = pendingRetry?.graceEnd?.date(in: calendar)
        // A past date can still expire an entitlement, but must not obscure
        // an upcoming grace period recorded separately for the subscription.
        let grace = upcoming(reviewGrace) ?? life?.graceEnd?.date(in: calendar) ?? reviewGrace
        let possibleTrial = trialEnd.map { today <= $0 && (trialStart.map { $0 <= today } ?? true) } ?? false
        let rightsEnded = end.map { $0 <= today } ?? false
        let paused = isServicePaused(on: today, calendar: calendar)
        let billingIssue = billing?.state.isIssue == true
        let lead = reminderDays ?? 3

        func days(to target: Date?) -> Int? {
            target.flatMap { LedgerCalendar.civilDays(from: today, to: $0, calendar: calendar) }
        }
        func isNear(_ target: Date?) -> Bool {
            days(to: target).map { (0...lead).contains($0) } ?? false
        }

        let phase: Phase
        if terminated.map({ $0 <= today }) == true { phase = .terminated }
        else if status == .cancelled { phase = .cancelled }
        else if status == .completed { phase = .completed }
        else if let start = start, start > today, !possibleTrial { phase = .scheduled }
        else if life?.entitlement == .expired || (rightsEnded && mode.stopsRepeating) { phase = .expired }
        else if paused { phase = .paused }
        else if possibleTrial { phase = .trial }
        else { phase = .active }

        var entitlement = life?.entitlement ?? .unknown
        var verification = life?.verification ?? .unknown
        if entitlement == .grace && grace.map({ $0 < today }) == true {
            entitlement = .unknown
            verification = .unknown
        } else if entitlement == .unknown && (phase == .trial || (phase == .active && end.map { $0 > today } == true)) {
            entitlement = .valid
            verification = .dateEstimate
        }
        if phase == .expired && entitlement != .expired {
            entitlement = .expired
            verification = .dateEstimate
        } else if rightsEnded && entitlement == .valid && phase == .active {
            entitlement = .unknown
            verification = .unknown
        }

        func presentation() -> (Primary, FocusKind, Date?) {
            switch phase {
            case .terminated: return (.terminated, .terminated, terminated)
            case .cancelled: return (.cancelled, .rightsEnd, end)
            case .completed: return (.completed, .charge, nil)
            case .expired: return (.expired, .rightsEnd, end)
            case .scheduled: return (.scheduled, .start, start)
            case .paused, .trial, .active: break
            }
            if billingIssue {
                return retryDate == nil ? (.paymentIssue, .charge, billing?.dueDate) : (.paymentIssue, .retry, retryDate)
            }
            if entitlement == .grace && isNear(grace) { return (.graceEnding, .graceEnd, grace) }
            if phase == .trial && isNear(trialEnd) { return (.trialEnding, .trialEnd, trialEnd) }
            if let billing = billing, billing.state == .partiallyPaid, billing.dueDate <= today {
                if let retryDate = retryDate { return (.renewalUnconfirmed, .retry, retryDate) }
                return (.renewalUnconfirmed, .charge, billing.dueDate)
            }
            if let billing = billing, billing.state == .unconfirmed, billing.dueDate < today || billing.review != nil {
                return (.renewalUnconfirmed, .charge, billing.dueDate)
            }
            if nextCharge == today { return (.renewalToday, .charge, nextCharge) }
            if isNear(terminated ?? end) {
                return terminated == nil ? (.expiring, .rightsEnd, end) : (.expiring, .terminated, terminated)
            }
            if isNear(nextCharge) { return (.renewalSoon, .charge, nextCharge) }
            if phase == .paused { return (.paused, .resume, life?.resume?.date(in: calendar)) }
            if phase == .trial { return (.trial, .trialEnd, trialEnd) }
            if mode.stopsRepeating && cycle != .once { return (.autoRenewOff, .rightsEnd, end) }
            return nextCharge == nil ? (.active, .rightsEnd, end) : (.active, .charge, nextCharge)
        }

        let (primary, focusKind, focusDate) = presentation()
        // The focused bill may be a past installment while the next charge
        // already has a different review. Share that lookup with the trial.
        let nextBill = nextCharge.flatMap { billing?.dueDate == $0 ? billing : lookupBill($0) }
        let nextQuote = nextCharge.map { date in
            (amount: nextBill?.quotedAmount ?? price(on: date, calendar: calendar),
             currencyCode: nextBill?.currencyCode ?? currencyCode)
        }
        func trialBalance() -> (date: Date, amount: Decimal, currencyCode: String)? {
            guard phase == .trial, focusKind == .trialEnd, !mode.stopsRepeating,
                  let end = trialEnd, let due = nextCharge, due >= end else { return nil }
            guard let bill = nextBill, !bill.isSettled, !bill.state.isIssue, bill.quotedAmount > bill.paid else { return nil }
            return (due, bill.quotedAmount - bill.paid, bill.currencyCode)
        }
        return SubscriptionLifecycleState(phase: phase, primary: primary, renewalMode: mode,
                                          entitlement: entitlement, verification: verification, nextChargeDate: nextCharge,
                                          nextBillQuote: nextQuote,
                                          focusDate: focusDate, focusKind: focusDate == nil ? nil : focusKind,
                                          daysRemaining: days(to: focusDate), trackingPaused: isTrackingPaused, billing: billing,
                                          retryDate: retryDate, graceEndDate: upcoming(grace),
                                          trialBalancePreview: trialBalance())
    }
}

struct OrbitTimeline {
    let states: [UUID: SubscriptionLifecycleState]
    let outlook: LedgerMonthlyOutlook?

    init(snapshot: LedgerSnapshot, today: Date, calendar: Calendar = LedgerCalendar.current) {
        // Occurrences are scoped to a subscription. Index its history once to
        // avoid re-scanning the entire ledger for every face on the timeline.
        let payments = Dictionary(grouping: snapshot.payments, by: \.subscriptionID)
        let reviews = Dictionary(grouping: snapshot.billingReviews, by: \.subscriptionID)
        var results: [UUID: SubscriptionLifecycleState] = [:]
        for card in snapshot.subscriptions {
            let scoped = LedgerSnapshot(subscriptions: [card], payments: payments[card.id] ?? [],
                                        billingReviews: reviews[card.id] ?? [])
            results[card.id] = LedgerAnalytics.lifecycleState(for: card, in: scoped, on: today, calendar: calendar)
        }
        states = results
        outlook = LedgerAnalytics.month(snapshot, containing: today, calendar: calendar).map {
            LedgerMonthlyOutlook(month: $0, snapshot: snapshot, on: today, calendar: calendar)
        }
    }

    func ordered(_ records: [Subscription]) -> [Subscription] {
        func key(_ card: Subscription) -> (Int, Date) {
            guard let state = states[card.id], let date = state.focusDate else { return (2, .distantFuture) }
            switch state.primary {
            case .paymentIssue, .graceEnding, .renewalUnconfirmed: return (0, date)
            case .expired, .terminated, .cancelled, .completed: return (2, .distantFuture)
            default: return (1, date)
            }
        }
        // Swift's stable sort keeps the supplied order for matching dates and
        // all historical cards, including when a filtered subset is shown.
        return records.sorted { key($0) < key($1) }
    }
}

enum LedgerAnalytics {
    static func billingSummary(for subscription: Subscription, dueOn date: Date, in snapshot: LedgerSnapshot,
                               on today: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> LedgerBillingSummary {
        let dueDay = BillingDay(date, calendar: calendar)
        let dueDate = calendar.startOfDay(for: date)
        let through = calendar.startOfDay(for: today)
        let reviewID = LedgerBillingReview.identity(of: subscription.id, on: dueDay)
        let review = snapshot.billingReviews.first { $0.id == reviewID }
        let linked = snapshot.payments.filter { $0.subscriptionID == subscription.id && $0.billingDay == dueDay }
        return summarizeBill(for: subscription, on: dueDate, through: through, review: review, linked: linked, calendar: calendar)
    }

    private static func summarizeBill(for subscription: Subscription, on dueDate: Date, through asOf: Date,
                                      review: LedgerBillingReview?, linked: [LedgerPayment], calendar: Calendar) -> LedgerBillingSummary {
        let currency = review?.currencyCode ?? subscription.currencyCode
        let quotedAmount = review?.amount ?? subscription.price(on: dueDate, calendar: calendar)
        var paid: Decimal = 0
        var refunded: Decimal = 0
        var foundPayment = false
        for payment in linked where payment.currencyCode == currency {
            guard payment.transactionDate(in: calendar).map({ $0 <= asOf }) == true else { continue }
            if payment.kind == .paid {
                foundPayment = true
                paid += payment.amount
            } else {
                refunded += payment.amount
            }
        }

        let state: LedgerBillingSummary.State
        switch review?.state {
        case .skipped?: state = .skipped
        case .voided?: state = .voided
        case .disputed?: state = .disputed
        case .refundPending? where refunded == 0: state = .refundPending
        default:
            if refunded > 0 && paid > 0 { state = refunded >= paid ? .refunded : .partiallyRefunded }
            else if refunded > 0 { state = .refundRecorded }
            else if foundPayment && paid > 0 && paid < quotedAmount { state = .partiallyPaid }
            else if foundPayment && paid >= quotedAmount { state = .paid }
            else if review?.state == .retrying { state = .retrying }
            else if review?.state == .failed { state = .failed }
            else { state = dueDate > asOf ? .notDue : .unconfirmed }
        }
        return LedgerBillingSummary(state: state, review: review, dueDate: dueDate, quotedAmount: quotedAmount,
                                    currencyCode: currency, paid: paid, refunded: refunded)
    }

    static func isOccurrenceSettled(_ snapshot: LedgerSnapshot, subscription: Subscription, date: Date,
                                    asOf: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Bool {
        let bill = billingSummary(for: subscription, dueOn: date, in: snapshot, on: asOf, calendar: calendar)
        return bill.isSettled
    }

    // Include events even after the chosen reminder hour. An existing snooze
    // can still be valid when the original alert has already fired.
    static func reminderEvents(_ snapshot: LedgerSnapshot, from start: Date, through end: Date,
                               asOf now: Date, calendar: Calendar, clock: LedgerReminderClock = .preferred) -> [LedgerReminderEvent] {
        typealias Kind = LedgerReminderEvent.Kind
        let today = calendar.startOfDay(for: now)
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        guard first <= last else { return [] }
        var ledger = snapshot
        ledger.subscriptions = snapshot.subscriptions.filter {
            !$0.isTrackingPaused && $0.reminderDays != nil && $0.status != .cancelled && $0.status != .completed
        }
        guard !ledger.subscriptions.isEmpty else { return [] }
        let subscriptions = Dictionary(uniqueKeysWithValues: ledger.subscriptions.map { ($0.id, $0) })
        let index = billingIndex(ledger)
        var events: [String: LedgerReminderEvent] = [:]
        // An older bill can first be entered after its advance alert was due.
        // Use the review's creation time, not the current refresh time. Editing
        // a note or reopening the app must not cause a second reminder.
        var recorded: [String: Date] = [:]
        if ledger.billingReviews.contains(where: { $0.state.allowsRetry }) {
            for event in ledger.lifecycleEvents where event.kind == .reviewed && event.before == nil && event.after != nil {
                guard let day = event.effectiveDay else { continue }
                let key = LedgerBillingReview.identity(of: event.subscriptionID, on: day)
                guard let review = index.reviews[key], review.state.allowsRetry,
                      let timestamp = LedgerLifecycleEvent.timestampDate(event.recordedAt), timestamp <= now else { continue }
                recorded[key] = max(recorded[key] ?? timestamp, timestamp)
            }
        }

        func add(_ kind: Kind, _ plan: Subscription, _ date: Date?, review: LedgerBillingReview? = nil) {
            guard let date = date, (first...last).contains(date), var lead = plan.reminderDays else { return }
            if let termination = plan.lifecycle?.termination?.date(in: calendar), date >= termination { return }
            if kind != .charge && kind != .trial && plan.lifecycle?.entitlement == .expired,
               (plan.lifecycle?.end?.date(in: calendar) ?? .distantPast) <= today { return }
            let day = plan.id.uuidString + "." + BillingDay(date, calendar: calendar).isoString
            let id = day + "." + String(kind.rawValue) + (review.map { "." + $0.dateText } ?? "")
            if let review = review, lead > 0, let due = review.dueDay.date(in: calendar),
               let advance = clock.date(for: date, lead: lead, calendar: calendar),
               calendar.startOfDay(for: advance) <= due || advance <= (recorded[review.id] ?? .distantPast) {
                lead = 0
            }
            // One alert per service and day. Keep the highest-priority label,
            // but don't let a missed lead time swallow a short-notice retry.
            if let existing = events[day] {
                lead = min(existing.lead, lead)
                if existing.kind.rawValue > kind.rawValue || (existing.kind == kind && existing.id >= id) {
                    events[day]?.lead = lead
                    return
                }
            }
            events[day] = LedgerReminderEvent(id: id, name: plan.name, date: date, kind: kind, lead: lead, recordedAt: review.flatMap { recorded[$0.id] })
        }

        for event in scheduledEvents(ledger, from: first, through: last, calendar: calendar) {
            if event.kind == .trialEnd {
                add(.trial, event.subscription, event.date)
            } else {
                let id = reviewID(for: event.subscription, on: event.date, calendar: calendar)
                guard (index.reviews[id]?.state ?? .pending) == .pending,
                      outstandingCharge(for: event.subscription, dueOn: event.date, asOf: today,
                                        index: index, calendar: calendar) != nil else { continue }
                add(.charge, event.subscription, event.date)
            }
        }
        for plan in ledger.subscriptions {
            add(.entitlementEnd, plan, plan.lifecycle?.end?.date(in: calendar))
            add(.graceEnd, plan, plan.lifecycle?.graceEnd?.date(in: calendar))
        }
        for review in ledger.billingReviews where review.state.allowsRetry {
            guard let plan = subscriptions[review.subscriptionID], let due = review.dueDay.date(in: calendar),
                  outstandingCharge(for: plan, dueOn: due, asOf: today, index: index, calendar: calendar) != nil else { continue }
            add(.retry, plan, review.retry?.date(in: calendar), review: review)
            add(.graceEnd, plan, review.graceEnd?.date(in: calendar), review: review)
        }
        return Array(events.values)
    }

    // Derived bills can be rebuilt from the same civil dates without adding payment or review records.
    static func expectedBills(_ snapshot: LedgerSnapshot, from start: Date, through end: Date,
                              asOf: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> [LedgerExpectedBill] {
        buildExpectedBills(snapshot, from: start, through: end, asOf: asOf, includeEarlierOpenReviews: false, calendar: calendar)
    }

    static func backfilledBills(_ snapshot: LedgerSnapshot, asOf: Date = Date(), lookbackDays: Int = 365,
                                calendar: Calendar = LedgerCalendar.current) -> [LedgerExpectedBill] {
        let today = calendar.startOfDay(for: asOf)
        let days = min(366, max(1, lookbackDays))
        guard let start = calendar.date(byAdding: .day, value: 1 - days, to: today) else { return [] }
        return buildExpectedBills(snapshot, from: start, through: today, asOf: today, includeEarlierOpenReviews: true, calendar: calendar)
    }

    private typealias BillingIndex = (reviews: [String: LedgerBillingReview], linked: [String: [LedgerPayment]])

    private static func billingIndex(_ snapshot: LedgerSnapshot, for subscriptionID: UUID? = nil) -> BillingIndex {
        var reviews: [String: LedgerBillingReview] = [:]
        for review in snapshot.billingReviews where subscriptionID == nil || review.subscriptionID == subscriptionID {
            let id = review.id
            if reviews[id] == nil { reviews[id] = review }
        }
        var linked: [String: [LedgerPayment]] = [:]
        for payment in snapshot.payments where subscriptionID == nil || payment.subscriptionID == subscriptionID {
            guard let day = payment.billingDay else { continue }
            linked[LedgerBillingReview.identity(of: payment.subscriptionID, on: day), default: []].append(payment)
        }
        return (reviews, linked)
    }

    private static func outstandingCharge(
        for subscription: Subscription, dueOn date: Date, asOf today: Date, index: BillingIndex, calendar: Calendar
    ) -> (currencyCode: String, amount: Decimal)? {
        if index.reviews.isEmpty && index.linked.isEmpty {
            return (subscription.currencyCode, subscription.price(on: date, calendar: calendar))
        }
        let id = reviewID(for: subscription, on: date, calendar: calendar)
        let bill = summarizeBill(for: subscription, on: date, through: today, review: index.reviews[id],
                                 linked: index.linked[id] ?? [], calendar: calendar)
        guard !bill.isSettled else { return nil }
        return (bill.currencyCode, max(0, bill.quotedAmount - bill.paid))
    }

    private static func buildExpectedBills(_ snapshot: LedgerSnapshot, from start: Date, through end: Date, asOf: Date,
                                           includeEarlierOpenReviews: Bool, calendar: Calendar) -> [LedgerExpectedBill] {
        let firstDay = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        let today = calendar.startOfDay(for: asOf)
        guard firstDay <= lastDay else { return [] }

        let subscriptions = Dictionary(snapshot.subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let (reviews, linked) = billingIndex(snapshot)

        func bill(for subscription: Subscription, date: Date, id: String, scheduled: Bool) -> LedgerExpectedBill {
            let summary = summarizeBill(for: subscription, on: date, through: today, review: reviews[id],
                                        linked: linked[id] ?? [], calendar: calendar)
            return LedgerExpectedBill(id: id, subscription: subscription, date: date, summary: summary, isScheduled: scheduled)
        }

        var bills: [String: LedgerExpectedBill] = [:]
        for subscription in snapshot.subscriptions {
            for date in subscription.renewalDates(from: firstDay, through: lastDay, calendar: calendar) {
                let id = reviewID(for: subscription, on: date, calendar: calendar)
                bills[id] = bill(for: subscription, date: date, id: id, scheduled: true)
            }
        }
        for review in reviews.values where bills[review.id] == nil {
            guard let subscription = subscriptions[review.subscriptionID], let date = review.dueDay.date(in: calendar),
                  date <= lastDay, date >= firstDay || includeEarlierOpenReviews else { continue }
            let reviewed = bill(for: subscription, date: date, id: review.id, scheduled: false)
            if date >= firstDay || reviewed.summary.state.isOpenReview { bills[review.id] = reviewed }
        }
        if includeEarlierOpenReviews {
            // A linked installment is evidence of an open bill even without a
            // review. Only carry a balance forward if that due day still exists.
            for (id, payments) in linked where reviews[id] == nil && bills[id] == nil {
                // Skip date conversion for ordinary full payments. A partial
                // balance requires at least one smaller payment in this currency.
                guard let payment = payments.first, let day = payment.billingDay,
                      let subscription = subscriptions[payment.subscriptionID],
                      payments.contains(where: {
                          $0.kind == .paid && $0.currencyCode == subscription.currencyCode
                              && $0.amount > 0 && $0.amount < subscription.price(on: day)
                      }),
                      let date = day.date(in: calendar), date < firstDay else { continue }
                let earlier = bill(for: subscription, date: date, id: id, scheduled: true)
                guard earlier.summary.state == .partiallyPaid,
                      subscription.nextRenewal(on: date, calendar: calendar) == date else { continue }
                bills[id] = earlier
            }
        }

        return bills.values.sorted { left, right in
            if left.date != right.date { return left.date < right.date }
            return left.id < right.id
        }
    }

    static func lifecycleState(for subscription: Subscription, in snapshot: LedgerSnapshot, on date: Date = Date(),
                               calendar: Calendar = LedgerCalendar.current) -> SubscriptionLifecycleState {
        let today = calendar.startOfDay(for: date)
        // A long review history should cost one ledger scan, not one per bill.
        let index = billingIndex(snapshot, for: subscription.id)
        let skipped = Set(index.reviews.compactMap { $0.value.state.blocksProjection ? $0.key : nil })
        let recentStart = calendar.date(byAdding: .day, value: -30, to: today) ?? today
        // Reuse the settlement pass. A partial payment on an annual bill
        // must not disappear just because the 30-day forecast window moved.
        var earlierPartial: LedgerBillingSummary?
        let settled = settledOccurrenceIDs(in: index, for: [subscription], on: today, calendar: calendar) { summary in
            guard summary.review == nil, summary.dueDate < recentStart,
                  earlierPartial.map({ $0.dueDate < summary.dueDate }) ?? true,
                  subscription.nextRenewal(on: summary.dueDate, calendar: calendar) == summary.dueDate else { return }
            earlierPartial = summary
        }
        let next = nextProjectedRenewal(for: subscription, on: today, excluding: skipped.union(settled), calendar: calendar)
        func bill(on date: Date) -> LedgerBillingSummary {
            let id = reviewID(for: subscription, on: date, calendar: calendar)
            return summarizeBill(for: subscription, on: date, through: today, review: index.reviews[id],
                                 linked: index.linked[id] ?? [], calendar: calendar)
        }
        var bills = subscription.renewalDates(from: recentStart, through: today, calendar: calendar)
            .filter { index.reviews[reviewID(for: subscription, on: $0, calendar: calendar)] == nil }
            .map(bill)
        if let earlierPartial = earlierPartial { bills.append(earlierPartial) }
        for (id, review) in index.reviews where !review.state.blocksProjection {
            guard let due = review.dueDay.date(in: calendar), due <= today else { continue }
            bills.append(summarizeBill(for: subscription, on: due, through: today, review: review,
                                       linked: index.linked[id] ?? [], calendar: calendar))
        }
        // A later installment can be paid while an earlier one is still due.
        // Keep the closest live retry attached to its original bill.
        let retry = bills.compactMap { bill -> (date: Date, bill: LedgerBillingSummary)? in
            guard let date = bill.pendingRetry?.retry?.date(in: calendar), date >= today else { return nil }
            return (date, bill)
        }.min { $0.date == $1.date ? $0.bill.dueDate < $1.bill.dueDate : $0.date < $1.date }
        let issue = bills.filter { $0.state.isIssue }.max { $0.dueDate < $1.dueDate }
        let partial = bills.filter { $0.state == .partiallyPaid }.max { $0.dueDate < $1.dueDate }
        let latest = bills.max { $0.dueDate < $1.dueDate }
        let billing = retry?.bill ?? issue ?? partial ?? latest ?? next.map(bill)
        return subscription.resolveLifecycle(on: today, calendar: calendar, billing: billing, nextCharge: next, lookupBill: bill)
    }

    private static func reviewID(for subscription: Subscription, on date: Date, calendar: Calendar) -> String {
        LedgerBillingReview.identity(of: subscription.id, on: BillingDay(date, calendar: calendar))
    }

    private static func excludedReviewIDs(in snapshot: LedgerSnapshot) -> Set<String> {
        Set(snapshot.billingReviews.lazy.filter { $0.state.blocksProjection }.map(\.id))
    }

    private static func settledOccurrenceIDs(in index: BillingIndex, for subscriptions: [Subscription],
                                             on today: Date, calendar: Calendar,
                                             onPartial: ((LedgerBillingSummary) -> Void)? = nil) -> Set<String> {
        guard !index.linked.isEmpty else { return [] }
        let byID = Dictionary(subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(index.linked.compactMap { id, payments in
            guard let payment = payments.first, let subscription = byID[payment.subscriptionID],
                  let due = payment.billingDay?.date(in: calendar) else { return nil }
            let summary = summarizeBill(for: subscription, on: due, through: today, review: index.reviews[id],
                                        linked: payments, calendar: calendar)
            if summary.state == .partiallyPaid { onPartial?(summary) }
            return summary.isSettled ? id : nil
        })
    }

    private static func nextProjectedRenewal(for subscription: Subscription, on date: Date, excluding excluded: Set<String>,
                                             calendar: Calendar) -> Date? {
        var next = subscription.nextRenewal(on: date, calendar: calendar)
        while let charge = next, excluded.contains(reviewID(for: subscription, on: charge, calendar: calendar)) {
            guard let dayAfter = calendar.date(byAdding: .day, value: 1, to: charge),
                  let following = subscription.nextRenewal(on: dayAfter, calendar: calendar), following > charge else { return nil }
            next = following
        }
        return next
    }

    static func upcoming(
        _ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current,
        includingSettled: Bool = false
    ) -> [UpcomingRenewal] {
        let today = calendar.startOfDay(for: date)
        var excluded = excludedReviewIDs(in: snapshot)
        if !includingSettled && !snapshot.payments.isEmpty {
            excluded.formUnion(settledOccurrenceIDs(in: billingIndex(snapshot), for: snapshot.subscriptions,
                                                    on: today, calendar: calendar))
        }
        return snapshot.subscriptions.compactMap { subscription in
            guard let next = nextProjectedRenewal(for: subscription, on: today, excluding: excluded, calendar: calendar) else { return nil }
            return UpcomingRenewal(subscription: subscription, date: next, isOverdue: next < today, calendar: calendar)
        }.sorted(by: sortsBefore)
    }

    static func renewals(
        _ snapshot: LedgerSnapshot, from start: Date, through end: Date, calendar: Calendar = LedgerCalendar.current
    ) -> [UpcomingRenewal] {
        let skipped = excludedReviewIDs(in: snapshot)
        return snapshot.subscriptions.flatMap { subscription in
            subscription.renewalDates(from: start, through: end, calendar: calendar).compactMap { date -> UpcomingRenewal? in
                guard !skipped.contains(reviewID(for: subscription, on: date, calendar: calendar)) else { return nil }
                return UpcomingRenewal(subscription: subscription, date: date, isOverdue: false, calendar: calendar)
            }
        }.sorted(by: sortsBefore)
    }

    static func expenses(for charges: [UpcomingRenewal]) -> [String: Decimal] {
        charges.reduce(into: [:]) { totals, renewal in
            totals[renewal.subscription.currencyCode, default: 0] += renewal.planAmount
        }
    }

    static func actualExpenses(
        _ snapshot: LedgerSnapshot, from start: Date, through end: Date, calendar: Calendar = LedgerCalendar.current
    ) -> [String: LedgerActualAmounts] {
        let firstDay = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        guard firstDay <= lastDay else { return [:] }

        var totals: [String: LedgerActualAmounts] = [:]
        for payment in snapshot.payments {
            guard let date = payment.transactionDate(in: calendar), (firstDay...lastDay).contains(date) else { continue }
            totals[payment.currencyCode, default: LedgerActualAmounts()].record(payment)
        }
        return totals
    }

    static func scheduledEvents(
        _ snapshot: LedgerSnapshot, from start: Date, through end: Date, calendar: Calendar = LedgerCalendar.current
    ) -> [LedgerCalendarEvent] {
        let firstDay = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end)
        guard firstDay <= lastDay else { return [] }

        var events: [LedgerCalendarEvent] = []
        let skipped = excludedReviewIDs(in: snapshot)
        for subscription in snapshot.subscriptions {
            let dates = subscription.renewalDates(from: firstDay, through: lastDay, calendar: calendar)
            events.append(contentsOf: dates.compactMap {
                guard !skipped.contains(reviewID(for: subscription, on: $0, calendar: calendar)) else { return nil }
                return LedgerCalendarEvent(subscription: subscription, date: $0, kind: .charge, calendar: calendar)
            })
            if let trial = subscription.trialEnding(in: calendar), (firstDay...lastDay).contains(trial),
               subscription.shouldProjectTrial(trial, calendar: calendar) {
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
            totals[event.subscription.currencyCode, default: 0] += event.planAmount
        }
        return LedgerMonth(interval: interval, events: events, totals: totals)
    }

    private static func rollingYearEnd(from today: Date, calendar: Calendar) -> Date? {
        guard let anniversary = calendar.date(byAdding: .month, value: 12, to: today) else { return nil }
        return calendar.startOfDay(for: anniversary).addingTimeInterval(-1)
    }

    // Preview only the unpaid portions of recurring charges already on the ledger's schedule.
    static func savingsOptions(
        _ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> [LedgerSavingsOption] {
        struct Projection {
            let first: Date
            var count = 0
            var planReduction = Decimal.zero
            var months: [Date: Decimal] = [:]
        }

        let today = calendar.startOfDay(for: date)
        guard let currentMonth = calendar.dateInterval(of: .month, for: today)?.start,
              let end = rollingYearEnd(from: today, calendar: calendar) else { return [] }
        let index = billingIndex(snapshot)
        var options: [LedgerSavingsOption] = []
        for subscription in snapshot.subscriptions where !subscription.renewalMode.stopsRepeating {
            var projections: [String: Projection] = [:]
            for due in subscription.renewalDates(from: today, through: end, calendar: calendar) {
                guard let charge = outstandingCharge(for: subscription, dueOn: due, asOf: today, index: index, calendar: calendar),
                      charge.amount > 0, let month = calendar.dateInterval(of: .month, for: due)?.start else { continue }
                projections[charge.currencyCode, default: Projection(first: due)].count += 1
                projections[charge.currencyCode, default: Projection(first: due)].months[month, default: 0] += charge.amount
                // Overview budgets use scheduled prices. A bill's reviewed price
                // can be higher or denominated in another currency. Never remove
                // another plan's cost, or the part of this bill already prepaid.
                if month == currentMonth && charge.currencyCode == subscription.currencyCode {
                    let plan = subscription.price(on: due, calendar: calendar)
                    projections[charge.currencyCode, default: Projection(first: due)].planReduction += min(plan, charge.amount)
                }
            }
            for code in projections.keys.sorted() {
                guard let projection = projections[code] else { continue }
                options.append(LedgerSavingsOption(
                    subscription: subscription, currencyCode: code, firstChargeDate: projection.first,
                    chargeCount: projection.count, nextTwelveMonths: projection.months.values.reduce(0, +),
                    remainingMonth: projection.months[currentMonth, default: 0],
                    planReduction: projection.planReduction, monthlyAmounts: projection.months
                ))
            }
        }
        return options
    }

    static func renewalWeek(
        _ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> LedgerRenewalWeek {
        let today = calendar.startOfDay(for: date)
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { calendar.startOfDay(for: $0) }
        let events = scheduledEvents(snapshot, from: today, through: dates.last ?? today, calendar: calendar)
        let items = outstandingEvents(snapshot, events: events, today: today, calendar: calendar)
        let grouped = Dictionary(grouping: items) { calendar.startOfDay(for: $0.event.date) }
        return LedgerRenewalWeek(days: dates.map { LedgerRenewalWeek.Day(date: $0, items: grouped[$0] ?? []) })
    }

    static func renewalYear(
        _ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> LedgerRenewalYear {
        let today = calendar.startOfDay(for: date)
        var intervals: [DateInterval] = []
        var cursor = today
        for _ in 0..<12 {
            guard let interval = calendar.dateInterval(of: .month, for: cursor) else { return LedgerRenewalYear(months: []) }
            intervals.append(interval)
            cursor = interval.end
        }
        let events = scheduledEvents(snapshot, from: today, through: cursor.addingTimeInterval(-1), calendar: calendar)
        // The schedule is already sorted by local day. Partition the reconciled
        // events in order without rescanning the ledger for each month.
        var pending = outstandingEvents(snapshot, events: events, today: today, calendar: calendar)[...]
        let months = intervals.map { interval in
            var days: [LedgerRenewalWeek.Day] = []
            while let first = pending.first, first.event.date < interval.end {
                let date = first.event.date
                let items = pending.prefix { $0.event.date == date }
                days.append(LedgerRenewalWeek.Day(date: date, items: Array(items)))
                pending.removeFirst(items.count)
            }
            return LedgerRenewalYear.Month(date: interval.start, days: days)
        }
        return LedgerRenewalYear(months: months)
    }

    // Reconcile the same balances for Overview, its category breakdown
    // and both renewal maps, regardless of their date range.
    static func outstandingEvents(
        _ snapshot: LedgerSnapshot, events: [LedgerCalendarEvent], today: Date, calendar: Calendar
    ) -> [LedgerRenewalWeek.Item] {
        let index = billingIndex(snapshot)
        return events.compactMap { event in
            if event.kind == .trialEnd { return LedgerRenewalWeek.Item(event: event, balance: nil) }
            guard let due = outstandingCharge(for: event.subscription, dueOn: event.date, asOf: today,
                                              index: index, calendar: calendar), due.amount > 0 else { return nil }
            return LedgerRenewalWeek.Item(event: event, balance: due)
        }
    }

    static func financeOverview(
        _ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current
    ) -> LedgerFinanceOverview? {
        let today = calendar.startOfDay(for: date)
        guard let current = month(snapshot, containing: today, calendar: calendar),
              let previous = month(snapshot, containing: current.interval.start.addingTimeInterval(-1), calendar: calendar),
              let yearEnd = rollingYearEnd(from: today, calendar: calendar),
              let weekEnd = calendar.date(byAdding: .day, value: 6, to: today) else { return nil }

        let trend: [LedgerMonthlyActual] = (-5...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .month, value: offset, to: current.interval.start),
                  let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
            let lastDay = min(today, interval.end.addingTimeInterval(-1))
            let actual = actualExpenses(snapshot, from: interval.start, through: lastDay, calendar: calendar)
            return LedgerMonthlyActual(interval: interval, amounts: actual)
        }
        let yearForecast = renewals(snapshot, from: today, through: yearEnd, calendar: calendar)
        let activeCount = snapshot.subscriptions.filter { $0.lifecycleState(on: today, calendar: calendar).isActive }.count
        // Share one pass over scheduled dates for the outstanding balance and the seven-day agenda.
        var events = current.events.filter { $0.date >= today }
        if weekEnd >= current.interval.end {
            events += scheduledEvents(snapshot, from: current.interval.end, through: weekEnd, calendar: calendar)
        }
        var remaining: [String: Decimal] = [:]
        var upcoming: [LedgerCalendarEvent] = []
        var balances: [String: (currencyCode: String, amount: Decimal)] = [:]
        for item in outstandingEvents(snapshot, events: events, today: today, calendar: calendar) {
            let event = item.event
            if let charge = item.balance {
                if event.date < current.interval.end {
                    remaining[charge.currencyCode, default: 0] += charge.amount
                }
                if event.date <= weekEnd { balances[event.id] = charge }
            }
            if event.date <= weekEnd { upcoming.append(event) }
        }
        return LedgerFinanceOverview(
            currentMonth: current, previousMonth: previous, currentMonthActual: trend.last?.amounts ?? [:],
            remainingMonth: remaining, nextTwelveMonths: expenses(for: yearForecast), recentMonthlyTrend: trend,
            activeCount: activeCount, upcomingWeek: upcoming, upcomingBalances: balances
        )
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
            let amount = isCharge ? NSDecimalNumber(decimal: event.planAmount).stringValue : ""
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

    static func totals(_ snapshot: LedgerSnapshot, on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> [CurrencyTotals] {
        var yearly: [String: Decimal] = [:]
        for subscription in snapshot.subscriptions {
            let candidate = subscription.nextRenewal(on: date, calendar: calendar)
            guard subscription.status == .active || candidate != nil else { continue }
            // Finite calendars and dated transitions have no fixed rate.
            // Count actual local charge dates in the coming year instead.
            if subscription.customSchedule != nil, !subscription.renewalMode.stopsRepeating,
               candidate != nil, let end = calendar.date(byAdding: .year, value: 1, to: calendar.startOfDay(for: date)) {
                let charges = subscription.renewalDates(from: date, through: calendar.startOfDay(for: end).addingTimeInterval(-1),
                                                       calendar: calendar)
                yearly[subscription.currencyCode, default: 0] += charges.reduce(Decimal.zero) {
                    $0 + subscription.price(on: $1, calendar: calendar)
                }
                continue
            }
            let chargesPerYear = subscription.renewalMode.stopsRepeating || candidate == nil ? 0 : subscription.cycle.chargesPerYear
            yearly[subscription.currencyCode, default: 0] += subscription.price(on: date, calendar: calendar) * chargesPerYear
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
    // A region-dependent "$" or "¥" cannot identify a charge in a mixed ledger.
    // Keep the user's number format, but make the currency mark unambiguous.
    private static let currencyMarks = [
        "USD": "$", "TWD": "NT$", "HKD": "HK$", "AUD": "A$", "CAD": "CA$",
        "NZD": "NZ$", "SGD": "S$", "BRL": "R$", "CNY": "¥", "JPY": "JP¥",
        "EUR": "€", "GBP": "£", "KRW": "₩", "INR": "₹", "RUB": "₽", "IDR": "Rp"
    ]

    static func csvCell(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
        let startsWithFormula = trimmed.unicodeScalars.first.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false
        let startsWithControl = value.unicodeScalars.first.map { "\t\r\n".unicodeScalars.contains($0) } ?? false
        let safe = (startsWithFormula || startsWithControl ? "'" : "") + value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func amount(_ value: Decimal, currencyCode: String, locale: Locale = LedgerLocalization.locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.currencySymbol = currencyMarks[currencyCode] ?? currencyCode
        // The currency's minor unit can override the formatter's fractional digit limit.
        // Keep its locale-specific pattern and explicitly allow additional ledger precision.
        if let positive = formatter.positiveFormat {
            let negative = formatter.negativeFormat
            formatter.positiveFormat = currencyPatternWithLedgerPrecision(positive)
            if let negative = negative, negative != positive {
                formatter.negativeFormat = currencyPatternWithLedgerPrecision(negative)
            }
        } else {
            formatter.maximumFractionDigits = 4
        }
        let number = NSDecimalNumber(decimal: value)
        return formatter.string(from: number) ?? "\(currencyCode) \(number.stringValue)"
    }

    private static func currencyPatternWithLedgerPrecision(_ pattern: String) -> String {
        guard let number = pattern.range(of: #"[0#,]*0(?:\.[0#]+)?"#, options: .regularExpression) else { return pattern }
        let fractionCount = pattern[number].split(separator: ".", maxSplits: 1).dropFirst().first?.count ?? 0
        guard fractionCount < 4 else { return pattern }
        var result = pattern
        let separator = fractionCount == 0 ? "." : ""
        result.insert(contentsOf: separator + String(repeating: "#", count: 4 - fractionCount), at: number.upperBound)
        return result
    }
}
