import Foundation

enum LedgerActionKind: String, CaseIterable, Identifiable {
    case trialEnding, billUnconfirmed, paymentIssue, budgetExceeded, missingDetails, backupIssue

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trialEnding: return LedgerLocalization.text("试用即将结束")
        case .billUnconfirmed: return LedgerLocalization.text("账单待核对")
        case .paymentIssue: return LedgerLocalization.text("支付异常")
        case .budgetExceeded: return LedgerLocalization.text("预算预计超支")
        case .missingDetails: return LedgerLocalization.text("订阅资料待补充")
        case .backupIssue: return LedgerLocalization.text("备份异常")
        }
    }

    var symbol: String {
        switch self {
        case .trialEnding: return "hourglass"
        case .billUnconfirmed: return "doc.text"
        case .paymentIssue: return "exclamationmark.circle"
        case .budgetExceeded: return "chart.bar"
        case .missingDetails: return "square.and.pencil"
        case .backupIssue: return "externaldrive"
        }
    }
}

struct LedgerActionDisposition: Codable, Equatable {
    enum Status: String, Codable {
        case handled, ignored, snoozed
    }

    var status: Status
    var date: String
    var until: String? = nil

    var hasValidDates: Bool {
        guard LedgerActionDates.isValid(date) else { return false }
        if status == .snoozed {
            guard let until = until else { return false }
            return LedgerActionDates.isValid(until) && until > date
        }
        return until == nil
    }
}

struct LedgerActionSettings: Codable, Equatable {
    var disabledKinds: [String]
    var trialLeadDays: Int?
    var billLookbackDays: Int?
    var dispositions: [String: LedgerActionDisposition]

    static let defaultTrialLeadDays = 7
    static let defaultBillLookbackDays = 30

    var trialWindow: Int { min(30, max(1, trialLeadDays ?? Self.defaultTrialLeadDays)) }
    var billWindow: Int { min(180, max(1, billLookbackDays ?? Self.defaultBillLookbackDays)) }
    var isEmpty: Bool {
        disabledKinds.isEmpty && trialLeadDays == nil && billLookbackDays == nil && dispositions.isEmpty
    }

    var hasValidPreferences: Bool {
        disabledKinds.count <= LedgerActionKind.allCases.count
            && dispositions.count <= 10_000
            && (trialLeadDays.map { (1...30).contains($0) } ?? true)
            && (billLookbackDays.map { (1...180).contains($0) } ?? true)
            && Set(disabledKinds).count == disabledKinds.count
            && disabledKinds.allSatisfy { LedgerActionKind(rawValue: $0) != nil }
            && dispositions.allSatisfy { Self.validTaskID($0.key) && $0.value.hasValidDates }
    }

    private static func validTaskID(_ id: String) -> Bool {
        guard id.utf8.count <= 160, id.rangeOfCharacter(from: CharacterSet(charactersIn: "\r\n\t")) == nil,
              let separator = id.firstIndex(of: ":"), LedgerActionKind(rawValue: String(id[..<separator])) != nil else { return false }
        let key = id[id.index(after: separator)...]
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(disabledKinds: [String] = [], trialLeadDays: Int? = nil, billLookbackDays: Int? = nil,
         dispositions: [String: LedgerActionDisposition] = [:]) {
        self.disabledKinds = disabledKinds
        self.trialLeadDays = trialLeadDays
        self.billLookbackDays = billLookbackDays
        self.dispositions = dispositions
    }

    private enum CodingKeys: String, CodingKey { case disabledKinds, trialLeadDays, billLookbackDays, dispositions }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        disabledKinds = try values.decodeIfPresent([String].self, forKey: .disabledKinds) ?? []
        trialLeadDays = try values.decodeIfPresent(Int.self, forKey: .trialLeadDays)
        billLookbackDays = try values.decodeIfPresent(Int.self, forKey: .billLookbackDays)
        dispositions = try values.decodeIfPresent([String: LedgerActionDisposition].self, forKey: .dispositions) ?? [:]
    }

    func isEnabled(_ kind: LedgerActionKind) -> Bool { !disabledKinds.contains(kind.rawValue) }

    mutating func setEnabled(_ enabled: Bool, for kind: LedgerActionKind) {
        var disabled = Set(disabledKinds)
        if enabled { disabled.remove(kind.rawValue) }
        else { disabled.insert(kind.rawValue) }
        disabledKinds = disabled.sorted()
    }
}

