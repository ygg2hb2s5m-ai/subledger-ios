import Foundation

/// A civil day offset and a local wall-clock time. Nil inherits the global clock.
/// The legacy reminderDays field remains the earliest (largest) active lead.
struct ReminderStage: Codable, Hashable {
    var days: Int
    var minutes: Int? = nil
    static let limit = 4

    static func isValid(_ plan: Subscription) -> Bool {
        guard let stages = plan.reminderStages else {
            return plan.reminderDays.map { (0...30).contains($0) } ?? true
        }
        guard !stages.isEmpty, stages.count <= limit, stages.first?.days == plan.reminderDays else { return false }
        var previous = 31
        for stage in stages {
            guard (0..<previous).contains(stage.days), stage.minutes.map({ (0..<1440).contains($0) }) ?? true else {
                return false
            }
            previous = stage.days
        }
        return true
    }

    static func resolve(_ days: Int?, _ stages: [ReminderStage]?) -> [ReminderStage] {
        guard let days = days else { return [] }
        return stages ?? [ReminderStage(days: days)]
    }

    func clock(default fallback: LedgerReminderClock) -> LedgerReminderClock {
        guard let minutes = minutes else { return fallback }
        return LedgerReminderClock(minutes: minutes)
    }

    var identity: String {
        "s" + String(days) + "m" + (minutes.map(String.init) ?? "d")
    }
}

/// A regular alert, a snooze and a deep link all refer to this same stage.
/// No service name, price or other user-entered text is put in an identifier.
struct ReminderOccurrence {
    let id: String
    let name: String
    let date: Date
    let time: Date
    let kind: LedgerReminderEvent.Kind?
    let dueDate: Date?

    static func precedes(_ a: Self, _ b: Self) -> Bool {
        a.time == b.time ? a.id < b.id : a.time < b.time
    }
}

struct ReminderTimeline {
    // Four slots are intentionally left free for test notifications and snoozes.
    // Keeping a 65th candidate identifies the first alert waiting for capacity.
    static let systemLimit = 64
    static let regularLimit = 60
    static let candidateLimit = systemLimit + 1

    static func capacity(reserved: Int) -> Int {
        min(regularLimit, max(0, systemLimit - max(0, reserved)))
    }

    let eligible: [String: ReminderOccurrence]
    let upcoming: [ReminderOccurrence]

    init(_ ledger: LedgerSnapshot, now: Date, calendar: Calendar, clock: LedgerReminderClock) {
        var valid: [String: ReminderOccurrence] = [:]
        var next: [ReminderOccurrence] = []
        let today = calendar.startOfDay(for: now)
        var start = calendar.startOfDay(for: now.addingTimeInterval(-3600))
        let plans = Self.plans(in: ledger)
        // Stop early for dense schedules. Even a 30-day alert in the next
        // window cannot overtake the first unscheduled item once this holds.
        let horizon = calendar.date(byAdding: .month, value: 24, to: today) ?? today
        for offset in [37, 105, 245, 410, 740] where !plans.isEmpty && start <= horizon {
            let end = min(horizon, calendar.date(byAdding: .day, value: offset, to: today) ?? horizon)
            Self.visit(ledger, plans: plans, from: start, through: end, now: now,
                       calendar: calendar, clock: clock) { entry in
                // Only a previously-fired stage can have a live snooze or
                // delivered banner. Future stages are bounded independently.
                if entry.time <= now {
                    valid[entry.id] = entry
                } else if next.count < Self.candidateLimit || ReminderOccurrence.precedes(entry, next[next.count - 1]) {
                    let index = next.firstIndex { ReminderOccurrence.precedes(entry, $0) } ?? next.count
                    next.insert(entry, at: index)
                    if next.count > Self.candidateLimit { next.removeLast() }
                }
            }
            guard let following = calendar.date(byAdding: .day, value: 1, to: end), following > end else { break }
            start = following
            if next.count >= Self.candidateLimit, let last = next.last,
               let earliest = calendar.date(byAdding: .day, value: -30, to: following),
               last.time < calendar.startOfDay(for: earliest) { break }
        }
        for event in next { valid[event.id] = event }
        eligible = valid
        upcoming = next
    }

