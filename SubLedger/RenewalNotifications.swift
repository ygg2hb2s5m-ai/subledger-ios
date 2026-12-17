import BackgroundTasks
import Foundation
import UserNotifications

final class RenewalNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = RenewalNotifications()
    private static var refreshID: String { (Bundle.main.bundleIdentifier ?? "Orbidue") + ".reminders" }
    private var activeRefresh: BGAppRefreshTask?
    private let center = UNUserNotificationCenter.current()
    private let prefix = "subledger.renewal."
    private let snoozePrefix = "subledger.later."
    private let category = "subledger.upcoming"
    private let reviewAction = "subledger.review"
    private let snoozeAction = "subledger.snooze"
    private let shortSnooze = "subledger.quarterHour"
    private var registeredLanguage: LedgerLanguage?
    var openSubscription: ((OpenTarget) -> Void)?
    // Keep identity only while the app starts or an unsaved editor is open.
    // Resolve the bill against the latest ledger when the destination appears.
    struct OpenTarget {
        let id: UUID
        fileprivate let eventKey: String?
        fileprivate let deferred: Bool

        func billingDate(in snapshot: LedgerSnapshot, now: Date = Date(),
                         calendar: Calendar = LedgerCalendar.current) -> Date? {
            guard let key = eventKey, key.hasPrefix(id.uuidString + "."),
                  let event = ReminderTimeline.current(key, in: snapshot, snoozing: deferred,
                                                       allowOvernight: deferred, now: now,
                                                       calendar: calendar, clock: .preferred) else { return nil }
            return event.dueDate
        }
    }
    private let testID = "subledger.test"
    struct PlanStatus: Equatable {
        let nextBySubscription: [UUID: Date]
        let failedSubscriptions: Set<UUID>
        var scheduledCount = 0
        var lastScheduled: Date?
        var firstWaiting: Date?
        var quiet = false

        var next: Date? { nextBySubscription.values.min() }
        var failed: Bool { !failedSubscriptions.isEmpty }
    }
    var snapshot: (() -> LedgerSnapshot?)?
    var onPlan: ((PlanStatus?) -> Void)?
    var onDelivery: (() -> Void)?
    private let planningQueue = DispatchQueue(label: "SubLedger.reminder-planning", qos: .utility)
    private var planning: DispatchWorkItem?
    private var revision = 0
    private var pendingWrites = DispatchGroup()

    // Reading the pending queue is part of each edit. A serial dispatch queue
    // alone would release the next read while center.add was still in flight.
    // Wait asynchronously for the preceding edit, including all add callbacks.
    private func editPending(_ edit: @escaping ([UNNotificationRequest], @escaping () -> Void) -> Void) {
        DispatchQueue.main.async {
            let batch = DispatchGroup()
            batch.enter()
            self.pendingWrites.notify(queue: .main) {
                self.center.getPendingNotificationRequests { pending in
                    DispatchQueue.main.async { edit(pending) { batch.leave() } }
                }
            }
            self.pendingWrites = batch
        }
    }

    // A banner can outlive permission, and a test can wait behind a long
    // schedule refresh. Check again inside the serialized edit before either
    // action can reserve a slot or displace a regular alert.
    private func editAuthorized(onBlocked: @escaping () -> Void,
                                _ edit: @escaping ([UNNotificationRequest], @escaping () -> Void) -> Void) {
        editPending { pending, finished in
            self.center.getNotificationSettings { settings in
                DispatchQueue.main.async {
                    guard Self.canDeliver(settings.authorizationStatus) else {
                        finished()
                        onBlocked()
                        return
                    }
                    edit(pending, finished)
                }
            }
        }
    }

    override init() {
        super.init()
        center.delegate = self
        registerActions()
        #if DEBUG && targetEnvironment(simulator)
        let arguments = LedgerSimulatorSmoke.arguments
        if arguments.contains("--verify-smoke") && arguments.contains("--reminders-smoke") {
            verifySimulatorRequests()
        }
        #endif
    }

    // Register during app launch, even when iOS has not yet built a scene.
    // A refresh uses the current store when available, or a read-only load
    // on the planning queue. It never asks for notification authorization.
    static func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            shared.beginBackgroundRefresh(refresh)
        }
    }

    private func beginBackgroundRefresh(_ task: BGAppRefreshTask) {
        finishBackgroundRefresh(false)
        activeRefresh = task
        task.expirationHandler = { [weak self, weak task] in
            DispatchQueue.main.async {
                guard let self = self, let task = task, self.activeRefresh === task else { return }
                self.finishBackgroundRefresh(false)
            }
        }
        // Requeue before work starts so expiration does not stop future refills.
        scheduleRefill(waiting: nil)
        if snapshot != nil {
            refreshInBackground(snapshot?())
            return
        }
        planningQueue.async {
            let disk = try? LedgerStorage().load()
            DispatchQueue.main.async {
                guard self.activeRefresh === task else { return }
                if let readable = self.snapshot { self.refreshInBackground(readable()) }
                else { self.refreshInBackground(disk) }
            }
        }
    }

    private func refreshInBackground(_ ledger: LedgerSnapshot?) {
        guard let ledger = ledger else { finishBackgroundRefresh(false); return }
        refresh(snapshot: ledger, privateReminders: UserDefaults.standard.bool(forKey: "privateReminders")) { _ in }
    }

    private func finishBackgroundRefresh(_ success: Bool) {
        guard let task = activeRefresh else { return }
        activeRefresh = nil
        task.expirationHandler = nil
        task.setTaskCompleted(success: success)
    }

    private func scheduleRefill(waiting: Date?) {
        // Earliest start is advisory. iOS can delay or decline background work.
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        let delay = waiting.map { max(3600, min(24 * 3600, $0.timeIntervalSinceNow / 2)) } ?? 7 * 24 * 3600
        request.earliestBeginDate = Date().addingTimeInterval(delay)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func registerActions() {
        let language = LedgerLocalization.current.language
        guard registeredLanguage != language else { return }
        registeredLanguage = language
        let review = UNNotificationAction(identifier: reviewAction, title: LedgerLocalization.text("查看订阅"),
                                          options: [.foreground, .authenticationRequired])
        let later = UNNotificationAction(identifier: snoozeAction, title: LedgerLocalization.text("一小时后提醒我"),
                                         options: [])
        let soon = UNNotificationAction(identifier: shortSnooze,
                                        title: featureText("Remind me in 15 minutes", "15 分钟后提醒我"), options: [])
        center.setNotificationCategories([UNNotificationCategory(
            identifier: category, actions: [review, soon, later], intentIdentifiers: [], options: []
        )])
    }

    private func subscriptionID(_ identifier: String) -> UUID? {
        for key in [prefix, snoozePrefix] where identifier.hasPrefix(key) {
            guard let raw = identifier.dropFirst(key.count).split(separator: ".").first else { return nil }
            return UUID(uuidString: String(raw))
        }
        return nil
    }

    private func openTarget(for request: UNNotificationRequest) -> OpenTarget? {
        guard let id = subscriptionID(request.identifier) else { return nil }
        return OpenTarget(id: id, eventKey: eventKey(request), deferred: request.identifier.hasPrefix(snoozePrefix))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let source = response.notification.request
        guard let target = openTarget(for: source) else {
            completionHandler()
            return
        }
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier, reviewAction:
            DispatchQueue.main.async { [weak self] in
                self?.openSubscription?(target)
                completionHandler()
            }
        case shortSnooze, snoozeAction:
            let interval: TimeInterval = response.actionIdentifier == shortSnooze ? 900 : 3600
            guard let key = eventKey(source) else { completionHandler(); return }
            editAuthorized(onBlocked: completionHandler) { pending, finished in
                guard let ledger = self.snapshot?(),
                      self.matchesEvent(source, key: key, in: ledger, snoozing: true, allowOvernight: false) else {
                    finished()
                    completionHandler()
                    return
                }
                let identifier = self.snoozePrefix + key
                if pending.count >= 64, !pending.contains(where: { $0.identifier == identifier }) {
                    let regular = pending.filter { $0.identifier.hasPrefix(self.prefix) }
                    guard let latest = regular.max(by: {
                        (self.fireDate($0) ?? .distantPast) < (self.fireDate($1) ?? .distantPast)
                    }) else {
                        finished()
                        completionHandler()
                        return
                    }
                    center.removePendingNotificationRequests(withIdentifiers: [latest.identifier])
                }
                let content = UNMutableNotificationContent()
                self.hideDetails(in: content)
                content.categoryIdentifier = self.category
                content.sound = .default
                content.userInfo["deferredUntil"] = Date().addingTimeInterval(interval).timeIntervalSince1970
                let request = UNNotificationRequest(identifier: identifier, content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
                center.add(request) { _ in
                    finished()
                    DispatchQueue.main.async {
                        // Refill a displaced regular slot even if iOS rejected the snooze.
                        self.onDelivery?()
                        completionHandler()
                    }
                }
            }
        default:
            completionHandler()
        }
    }

    // The last part of a regular identifier is the scheduled timestamp. The
    // event key itself stays unchanged across repeated deferrals of the same stage.
    private func eventKey(_ request: UNNotificationRequest) -> String? {
        let id = request.identifier
        if id.hasPrefix(snoozePrefix) { return String(id.dropFirst(snoozePrefix.count)) }
        guard id.hasPrefix(prefix), let separator = id.lastIndex(of: ".") else { return nil }
        return String(id[..<separator].dropFirst(prefix.count))
    }

    private func fireDate(_ request: UNNotificationRequest) -> Date? {
        if request.identifier.hasPrefix(prefix) {
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return nil }
            let components = trigger.dateComponents
            return components.date ?? LedgerCalendar.current.date(from: components)
        }
        if request.identifier.hasPrefix(snoozePrefix), let time = request.content.userInfo["deferredUntil"] as? Double {
            return Date(timeIntervalSince1970: time)
        }
        return nil
    }

    private func hasCurrentName(_ content: UNNotificationContent, name: String) -> Bool {
        if content.userInfo["masked"] as? Bool == true { return true }
        // Use the last separator because a service name may include one.
        guard let separator = content.body.range(of: " · ", options: .backwards) else { return false }
        return content.body[..<separator.lowerBound] == name
    }

    private func canPresent(_ request: UNNotificationRequest, key: String, hidden: Bool,
                            ledger: LedgerSnapshot?) -> Bool {
        let masked = request.content.userInfo["masked"] as? Bool == true
        guard !hidden || masked else { return false }
        guard let ledger = ledger else { return masked }
        let deferred = request.identifier.hasPrefix(snoozePrefix)
        return matchesEvent(request, key: key, in: ledger, snoozing: deferred, allowOvernight: deferred)
    }

    private func matchesEvent(_ request: UNNotificationRequest, key: String, in ledger: LedgerSnapshot,
                              snoozing: Bool, allowOvernight: Bool) -> Bool {
        let calendar = LedgerCalendar.current
        let clock = LedgerReminderClock.preferred
        guard let event = ReminderTimeline.current(key, in: ledger, snoozing: snoozing,
                                                          allowOvernight: allowOvernight, calendar: calendar,
                                                          clock: clock) else { return false }
        return matchesEvent(request, event: event, calendar: calendar)
    }

    private func matchesEvent(_ request: UNNotificationRequest, event: ReminderOccurrence,
                              calendar: Calendar) -> Bool {
        guard hasCurrentName(request.content, name: event.name) else { return false }
        if request.identifier.hasPrefix(snoozePrefix) { return true }
        // The same event can be rescheduled while its old banner is in
        // flight. Compare civil components so a change of zone alone is safe.
        guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return false }
        let date = event.time
        let actual = trigger.dateComponents
        let expected = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return actual.year == expected.year && actual.month == expected.month && actual.day == expected.day
            && actual.hour == expected.hour && actual.minute == expected.minute
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let request = notification.request
        let options: UNNotificationPresentationOptions = [.banner, .list, .sound]
        guard let key = eventKey(request) else {
            completionHandler(options)
            // A pending test also consumes a slot while rebuilding a full queue.
            if request.identifier == testID { DispatchQueue.main.async { self.onDelivery?() } }
            return
        }
        DispatchQueue.main.async {
            let hidden = UserDefaults.standard.bool(forKey: "privateReminders")
            completionHandler(self.canPresent(request, key: key, hidden: hidden, ledger: self.snapshot?()) ? options : [])
            self.onDelivery?()
        }
    }

    func sendTestNotification(completion: @escaping (Bool) -> Void) {
        func finish(_ success: Bool) { DispatchQueue.main.async { completion(success) } }
        editAuthorized(onBlocked: { finish(false) }) { pending, finished in
            // A test must never displace a real alert.
            guard pending.count < 64, !pending.contains(where: { $0.identifier == self.testID }) else {
                finished()
                finish(false)
                return
            }
            self.center.add(self.testRequest()) { error in
                finished()
                finish(error == nil)
            }
        }
    }

    private func testRequest() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = LedgerLocalization.text("测试通知")
        content.body = LedgerLocalization.text("这是一条测试通知。你的订阅提醒时间没有改变。")
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        return UNNotificationRequest(identifier: testID, content: content, trigger: trigger)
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
                if !authorized || snapshot == nil { self.onPlan?(nil) }
                guard !authorized || snapshot != nil || privateReminders else {
                    self.finishBackgroundRefresh(false)
                    return
                }
                let quiet = settings.alertSetting != .enabled

                let task = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    let plan = authorized ? snapshot.map { self.plan(for: $0, privateReminders: privateReminders) } : nil
                    let deferrable = snapshot.map { Set($0.subscriptions.lazy.filter(LedgerReminderClock.canDefer).map(\.id)) }
                    self.editPending { pending, finished in
                        guard self.revision == currentRevision else { finished(); return }
                        self.planning = nil
                        let valid = plan?.eligible
                        let obsolete = pending.filter { request in
                            if request.identifier == self.testID { return !authorized }
                            guard request.identifier.hasPrefix(self.snoozePrefix) else { return false }
                            guard authorized else { return true }
                            guard let valid = valid else { return false }
                            guard let id = self.subscriptionID(request.identifier), deferrable?.contains(id) == true else { return true }
                            return valid[self.eventKey(request) ?? ""] == nil
                        }
                        if !obsolete.isEmpty {
                            self.center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier))
                        }
                        self.clearDelivered(authorized: authorized, hidden: privateReminders, plan: plan,
                                            revision: currentRevision)
                        guard authorized else {
                            let ids = pending.filter { $0.identifier.hasPrefix(self.prefix) }.map(\.identifier)
                            if !ids.isEmpty { self.center.removePendingNotificationRequests(withIdentifiers: ids) }
                            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
                            self.finishBackgroundRefresh(true)
                            finished()
                            return
                        }
                        let removed = Set(obsolete.map(\.identifier))
                        let reserved = pending.filter { !$0.identifier.hasPrefix(self.prefix) && !removed.contains($0.identifier) }
                        let selected = self.selectRequests(plan?.requests ?? self.redactedRequests(pending), reserving: reserved)
                        self.updatePending(pending, to: selected.requests, firstWaiting: selected.waiting, quiet: quiet,
                                           refill: plan?.refill, revision: currentRevision, finished: finished)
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

    private func clearDelivered(authorized: Bool, hidden: Bool, plan: Plan?, revision: Int) {
        center.getDeliveredNotifications { notifications in
            DispatchQueue.main.async {
                guard self.revision == revision else { return }
                let calendar = LedgerCalendar.current
                let obsolete = notifications.compactMap { notification -> String? in
                    let request = notification.request
                    guard let key = self.eventKey(request) else { return nil }
                    let exposed = hidden && request.content.userInfo["masked"] as? Bool != true
                    if !authorized || exposed { return request.identifier }
                    guard let plan = plan else { return nil }
                    guard let event = plan.eligible[key],
                          self.matchesEvent(request, event: event, calendar: calendar) else {
                        return request.identifier
                    }
                    return nil
                }
                if !obsolete.isEmpty { self.center.removeDeliveredNotifications(withIdentifiers: obsolete) }
            }
        }
    }

    private func selectRequests(_ candidates: [UNNotificationRequest], reserving reserved: [UNNotificationRequest])
        -> (requests: [UNNotificationRequest], waiting: Date?) {
        // Moving the clock after a snooze can put the original alert back
        // inside that hour. Keep the private snooze and fill the freed slot.
        var deferredUntil: [String: Date] = [:]
        for request in reserved where request.identifier.hasPrefix(snoozePrefix) {
            if let key = eventKey(request), let time = fireDate(request) { deferredUntil[key] = time }
        }
        let limit = ReminderTimeline.capacity(reserved: reserved.count)
        let remaining = candidates.filter { request in
            guard let key = eventKey(request), let deadline = deferredUntil[key],
                  let scheduled = fireDate(request) else { return true }
            return scheduled > deadline
        }
        return (Array(remaining.prefix(limit)), remaining.dropFirst(limit).first.flatMap(fireDate))
    }

    private func matches(_ existing: UNNotificationRequest?, _ desired: UNNotificationRequest) -> Bool {
        guard let existing = existing, let trigger = existing.trigger as? UNCalendarNotificationTrigger,
              !trigger.repeats, let date = fireDate(existing), date == fireDate(desired) else { return false }
        let saved = existing.content
        let wanted = desired.content
        return saved.title == wanted.title && saved.body == wanted.body &&
            saved.categoryIdentifier == wanted.categoryIdentifier &&
            (saved.userInfo["masked"] as? Bool == true) == (wanted.userInfo["masked"] as? Bool == true)
    }

    private func planStatus(for actual: [UNNotificationRequest], desired: [UNNotificationRequest], now: Date) -> PlanStatus {
        let accepted = Dictionary(uniqueKeysWithValues: actual.map { ($0.identifier, $0) })
        var failed = Set<UUID>()
        var next: [UUID: Date] = [:]
        var count = 0
        var latest: Date?
        func accept(_ id: UUID, _ time: Date) {
            count += 1
            latest = max(latest ?? time, time)
            next[id] = min(next[id] ?? time, time)
        }
        for request in desired {
            guard let id = subscriptionID(request.identifier), let time = fireDate(request), time > now else { continue }
            guard matches(accepted[request.identifier], request) else {
                failed.insert(id)
                continue
            }
            accept(id, time)
        }
        for request in actual where request.identifier.hasPrefix(snoozePrefix) {
            guard let id = subscriptionID(request.identifier), let time = fireDate(request), time > now else { continue }
            accept(id, time)
        }
        return PlanStatus(nextBySubscription: next, failedSubscriptions: failed,
                          scheduledCount: count, lastScheduled: latest)
    }

    private func updatePending(_ pending: [UNNotificationRequest], to desired: [UNNotificationRequest],
                               firstWaiting: Date?, quiet: Bool, refill: Bool?,
                               revision: Int, finished: @escaping () -> Void) {
        let current = Dictionary(uniqueKeysWithValues: pending.filter { $0.identifier.hasPrefix(prefix) }
            .map { ($0.identifier, $0) })
        let desiredIDs = Set(desired.map(\.identifier))
        let obsolete = current.keys.filter { !desiredIDs.contains($0) }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(obsolete)) }

        let writes = DispatchGroup()
        for request in desired {
            let existing = current[request.identifier]
            if !matches(existing, request) {
                if let existing = existing, existing.content.userInfo["masked"] as? Bool != true,
                   request.content.userInfo["masked"] as? Bool == true || existing.content.body != request.content.body {
                    // A failed replacement must not keep a former name visible.
                    center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                }
                writes.enter()
                center.add(request) { _ in writes.leave() }
            }
        }
        // Only report what iOS actually accepted. A test notification never
        // contributes to the next reminder time.
        writes.notify(queue: .main) {
            guard self.revision == revision else { finished(); return }
            self.center.getPendingNotificationRequests { actual in
                DispatchQueue.main.async {
                    defer { finished() }
                    guard self.revision == revision else { return }
                    var result = self.planStatus(for: actual, desired: desired, now: Date())
                    result.firstWaiting = firstWaiting
                    result.quiet = quiet
                    self.onPlan?(result)
                    if let refill = refill {
                        if refill {
                            self.scheduleRefill(waiting: result.failed ? Date() : firstWaiting)
                        } else {
                            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
                        }
                    }
                    self.finishBackgroundRefresh(!result.failed && refill != nil)
                }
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
        content.userInfo["masked"] = true
        content.title = LedgerLocalization.text("订阅提醒")
        content.body = LedgerLocalization.text("打开订阅账本查看提醒详情。")
    }

    private struct Plan {
        let eligible: [String: ReminderOccurrence]
        let requests: [UNNotificationRequest]
        let refill: Bool
    }

    private func plan(for snapshot: LedgerSnapshot, privateReminders: Bool) -> Plan {
        let calendar = LedgerCalendar.current
        let timeline = ReminderTimeline(snapshot, now: Date(), calendar: calendar, clock: .preferred)
        let formatter = DateFormatter()
        formatter.locale = LedgerLocalization.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        let requests = timeline.upcoming.map { event -> UNNotificationRequest in
            let time = event.time
            let content = UNMutableNotificationContent()
            content.categoryIdentifier = category
            if privateReminders {
                hideDetails(in: content)
            } else {
                content.title = event.kind.map { LedgerLocalization.format("%@提醒", $0.title) }
                    ?? featureText("Check cancellation", "核对取消进度")
                content.body = "\(event.name) · \(formatter.string(from: event.date))"
            }
            content.sound = .default
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
            components.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let id = prefix + event.id + "." + String(Int(time.timeIntervalSince1970))
            return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        }
        let refill = snapshot.subscriptions.contains { $0.reminderDays != nil && !$0.isTrackingPaused
            && $0.status != .cancelled && $0.status != .completed }
        return Plan(eligible: timeline.eligible, requests: requests, refill: refill)
    }

    #if DEBUG && targetEnvironment(simulator)
    private func regularRequests(_ candidates: [UNNotificationRequest],
                                 reserving reserved: [UNNotificationRequest]) -> [UNNotificationRequest] {
        selectRequests(candidates, reserving: reserved).requests
    }

    // Build real iOS triggers without asking for permission or sending a banner.
    private func verifySimulatorRequests() {
        let calendar = LedgerCalendar.current
        let day = calendar.startOfDay(for: Date())
        let due = calendar.date(byAdding: .day, value: 6, to: day)!
        let sample = Subscription(name: "Private fixture", amount: 15, cycle: .once, renewalDate: due, reminderDays: 2)
        var ledger = LedgerSnapshot(subscriptions: [sample])
        let normal = plan(for: ledger, privateReminders: false).requests
        let masked = plan(for: ledger, privateReminders: true).requests
        precondition(normal.count == 1 && masked.count == 1)
        let target = openTarget(for: masked[0])!
        precondition(target.id == sample.id && target.billingDate(in: ledger) == calendar.startOfDay(for: due))
        precondition(openTarget(for: testRequest()) == nil)
        precondition(normal[0].identifier == masked[0].identifier && normal[0].content.categoryIdentifier == category)
        precondition(normal[0].content.body.contains(sample.name) && !masked[0].content.body.contains(sample.name))
        let key = eventKey(normal[0])!
        precondition(canPresent(normal[0], key: key, hidden: false, ledger: ledger))
        precondition(!canPresent(normal[0], key: key, hidden: true, ledger: ledger))
        precondition(!canPresent(normal[0], key: key, hidden: false, ledger: nil))
        precondition(canPresent(masked[0], key: key, hidden: true, ledger: nil))
        var changed = ledger
        changed.subscriptions[0].name += " · Family"
        precondition(!canPresent(normal[0], key: key, hidden: false, ledger: changed))
        precondition(canPresent(masked[0], key: key, hidden: true, ledger: changed))
        let renamed = plan(for: changed, privateReminders: false).requests[0]
        precondition(canPresent(renamed, key: key, hidden: false, ledger: changed))
        precondition(!canPresent(renamed, key: key, hidden: false, ledger: ledger))
        changed = ledger
        changed.subscriptions[0].reminderDays = 1
        precondition(!canPresent(normal[0], key: key, hidden: false, ledger: changed))
        precondition(!canPresent(masked[0], key: key, hidden: true, ledger: changed))
        precondition(!matchesEvent(masked[0], key: key, in: changed, snoozing: true, allowOvernight: false))
        changed.subscriptions[0].renewalDate = day
        precondition(target.billingDate(in: changed) == nil)
        let trigger = normal[0].trigger as! UNCalendarNotificationTrigger
        let expected = LedgerReminderClock.preferred.date(for: due, lead: 2, calendar: calendar)!
        precondition(!trigger.repeats && calendar.isDate(trigger.nextTriggerDate()!, equalTo: expected, toGranularity: .minute))
        let test = testRequest()
        let timer = test.trigger as! UNTimeIntervalNotificationTrigger
        precondition(!timer.repeats && timer.timeInterval == 5 && test.content.categoryIdentifier.isEmpty)
        let accepted = planStatus(for: normal + [test], desired: normal, now: day)
        precondition(accepted.nextBySubscription == [sample.id: expected] && !accepted.failed)
        let missing = planStatus(for: [test], desired: normal, now: day)
        precondition(missing.next == nil && missing.failedSubscriptions == [sample.id])
        // An unchanged identifier does not prove the trigger or privacy state survived.
        var shifted = calendar.dateComponents([.year, .month, .day, .hour, .minute],
                                              from: expected.addingTimeInterval(86400))
        shifted.calendar = calendar
        let drifted = UNNotificationRequest(identifier: normal[0].identifier, content: normal[0].content,
            trigger: UNCalendarNotificationTrigger(dateMatching: shifted, repeats: false))
        let mismatch = planStatus(for: [drifted], desired: normal, now: day)
        precondition(mismatch.next == nil && mismatch.failedSubscriptions == [sample.id])
        let unmarked = UNMutableNotificationContent()
        unmarked.title = masked[0].content.title
        unmarked.body = masked[0].content.body
        unmarked.categoryIdentifier = category
        let noFlag = UNNotificationRequest(identifier: masked[0].identifier, content: unmarked, trigger: masked[0].trigger)
        precondition(!matches(noFlag, masked[0]))
        let many = (0..<64).map { index in
            UNNotificationRequest(identifier: prefix + String(index), content: normal[0].content, trigger: trigger)
        }
        let occupied = (0..<6).map { index in
            UNNotificationRequest(identifier: "other." + String(index), content: test.content, trigger: timer)
        }
        precondition(regularRequests(many, reserving: []).count == 60)
        precondition(selectRequests(many, reserving: []).waiting == expected)
        precondition(accepted.scheduledCount == 1 && accepted.lastScheduled == expected)
        var staged = ledger
        staged.subscriptions[0].reminderStages = [
            ReminderStage(days: 2, minutes: 7 * 60),
            ReminderStage(days: 1, minutes: 20 * 60),
            ReminderStage(days: 0)
        ]
        let alerts = plan(for: staged, privateReminders: false).requests
        precondition(alerts.count == 3 && Set(alerts.map(\.identifier)).count == 3)
        precondition(alerts.allSatisfy { openTarget(for: $0)?.billingDate(in: staged) == due })
        precondition(alerts.allSatisfy { canPresent($0, key: eventKey($0)!, hidden: false, ledger: staged) })
        precondition(alerts.allSatisfy { !canPresent($0, key: eventKey($0)!, hidden: false, ledger: ledger) })
        let times = alerts.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents.hour }
        precondition(times.count == 3 && times[0] == 7 && times[1] == 20)
        staged.subscriptions[0].reminderStages?.remove(at: 1)
        precondition(!matchesEvent(alerts[1], key: eventKey(alerts[1])!, in: staged, snoozing: true, allowOvernight: false))
        precondition(matchesEvent(alerts[2], key: eventKey(alerts[2])!, in: staged, snoozing: true, allowOvernight: false))
        precondition(regularRequests(many, reserving: occupied).count == 58)
        let identifier = snoozePrefix + key
        func deferred(until time: Date) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.userInfo["deferredUntil"] = time.timeIntervalSince1970
            return UNNotificationRequest(identifier: identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false))
        }
        let snooze = deferred(until: expected)
        precondition(openTarget(for: snooze)?.billingDate(in: ledger) == calendar.startOfDay(for: due))
        precondition(regularRequests(normal, reserving: [snooze]).isEmpty)
        precondition(regularRequests(normal, reserving: [deferred(until: expected.addingTimeInterval(60))]).isEmpty)
        precondition(regularRequests(normal, reserving: [deferred(until: expected.addingTimeInterval(-60))]).count == 1)
        precondition(planStatus(for: [snooze], desired: [], now: day).nextBySubscription == [sample.id: expected])
        ledger.payments = [LedgerPayment(subscriptionID: sample.id, subscriptionName: sample.name, date: day,
                                        amount: sample.amount, currencyCode: sample.currencyCode, billingDate: due)]
        precondition(plan(for: ledger, privateReminders: false).requests.isEmpty)
        precondition(!canPresent(normal[0], key: key, hidden: false, ledger: ledger))
        precondition(target.billingDate(in: ledger) == nil)
        ledger.payments[0].amount = 1
        precondition(target.billingDate(in: ledger) == calendar.startOfDay(for: due))

        // A retry and its grace deadline lead back to the original overdue
        // bill, while a trial on the very same day must never create one.
        let original = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -2, to: day)!)
        let grace = calendar.date(byAdding: .day, value: 2, to: due)!
        var failed = LedgerSnapshot(subscriptions: [sample])
        failed.subscriptions[0].renewalDate = original
        failed.billingReviews = [LedgerBillingReview(subscriptionID: sample.id, date: original, amount: 15,
                                                     currencyCode: sample.currencyCode, state: .failed,
                                                     retryOn: due, graceEndsOn: grace)]
        let notices = plan(for: failed, privateReminders: true).requests
        precondition(notices.count == 2 && notices.allSatisfy { openTarget(for: $0)?.billingDate(in: failed) == original })
        failed.billingReviews[0].state = .voided
        precondition(notices.allSatisfy { openTarget(for: $0)?.billingDate(in: failed) == nil })
        ledger.subscriptions[0].trialEndDate = due
        let trial = plan(for: ledger, privateReminders: false).requests
        precondition(trial.count == 1 && openTarget(for: trial[0])?.billingDate(in: ledger) == nil)
    }
    #endif
}