struct LedgerActionTask: Identifiable {
    enum Destination {
        case subscription(Subscription)
        case bill(Subscription, Date)
        case budget(String)
        case backup
    }

    enum Explanation {
        case text(String)
        case bill(state: LedgerBillingSummary.State, currency: String, amount: Decimal)
        case budget(currency: String, excess: Decimal)
    }

    let id: String
    let kind: LedgerActionKind
    let title: String
    let explanation: Explanation
    let date: Date?
    let destination: Destination

    var detail: String {
        switch explanation {
        case .text(let text): return text
        case let .bill(state, currency, amount):
            let quoted = LedgerFormatting.amount(amount, currencyCode: currency)
            return LedgerLocalization.format("%@ · 账单金额 %@", state.title, quoted)
        case let .budget(currency, excess):
            return LedgerLocalization.format("当月计划扣费预计超出 %@。", LedgerFormatting.amount(excess, currencyCode: currency))
        }
    }
}

struct LedgerDeferredAction: Identifiable {
    var id: String { task.id }
    let task: LedgerActionTask
    let dispositionKey: String
    let disposition: LedgerActionDisposition
}

struct LedgerActionOverview {
    var priority: [LedgerActionTask] = []
    var bills: [LedgerActionTask] = []
    var upcoming: [LedgerActionTask] = []
    var other: [LedgerActionTask] = []
    var deferred: [LedgerDeferredAction] = []
    var handledThisMonth = 0

    var pendingCount: Int { priority.count + bills.count + other.count }
    var visibleCount: Int { pendingCount + upcoming.count }
}

enum LedgerActionDates {
    static func key(_ date: Date, calendar: Calendar = LedgerCalendar.current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func isValid(_ key: String) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        if let utc = TimeZone(secondsFromGMT: 0) { calendar.timeZone = utc }
        return date(for: key, calendar: calendar) != nil
    }

    static func date(for key: String, calendar: Calendar = LedgerCalendar.current) -> Date? {
        let parts = key.split(separator: "-")
        guard key.utf8.count == 10, parts.count == 3, let year = Int(parts[0]), (1...9999).contains(year),
              let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              self.key(date, calendar: calendar) == key else { return nil }
        return calendar.startOfDay(for: date)
    }
}

