import Foundation
import UserNotifications

final class RenewalNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "subledger.renewal."
    private let planningQueue = DispatchQueue(label: "SubLedger.reminder-planning", qos: .utility)
    private var planning: DispatchWorkItem?
    private var revision = 0

    override init() {
        super.init()
        center.delegate = self
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // Entry points and asynchronous completions use the main queue.
    func refresh(snapshot: LedgerSnapshot?, privateReminders: Bool, onStatus: @escaping (UNAuthorizationStatus) -> Void) {
        revision += 1
        planning?.cancel()
        planning = nil
        let currentRevision = revision
        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self = self, self.revision == currentRevision else { return }
                let status = settings.authorizationStatus
                onStatus(status)
                let authorized = Self.canDeliver(status)
                guard status == .denied || (authorized && (snapshot != nil || privateReminders)) else { return }

                let task = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    let desired = authorized
                        ? snapshot.map { self.requests(for: $0, privateReminders: privateReminders) }
                        : []
                    self.center.getPendingNotificationRequests { pending in
                        DispatchQueue.main.async {
                            guard self.revision == currentRevision else { return }
                            self.planning = nil
                            self.updatePending(pending, to: desired ?? self.redactedRequests(pending))
                        }
                    }
                }
                self.planning = task
                self.planningQueue.async(execute: task)
            }
        }
    }

    func requestAccess(onCompletion: @escaping () -> Void) {
        center.getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .notDetermined, let self = self else {
                DispatchQueue.main.async(execute: onCompletion)
                return
            }
            self.center.requestAuthorization(options: [.alert, .sound]) { _, _ in
                DispatchQueue.main.async(execute: onCompletion)
            }
        }
    }

    static func canDeliver(_ status: UNAuthorizationStatus) -> Bool {
        #if os(macOS)
        return status == .authorized || status == .provisional
        #else
        status == .authorized || status == .provisional || status == .ephemeral
        #endif
    }

    static func preferredReminderDate(for date: Date, lead: Int, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: -lead, to: date).flatMap {
            calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0)
        }
    }

    private func updatePending(_ pending: [UNNotificationRequest], to desired: [UNNotificationRequest]) {
        let current = Dictionary(uniqueKeysWithValues: pending.filter { $0.identifier.hasPrefix(prefix) }
            .map { ($0.identifier, $0) })
        let desiredIDs = Set(desired.map(\.identifier))
        let obsolete = current.keys.filter { !desiredIDs.contains($0) }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(obsolete)) }

        for request in desired {
            let existing = current[request.identifier]
            if existing?.content.title != request.content.title || existing?.content.body != request.content.body {
                center.add(request, withCompletionHandler: nil)
            }
        }
    }

    private func redactedRequests(_ pending: [UNNotificationRequest]) -> [UNNotificationRequest] {
        // Privacy still applies to the existing schedule while the ledger is unavailable.
        pending.compactMap { request in
            guard request.identifier.hasPrefix(prefix) else { return nil }
            let content = UNMutableNotificationContent()
            hideDetails(in: content)
            content.sound = request.content.sound
            return UNNotificationRequest(identifier: request.identifier, content: content, trigger: request.trigger)
        }
    }

    private func hideDetails(in content: UNMutableNotificationContent) {
        content.title = LedgerLocalization.text("订阅提醒")
        content.body = LedgerLocalization.text("打开订阅账本查看提醒详情。")
    }

    private func requests(for snapshot: LedgerSnapshot, privateReminders: Bool) -> [UNNotificationRequest] {
        let eligible = snapshot.subscriptions.filter { !$0.isTrackingPaused && $0.reminderDays != nil }
        guard !eligible.isEmpty else { return [] }
        var reminderSnapshot = snapshot
        reminderSnapshot.subscriptions = eligible
        let calendar = LedgerCalendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let horizon = calendar.date(byAdding: .month, value: 24, to: now) ?? now
        var schedules: [String: Schedule] = [:]
        let subscriptions = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0) })
        let linkedSubscriptions = Set(snapshot.payments.lazy.filter { $0.billingDate != nil }.map(\.subscriptionID))

        func settled(_ subscription: Subscription, on date: Date) -> Bool {
            linkedSubscriptions.contains(subscription.id)
                && LedgerAnalytics.isOccurrenceSettled(snapshot, subscription: subscription, date: date, asOf: now, calendar: calendar)
        }

        func add(_ kind: EventKind, for subscription: Subscription, on date: Date?) {
            guard let date = date, date >= today, date <= horizon,
                  let lead = subscription.reminderDays,
                  let next = schedule(for: subscription, eventDate: date, lead: lead, kind: kind, now: now, calendar: calendar)
            else { return }
            if let terminated = subscription.lifecycle?.terminatedOn, date >= terminated { return }
            if kind != .charge && kind != .trial {
                guard subscription.status != .completed, subscription.status != .cancelled else { return }
                if subscription.lifecycle?.entitlement == .expired,
                   (subscription.lifecycle?.endsOn ?? .distantPast) <= today { return }
            }
            if let existing = schedules[next.id], existing.kind.rawValue >= kind.rawValue { return }
            schedules[next.id] = next
        }

        for event in LedgerAnalytics.scheduledEvents(reminderSnapshot, from: today, through: horizon, calendar: calendar) {
            if event.kind == .trialEnd {
                add(.trial, for: event.subscription, on: event.date)
            } else if !settled(event.subscription, on: event.date) {
                add(.charge, for: event.subscription, on: event.date)
            }
        }
        for subscription in eligible where subscription.status != .cancelled {
            add(.entitlementEnd, for: subscription, on: subscription.lifecycle?.endsOn)
            add(.graceEnd, for: subscription, on: subscription.lifecycle?.graceEndsOn)
        }
        for review in snapshot.billingReviews where review.state == .failed || review.state == .retrying {
            guard let subscription = subscriptions[review.subscriptionID],
                  !settled(subscription, on: review.date)
            else { continue }
            add(.retry, for: subscription, on: review.retryOn)
            add(.graceEnd, for: subscription, on: review.graceEndsOn)
        }
        let formatter = DateFormatter()
        formatter.locale = LedgerLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        return schedules.values.sorted {
            if $0.reminderDate == $1.reminderDate { return $0.id < $1.id }
            return $0.reminderDate < $1.reminderDate
        }.prefix(60).map { scheduled in
            let content = UNMutableNotificationContent()
            if privateReminders {
                hideDetails(in: content)
            } else {
                content.title = LedgerLocalization.format("%@提醒", scheduled.kind.title)
                content.body = "\(scheduled.name) · \(formatter.string(from: scheduled.eventDate)) \(scheduled.kind.title)"
            }
            content.sound = .default
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: scheduled.reminderDate)
            components.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            return UNNotificationRequest(identifier: scheduled.id, content: content, trigger: trigger)
        }
    }

    private func schedule(
        for subscription: Subscription, eventDate: Date, lead: Int, kind: EventKind, now: Date, calendar: Calendar
    ) -> Schedule? {
        guard let reminderDate = Self.preferredReminderDate(for: eventDate, lead: lead, calendar: calendar),
              reminderDate > now else { return nil }
        let timestamp = Int(reminderDate.timeIntervalSince1970)
        let eventDay = Int(calendar.startOfDay(for: eventDate).timeIntervalSince1970)
        let id = "\(prefix)\(subscription.id.uuidString).\(eventDay).\(timestamp)"
        return Schedule(id: id, name: subscription.name, eventDate: eventDate, reminderDate: reminderDate, kind: kind)
    }

    private enum EventKind: Int {
        case charge, entitlementEnd, trial, retry, graceEnd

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

    private struct Schedule {
        let id: String
        let name: String
        let eventDate: Date
        let reminderDate: Date
        let kind: EventKind
    }
}
