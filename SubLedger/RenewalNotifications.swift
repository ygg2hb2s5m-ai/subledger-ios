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
                guard let snapshot = snapshot else { return }
                let authorized = Self.canDeliver(status)
                guard authorized || status == .denied else { return }

                let task = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    let desired = authorized ? self.requests(for: snapshot, privateReminders: privateReminders) : []
                    self.center.getPendingNotificationRequests { pending in
                        DispatchQueue.main.async {
                            guard self.revision == currentRevision else { return }
                            self.planning = nil
                            self.updatePending(pending, to: desired)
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

    private func requests(for snapshot: LedgerSnapshot, privateReminders: Bool) -> [UNNotificationRequest] {
        let calendar = LedgerCalendar.current
        let now = Date()
        let horizon = calendar.date(byAdding: .month, value: 24, to: now) ?? now
        var schedules: [Schedule] = []
        for subscription in snapshot.subscriptions where subscription.status == .active {
            guard let lead = subscription.reminderDays else { continue }
            let dates = subscription.renewalDates(from: now, through: horizon, calendar: calendar)
            let trial = subscription.trialEndDate
            for date in dates {
                let isTrial = trial.map { calendar.isDate($0, inSameDayAs: date) } ?? false
                if let schedule = schedule(for: subscription, chargeDate: date, lead: lead, trial: isTrial, now: now, calendar: calendar) {
                    schedules.append(schedule)
                }
            }
            if let trial = trial, trial <= horizon, !dates.contains(where: { calendar.isDate($0, inSameDayAs: trial) }),
               let schedule = schedule(for: subscription, chargeDate: trial, lead: lead, trial: true, now: now, calendar: calendar) {
                schedules.append(schedule)
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        return schedules.sorted {
            if $0.reminderDate == $1.reminderDate { return $0.id < $1.id }
            return $0.reminderDate < $1.reminderDate
        }.prefix(60).map { scheduled in
            let content = UNMutableNotificationContent()
            if privateReminders {
                content.title = "订阅提醒"
                content.body = "打开订阅账本查看提醒详情。"
            } else {
                content.title = scheduled.isTrial ? "试用结束提醒" : "订阅续费提醒"
                let event = scheduled.isTrial ? "试用结束" : "预计扣费"
                content.body = "\(scheduled.name) · \(formatter.string(from: scheduled.chargeDate))\(event)"
            }
            content.sound = .default
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: scheduled.reminderDate)
            components.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            return UNNotificationRequest(identifier: scheduled.id, content: content, trigger: trigger)
        }
    }

    private func schedule(
        for subscription: Subscription, chargeDate: Date, lead: Int, trial: Bool, now: Date, calendar: Calendar
    ) -> Schedule? {
        guard let reminderDate = Self.preferredReminderDate(for: chargeDate, lead: lead, calendar: calendar),
              reminderDate > now else { return nil }
        let timestamp = Int(reminderDate.timeIntervalSince1970)
        let eventDay = Int(calendar.startOfDay(for: chargeDate).timeIntervalSince1970)
        let id = "\(prefix)\(subscription.id.uuidString).\(eventDay).\(timestamp)"
        return Schedule(id: id, name: subscription.name, chargeDate: chargeDate, reminderDate: reminderDate, isTrial: trial)
    }

    private struct Schedule {
        let id: String
        let name: String
        let chargeDate: Date
        let reminderDate: Date
        let isTrial: Bool
    }
}