enum LedgerActions {
    static func overview(_ snapshot: LedgerSnapshot, settings: LedgerActionSettings, backupIssue: String? = nil,
                         on date: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> LedgerActionOverview {
        let today = calendar.startOfDay(for: date)
        let dayKey = LedgerActionDates.key(today, calendar: calendar)
        let monthPrefix = String(dayKey.prefix(7)) + "-"
        var result = LedgerActionOverview()
        result.handledThisMonth = settings.dispositions.values.filter {
            $0.status == .handled && $0.date.hasPrefix(monthPrefix) && $0.date <= dayKey
        }.count

        let tasks = candidates(snapshot, settings: settings, backupIssue: backupIssue, today: today, calendar: calendar)
        var seen = Set<String>()
        for task in tasks where seen.insert(task.id).inserted {
            if let saved = activeDisposition(for: task, in: settings, day: dayKey) {
                result.deferred.append(LedgerDeferredAction(task: task, dispositionKey: saved.key, disposition: saved.value))
                continue
            }
            switch task.kind {
            case .paymentIssue, .budgetExceeded, .backupIssue:
                result.priority.append(task)
            case .trialEnding:
                if task.date == today { result.priority.append(task) }
                else { result.upcoming.append(task) }
            case .billUnconfirmed:
                result.bills.append(task)
            case .missingDetails:
                result.other.append(task)
            }
        }
        return result
    }

    private static func candidates(_ snapshot: LedgerSnapshot, settings: LedgerActionSettings, backupIssue: String?,
                                   today: Date, calendar: Calendar) -> [LedgerActionTask] {
        var tasks: [LedgerActionTask] = []

        if settings.isEnabled(.backupIssue), let issue = backupIssue, !issue.isEmpty {
            let key = LedgerActionDates.key(today, calendar: calendar)
            tasks.append(LedgerActionTask(id: "backupIssue:\(key)", kind: .backupIssue,
                                          title: LedgerLocalization.text("检查本地备份"), explanation: .text(issue), date: today, destination: .backup))
        }

        if settings.isEnabled(.paymentIssue) || settings.isEnabled(.billUnconfirmed) {
            let bills = LedgerAnalytics.backfilledBills(snapshot, asOf: today, lookbackDays: settings.billWindow, calendar: calendar)
            for bill in bills.sorted(by: { first, second in
                if first.date != second.date { return first.date > second.date }
                return first.id < second.id
            }) {
                if let task = billTask(bill, settings: settings, calendar: calendar) { tasks.append(task) }
            }
        }

        if settings.isEnabled(.trialEnding), let end = calendar.date(byAdding: .day, value: settings.trialWindow, to: today) {
            let events = LedgerAnalytics.scheduledEvents(snapshot, from: today, through: end, calendar: calendar)
            tasks += events.filter { $0.kind == .trialEnd }.map { event in
                let record = event.subscription
                return LedgerActionTask(id: taskID(.trialEnding, subscription: record, date: event.date, calendar: calendar),
                                        kind: .trialEnding, title: record.name, explanation: .text(LedgerLocalization.text("试用结束前可核对续费安排。")),
                                        date: event.date, destination: .subscription(record))
            }
        }

        if settings.isEnabled(.budgetExceeded), !snapshot.budgets.isEmpty,
           let month = LedgerAnalytics.month(snapshot, containing: today, calendar: calendar) {
            let outlook = LedgerMonthlyOutlook(month: month, snapshot: snapshot, on: today, calendar: calendar)
            let expected = outlook.originalAmounts
            let monthKey = LedgerActionDates.key(month.interval.start, calendar: calendar).prefix(7)
            for code in snapshot.budgets.keys.sorted() {
                guard let budget = snapshot.budgets[code], let forecast = expected[code], forecast > budget else { continue }
                tasks.append(LedgerActionTask(id: "budgetExceeded:\(code):\(monthKey)", kind: .budgetExceeded,
                                              title: LedgerLocalization.format("%@ 预算预计超支", code), explanation: .budget(currency: code, excess: forecast - budget),
                                              date: nil, destination: .budget(code)))
            }
        }

        if settings.isEnabled(.missingDetails) {
            for record in snapshot.subscriptions where !record.isArchived && record.renewalMode == .unknown {
                guard record.lifecycleState(on: today, calendar: calendar).isActive,
                      record.managementURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                tasks.append(LedgerActionTask(id: "missingDetails:\(record.id.uuidString.lowercased())", kind: .missingDetails,
                                              title: record.name, explanation: .text(LedgerLocalization.text("尚未记录续费方式和商家管理网址。")),
                                              date: nil, destination: .subscription(record)))
            }
        }
        return tasks
    }

    private static func billTask(_ bill: LedgerExpectedBill, settings: LedgerActionSettings,
                                 calendar: Calendar) -> LedgerActionTask? {
        let summary = bill.summary
        guard summary.quotedAmount > 0 || summary.review != nil else { return nil }
        let kind: LedgerActionKind
        switch summary.state {
        case .failed, .retrying, .disputed, .refundPending:
            kind = .paymentIssue
        case .unconfirmed, .partiallyPaid:
            kind = .billUnconfirmed
        default:
            return nil
        }
        guard settings.isEnabled(kind) else { return nil }
        let record = bill.subscription
        return LedgerActionTask(id: taskID(kind, subscription: record, date: bill.date, calendar: calendar), kind: kind,
                                title: record.name, explanation: .bill(state: summary.state, currency: summary.currencyCode, amount: summary.quotedAmount),
                                date: bill.date, destination: .bill(record, bill.date))
    }

    private static func taskID(_ kind: LedgerActionKind, subscription: Subscription, date: Date, calendar: Calendar) -> String {
        "\(kind.rawValue):\(subscription.id.uuidString.lowercased()):\(LedgerActionDates.key(date, calendar: calendar))"
    }

    private static func activeDisposition(for task: LedgerActionTask, in settings: LedgerActionSettings, day: String)
        -> (key: String, value: LedgerActionDisposition)? {
        if let direct = settings.dispositions[task.id], direct.date <= day {
            if direct.status != .snoozed || (direct.until.map { $0 > day } == true) {
                return (task.id, direct)
            }
        }

        if task.kind == .backupIssue,
           let carry = settings.dispositions.filter({ pair in
               pair.key.hasPrefix("backupIssue:") && pair.value.status == .snoozed && pair.value.date <= day
                   && pair.value.until.map { $0 > day } == true
           }).max(by: { ($0.value.until ?? "", $0.key) < ($1.value.until ?? "", $1.key) }) {
            return (carry.key, carry.value)
        }
        return nil
    }
}
