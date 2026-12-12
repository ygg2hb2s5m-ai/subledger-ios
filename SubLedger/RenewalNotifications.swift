import Foundation
import UserNotifications

final class RenewalNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "subledger.renewal."
    private let snoozePrefix = "subledger.later."
    private let category = "subledger.upcoming"
    private let reviewAction = "subledger.review"
    private let snoozeAction = "subledger.snooze"
    private var registeredLanguage: LedgerLanguage?
    var openSubscription: ((UUID) -> Void)?
    var canDefer: ((UUID) -> Bool)?
    private let planningQueue = DispatchQueue(label: "SubLedger.reminder-planning", qos: .utility)
    private var planning: DispatchWorkItem?
    private var revision = 0

    override init() {
        super.init()
        center.delegate = self
        registerActions()
    }

    private func registerActions() {
        let language = LedgerLocalization.current.language
        guard registeredLanguage != language else { return }
        registeredLanguage = language
        let review = UNNotificationAction(identifier: reviewAction, title: LedgerLocalization.text("查看订阅"),
                                          options: [.foreground, .authenticationRequired])
        let later = UNNotificationAction(identifier: snoozeAction, title: LedgerLocalization.text("一小时后提醒我"),
                                         options: [])
        center.setNotificationCategories([UNNotificationCategory(
            identifier: category, actions: [review, later], intentIdentifiers: [], options: []
        )])
    }

    private func subscriptionID(_ identifier: String) -> UUID? {
        for key in [prefix, snoozePrefix] where identifier.hasPrefix(key) {
            guard let raw = identifier.dropFirst(key.count).split(separator: ".").first else { return nil }
            return UUID(uuidString: String(raw))
        }
        return nil
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        guard let id = subscriptionID(response.notification.request.identifier) else {
            completionHandler()
            return
        }
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier, reviewAction:
            DispatchQueue.main.async { [weak self] in
                self?.openSubscription?(id)
                completionHandler()
            }
        case snoozeAction:
            // Always use private wording for a deferred reminder, even if the
            // original notification predates a change to the privacy setting.
            let content = UNMutableNotificationContent()
            hideDetails(in: content)
            content.categoryIdentifier = category
            content.sound = .default
            let request = UNNotificationRequest(identifier: snoozePrefix + id.uuidString, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false))
            center.getPendingNotificationRequests { [weak self] pending in
                DispatchQueue.main.async {
                    // A banner may outlive a deleted or paused subscription.
                    guard let self = self, self.canDefer?(id) == true else { completionHandler(); return }
                    if pending.count >= 64, !pending.contains(where: { $0.identifier == request.identifier }) {
                        // Make room by dropping the farthest regular reminder.
                        // It can be regenerated at the next schedule refresh.
                        let scheduled = pending.filter { $0.identifier.hasPrefix(self.prefix) }
                        let latest = scheduled.max { first, second in
                            let a = (first.trigger as? UNCalendarNotificationTrigger)?.dateComponents.date
                            let b = (second.trigger as? UNCalendarNotificationTrigger)?.dateComponents.date
                            return (a ?? .distantPast) < (b ?? .distantPast)
                        }
                        guard let latest = latest else { completionHandler(); return }
                        center.removePendingNotificationRequests(withIdentifiers: [latest.identifier])
                    }
                    center.add(request) { _ in completionHandler() }
                }
            }
        default:
            completionHandler()
        }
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
        registerActions()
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
                    let desired = authorized ? snapshot.map { self.requests(for: $0, privateReminders: privateReminders) } : []
                    let eligible = snapshot.map { ledger in
                        Set(ledger.subscriptions.lazy.filter(LedgerReminderClock.canDefer).map(\.id))
                    }
                    self.center.getPendingNotificationRequests { pending in
                        DispatchQueue.main.async {
                            guard self.revision == currentRevision else { return }
                            self.planning = nil
                            let later = pending.filter { $0.identifier.hasPrefix(self.snoozePrefix) }
                            let obsolete = later.filter { request in
                                guard authorized else { return true }
                                guard let eligible = eligible else { return false }
                                guard let id = self.subscriptionID(request.identifier) else { return true }
                                return !eligible.contains(id)
                            }
                            if !obsolete.isEmpty {
                                self.center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier))
                            }
                            let reserved = pending.filter { !$0.identifier.hasPrefix(self.prefix) }.count - obsolete.count
                            let slots = max(0, 64 - reserved)
                            self.updatePending(pending, to: Array((desired ?? self.redactedRequests(pending)).prefix(slots)))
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
        status == .authorized || status == .provisional || status == .ephemeral
    }

    static func preferredReminderDate(for date: Date, lead: Int, calendar: Calendar) -> Date? {
        LedgerReminderClock.preferred.date(for: date, lead: lead, calendar: calendar)
    }

    static var timeLabel: String {
        let date = preferredReminderDate(for: Date(timeIntervalSinceReferenceDate: 0), lead: 0,
                                         calendar: LedgerCalendar.current) ?? Date()
        return LedgerLocalization.date(date, dateStyle: .none, timeStyle: .short)
    }

    private func updatePending(_ pending: [UNNotificationRequest], to desired: [UNNotificationRequest]) {
        let current = Dictionary(uniqueKeysWithValues: pending.filter { $0.identifier.hasPrefix(prefix) }
            .map { ($0.identifier, $0) })
        let desiredIDs = Set(desired.map(\.identifier))
        let obsolete = current.keys.filter { !desiredIDs.contains($0) }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(obsolete)) }

        for request in desired {
            let existing = current[request.identifier]
            if existing?.content.title != request.content.title || existing?.content.body != request.content.body
                || existing?.content.categoryIdentifier != request.content.categoryIdentifier {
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
            content.categoryIdentifier = category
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
        let clock = LedgerReminderClock.preferred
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
                  let next = schedule(for: subscription, eventDate: date, lead: lead, kind: kind, now: now,
                                      calendar: calendar, clock: clock)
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
            content.categoryIdentifier = category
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
        for subscription: Subscription, eventDate: Date, lead: Int, kind: EventKind, now: Date, calendar: Calendar,
        clock: LedgerReminderClock
    ) -> Schedule? {
        guard let reminderDate = clock.date(for: eventDate, lead: lead, calendar: calendar),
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
