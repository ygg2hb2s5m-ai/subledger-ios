import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum ReminderTests {
    private static let defaultClock = LedgerReminderClock(minutes: 9 * 60)

    static func main() throws {
        for name in ["UTC", "Pacific/Kiritimati", "America/Los_Angeles", "Europe/Berlin", "Asia/Kathmandu", "America/Santiago"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: name)!
            try run(cal)
        }
        print("Reminder stage, queue, snooze and cancellation checks passed across six time zones")
    }

    private static func run(_ cal: Calendar) throws {
        func day(_ value: String) -> Date { BillingDay(isoString: value)!.date(in: cal)! }
        let now = day("2026-03-01")
        let due = day("2026-03-09")
        let stages = [ReminderStage(days: 7, minutes: 18 * 60 + 15), ReminderStage(days: 3),
                      ReminderStage(days: 1, minutes: 150), ReminderStage(days: 0, minutes: 0)]
        let item = Subscription(name: "Private fixture", amount: 13, currencyCode: "USD", cycle: .once,
                                renewalDate: due, reminderDays: 7, reminderStages: stages, calendar: cal)
        let snapshot = LedgerSnapshot(subscriptions: [item])
        let restored = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(snapshot))
        precondition(restored.subscriptions == [item])
        func timeline(_ ledger: LedgerSnapshot, at date: Date? = nil, minutes: Int = 540) -> ReminderTimeline {
            ReminderTimeline(ledger, now: date ?? now, calendar: cal, clock: LedgerReminderClock(minutes: minutes))
        }
        func current(_ id: String, _ ledger: LedgerSnapshot, at date: Date? = nil,
                     overnight: Bool = false) -> ReminderOccurrence? {
            ReminderTimeline.current(id, in: ledger, snoozing: true, allowOvernight: overnight,
                                     now: date ?? now, calendar: cal, clock: defaultClock)
        }
        let records = timeline(snapshot).upcoming
        precondition(records.count == 4 && Set(records.map(\.id)).count == 4)
        precondition(records.allSatisfy { !$0.id.contains(item.name) && $0.dueDate == due && current($0.id, snapshot)?.time == $0.time })
        precondition(records.map { BillingDay($0.time, calendar: cal).isoString } ==
                     ["2026-03-02", "2026-03-06", "2026-03-08", "2026-03-09"])
        precondition(records[3].time == due)
        let later = timeline(snapshot, minutes: 11 * 60).upcoming
        precondition(records[0].time == later[0].time && records[1].time < later[1].time && records[2].time == later[2].time)
        precondition(timeline(snapshot, at: records[1].time).upcoming.count == 2)
        if cal.timeZone.identifier == "America/Los_Angeles" {
            // 02:30 does not exist on the spring transition day.
            precondition(cal.component(.hour, from: records[2].time) == 3)
            var autumn = LedgerSnapshot(subscriptions: [
                Subscription(name: "Fall", amount: 13, cycle: .once, renewalDate: day("2026-11-02"),
                             reminderDays: 1, reminderStages: [ReminderStage(days: 1, minutes: 90)], calendar: cal)])
            let first = timeline(autumn).upcoming[0]
            precondition(first.time == day("2026-11-01").addingTimeInterval(90 * 60))
            precondition(timeline(autumn, at: first.time).upcoming.isEmpty)
            autumn.subscriptions[0].reminderStages = nil
            precondition(current(first.id, autumn) == nil)
        }
        var travel = Calendar(identifier: .gregorian)
        travel.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        let match = ReminderTimeline.current(records[0].id, in: snapshot, snoozing: true, allowOvernight: false,
                                             now: now, calendar: travel, clock: defaultClock)
        precondition(match.map { travel.component(.hour, from: $0.time) } == 18)
        let tomorrow = day("2026-03-10").addingTimeInterval(15 * 60)
        precondition(current(records[3].id, snapshot, at: tomorrow) == nil)
        precondition(current(records[3].id, snapshot, at: tomorrow, overnight: true) != nil)
        precondition(current(records[3].id, snapshot, at: tomorrow.addingTimeInterval(3600), overnight: true) == nil)

        for invalid in [[], [ReminderStage(days: 7, minutes: -1)], [ReminderStage(days: 7, minutes: 1440)],
                        [ReminderStage(days: 3)], [ReminderStage(days: 7), ReminderStage(days: 9)],
                        [ReminderStage(days: 7), ReminderStage(days: -1)], [stages[0], stages[0]], stages + [ReminderStage(days: 0)]] {
            var bad = item
            bad.reminderStages = invalid
            precondition(!ReminderStage.isValid(bad))
            do {
                try LedgerValidation.validate(bad)
                preconditionFailure("Malformed reminder schedule accepted")
            } catch {}
        }

        var changed = snapshot
        changed.subscriptions[0].reminderStages?[1].minutes = 550
        precondition(current(records[1].id, changed) == nil && current(records[2].id, changed) != nil)
        changed.subscriptions[0].reminderStages = nil
        let legacy = timeline(changed).upcoming
        precondition(legacy.count == 1 && legacy[0].id == item.id.uuidString + ".2026-03-09.0")
        precondition(current(legacy[0].id, snapshot) == nil)
        changed = snapshot
        changed.subscriptions[0].lifecycle = SubscriptionLifecycle(trackingPaused: true)
        precondition(timeline(changed).upcoming.isEmpty && current(records[3].id, changed) == nil)
        changed = snapshot
        changed.payments = [LedgerPayment(subscriptionID: item.id, subscriptionName: item.name, date: now,
                                          amount: 13, currencyCode: "USD", billingDate: due, calendar: cal)]
        precondition(timeline(changed).upcoming.isEmpty && current(records[2].id, changed) == nil)
        changed = snapshot
        changed.subscriptions[0] = Subscription(id: item.id, name: item.name, amount: item.amount, cycle: .once,
                                                renewalDate: due, reminderDays: 7, reminderStages: stages,
                                                trialEndDate: due, calendar: cal)
        let trial = timeline(changed).upcoming
        precondition(trial.count == 4 && trial.allSatisfy { $0.kind == .trial && $0.dueDate == nil })
        precondition(current(records[0].id, changed) == nil)

        var pending = Subscription(name: "Review", amount: 10, renewalDate: now,
                                   lifecycle: SubscriptionLifecycle(renewalMode: .pendingCancellation),
                                   advisory: SubscriptionAdvice(followUp: BillingDay(due, calendar: cal)), calendar: cal)
        let check = timeline(LedgerSnapshot(subscriptions: [pending])).upcoming.first { $0.kind == nil }
        precondition(check != nil && check?.dueDate == nil && check?.date == due)
        pending.advisory = nil
        precondition(current(check!.id, LedgerSnapshot(subscriptions: [pending])) == nil)

        let base = LedgerSnapshot(subscriptions: [
            Subscription(name: "Review retry", amount: 10, currencyCode: "USD", cycle: .once, renewalDate: now,
                         reminderDays: 7, reminderStages: Array(stages.prefix(2)), calendar: cal)])
        var retry = base
        retry.billingReviews = [LedgerBillingReview(subscriptionID: base.subscriptions[0].id, date: now, amount: 10,
                                                     currencyCode: "USD", state: .failed, retryOn: due, calendar: cal)]
        let entered = day("2026-03-07")
        retry.appendLifecycleEvents(from: base, on: entered)
        let delayed = timeline(retry, at: entered).upcoming
        precondition(delayed.count == 1 && delayed[0].kind == .retry && delayed[0].dueDate == now)
        precondition(current(delayed[0].id, retry, at: entered)?.dueDate == now)
        retry.billingReviews[0].state = .voided
        precondition(current(delayed[0].id, retry, at: entered) == nil)

        for count in 0...80 {
            precondition(ReminderTimeline.capacity(reserved: count) == min(60, max(0, 64 - count)))
        }
        let dense = Subscription(name: "Daily", amount: 15, cycle: .monthly, renewalDate: now,
                                 reminderDays: 30, reminderStages: [ReminderStage(days: 30, minutes: 540), ReminderStage(days: 0, minutes: 600)],
                                 customSchedule: LedgerCustomSchedule(kind: .dayInterval, interval: 1), calendar: cal)
        let queue = timeline(LedgerSnapshot(subscriptions: [dense])).upcoming
        precondition(queue.count == 65 && Set(queue.map(\.id)).count == 65)
        // Billing dates in the second planning window may alert before those
        // in the first window. Preserve exact interleaving across the cutoff.
        for i in queue.indices {
            let alert = queue[i]
            let deliveryDay = cal.date(byAdding: .day, value: i / 2, to: now)!
            precondition(cal.isDate(alert.time, inSameDayAs: deliveryDay))
            precondition(cal.component(.hour, from: alert.time) == (i.isMultiple(of: 2) ? 9 : 10))
        }
    }
}