    /// A notification may arrive after a payment, edit, pause or device time
    /// zone change. Re-derive the exact stage using just one plan and day.
    static func current(_ key: String, in ledger: LedgerSnapshot, snoozing: Bool, allowOvernight: Bool,
                        now: Date = Date(), calendar: Calendar, clock: LedgerReminderClock) -> ReminderOccurrence? {
        let parts = key.split(separator: ".")
        let cutoff = calendar.startOfDay(for: now.addingTimeInterval(allowOvernight ? -3600 : 0))
        guard parts.count >= 3, let id = UUID(uuidString: String(parts[0])),
              let date = BillingDay(isoString: String(parts[1]))?.date(in: calendar), date >= cutoff,
              let plan = ledger.subscriptions.first(where: { $0.id == id }),
              !snoozing || LedgerReminderClock.canDefer(plan) else { return nil }
        let scoped = LedgerSnapshot(
            subscriptions: [plan],
            payments: ledger.payments.filter { $0.subscriptionID == id },
            billingReviews: ledger.billingReviews.filter { $0.subscriptionID == id },
            lifecycleEvents: ledger.lifecycleEvents.filter { $0.subscriptionID == id && $0.kind == .reviewed }
        )
        var match: ReminderOccurrence?
        visit(scoped, plans: plans(in: scoped), from: date, through: date, now: now,
              calendar: calendar, clock: clock) { entry in
            if entry.id == key { match = entry }
        }
        return match
    }

    private static func plans(in snapshot: LedgerSnapshot) -> [String: Subscription] {
        var plans: [String: Subscription] = [:]
        for plan in snapshot.subscriptions where plan.reminderDays != nil && !plan.isTrackingPaused
            && plan.status != .completed && plan.status != .cancelled && ReminderStage.isValid(plan) {
            plans[plan.id.uuidString] = plan
        }
        return plans
    }

    private static func visit(_ snapshot: LedgerSnapshot, plans: [String: Subscription],
                              from start: Date, through end: Date, now: Date, calendar: Calendar,
                              clock: LedgerReminderClock, deliver: (ReminderOccurrence) -> Void) {
        guard !plans.isEmpty else { return }
        let events = LedgerAnalytics.reminderEvents(snapshot, from: start, through: end, asOf: now,
                                                    calendar: calendar, clock: clock)
        for event in events {
            let parts = event.id.split(separator: ".")
            guard let first = parts.first, let plan = plans[String(first)] else { continue }
            let bill = parts.count == 4 ? BillingDay(isoString: String(parts[3]))?.date(in: calendar) : nil
            let due = event.kind == .charge ? event.date : bill
            guard let stages = plan.reminderStages else {
                if let time = clock.date(for: event.date, lead: event.lead, calendar: calendar) {
                    deliver(ReminderOccurrence(id: event.id, name: plan.name, date: event.date, time: time,
                                               kind: event.kind, dueDate: due))
                }
                continue
            }

            // An advance alert may predate the failed bill or its review.
            // Keep the valid stages. If every advance was impossible, fall
            // back to a single event-day reminder, never four at once.
            var any = false
            for stage in stages {
                let local = stage.clock(default: clock)
                guard let time = local.date(for: event.date, lead: stage.days, calendar: calendar) else { continue }
                if let bill = bill, stage.days > 0,
                   calendar.startOfDay(for: time) <= bill || time <= (event.recordedAt ?? .distantPast) { continue }
                any = true
                deliver(ReminderOccurrence(id: event.id + "." + stage.identity, name: plan.name, date: event.date,
                                           time: time, kind: event.kind, dueDate: due))
            }
            if !any, bill != nil, let stage = stages.last,
               let time = stage.clock(default: clock).date(for: event.date, lead: 0, calendar: calendar) {
                deliver(ReminderOccurrence(id: event.id + ".fallback" + stage.identity, name: plan.name,
                                           date: event.date, time: time, kind: event.kind, dueDate: due))
            }
        }

        // A cancellation follow-up is a check-in, not evidence of a charge.
        for plan in plans.values where plan.status == .active && plan.renewalMode == .pendingCancellation {
            guard let day = plan.advisory?.followUp, let date = day.date(in: calendar),
                  (start...end).contains(date),
                  let time = clock.date(for: date, lead: 0, calendar: calendar) else { continue }
            deliver(ReminderOccurrence(id: plan.id.uuidString + "." + day.isoString + ".check",
                                       name: plan.name, date: date, time: time, kind: nil, dueDate: nil))
        }
    }
}
