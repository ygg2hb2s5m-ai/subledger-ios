import Combine
import Foundation
import UserNotifications

final class LedgerStore: ObservableObject {
    @Published private(set) var snapshot = LedgerSnapshot()
    @Published private(set) var loadError: String?
    @Published private(set) var damagedOriginal: LedgerDamagedOriginal?
    @Published private(set) var importRecovery: LedgerImportRecovery?
    @Published private(set) var authorizationStatus: UNAuthorizationStatus?
    @Published private(set) var notificationPlan: RenewalNotifications.PlanStatus?
    @Published private(set) var requestingNotifications = false
    @Published private(set) var backupIssue: String?
    @Published var reminderSubscription: RenewalNotifications.OpenTarget?

    var backupStorage: LedgerStorage { storage }

    var readableSnapshot: LedgerSnapshot? { loadError == nil ? snapshot : nil }

    var diagnostics: LedgerDiagnostics {
        LedgerDiagnostics(
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            snapshot: readableSnapshot,
            importUndoAvailable: importRecovery != nil,
            damagedOriginalAvailable: damagedOriginal != nil
        )
    }

    private let storage: LedgerStorage
    private let reminders = RenewalNotifications.shared
    private var checkingCheckpoints = false
    private var checkpointRefreshPending = false

    init(storage: LedgerStorage = LedgerStorage()) {
        self.storage = storage
        reminders.openSubscription = { [weak self] target in self?.reminderSubscription = target }
        reminders.snapshot = { [weak self] in self?.readableSnapshot }
        reminders.onPlan = { [weak self] plan in
            if self?.notificationPlan != plan { self?.notificationPlan = plan }
        }
        reminders.onDelivery = { [weak self] in self?.refreshNotifications() }
        reload()
    }

    func reload() {
        do {
            let ledger = try storage.loadWithRecovery()
            snapshot = ledger.snapshot
            importRecovery = ledger.recovery
            loadError = nil
        } catch {
            importRecovery = nil
            loadError = error.localizedDescription
        }
        damagedOriginal = storage.damagedOriginal(currentIsUnreadable: loadError != nil)
    }

    func save(_ subscription: Subscription) throws {
        try saveSubscription(subscription, reason: nil, preservesAppearance: false)
    }

    func saveLifecycle(_ subscription: Subscription, _ reason: String?) throws {
        try saveSubscription(subscription, reason: reason, preservesAppearance: true)
    }

    private func saveSubscription(_ subscription: Subscription, reason: String?, preservesAppearance: Bool) throws {
        let previous = snapshot.subscriptions.first { $0.id == subscription.id }
        var updated = snapshot
        if let index = updated.subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            var edited = subscription
            edited.archived = updated.subscriptions[index].archived
            edited.cardTheme = updated.subscriptions[index].cardTheme
            if preservesAppearance {
                edited.appearance = updated.subscriptions[index].appearance
                edited.family = updated.subscriptions[index].family
            }
            updated.subscriptions[index] = edited
        } else {
            updated.subscriptions.append(subscription)
        }
        if updated != snapshot { try apply(updated, reason: reason, editing: previous) }
        if subscription.status != .cancelled, subscription.status != .completed,
           subscription.reminderDays != nil, !subscription.isTrackingPaused,
           previous?.reminderDays != subscription.reminderDays || previous?.reminderStages != subscription.reminderStages
               || previous?.advisory?.followUp != subscription.advisory?.followUp || previous?.isTrackingPaused == true
               || previous?.status == .completed || previous?.status == .cancelled {
            requestNotificationAccess()
        }
    }

    func delete(_ id: UUID) throws {
        var updated = snapshot
        guard let index = updated.subscriptions.firstIndex(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        let removed = updated.subscriptions.remove(at: index)
        updated.recentlyDeleted.append(LedgerDeletedSubscription(subscription: removed, deletedOn: Date()))
        try apply(updated)
    }

    func restoreDeletedSubscription(_ id: UUID) throws {
        var updated = snapshot
        guard let index = updated.recentlyDeleted.firstIndex(where: { $0.id == id }),
              isRestorable(updated.recentlyDeleted[index]), !updated.subscriptions.contains(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        updated.subscriptions.append(updated.recentlyDeleted.remove(at: index).subscription)
        try apply(updated)
    }

    func purgeDeletedSubscription(_ id: UUID) throws {
        var updated = snapshot
        guard let index = updated.recentlyDeleted.firstIndex(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        updated.recentlyDeleted.remove(at: index)
        try apply(updated, updateReminders: false)
    }

    func setActionSettings(_ settings: LedgerActionSettings) throws {
        guard settings.hasValidPreferences else { throw StoreError.invalidActionSettings }
        var updated = snapshot
        updated.actionCenter = settings.isEmpty ? nil : settings
        if updated != snapshot { try apply(updated, updateReminders: false) }
    }

    func refreshAutomaticBackups() {
        if let error = loadError {
            backupIssue = error
            return
        }
        guard !checkingCheckpoints else {
            checkpointRefreshPending = true
            return
        }
        checkingCheckpoints = true
        let defaults = UserDefaults.standard
        let automatic = defaults.object(forKey: "automaticLedgerBackups") as? Bool ?? true
        let previousBuild = defaults.string(forKey: "lastLedgerStartupBuild")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let revision = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let currentBuild = version.isEmpty && revision.isEmpty ? nil : "\(version)+\(revision)"
        let storage = storage
        let retention = checkpointRetention
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let issue: String?
            do {
                try storage.checkpointOnStartup(automatic: automatic, retaining: retention,
                                                previousBuild: previousBuild, currentBuild: currentBuild)
                issue = nil
            } catch {
                issue = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.checkingCheckpoints = false
                self.backupIssue = self.loadError ?? issue
                if self.backupIssue == nil, let currentBuild = currentBuild {
                    UserDefaults.standard.set(currentBuild, forKey: "lastLedgerStartupBuild")
                }
                if self.checkpointRefreshPending {
                    self.checkpointRefreshPending = false
                    self.refreshAutomaticBackups()
                }
            }
        }
    }

    private var checkpointRetention: LedgerCheckpointRetention {
        LedgerCheckpointRetention(rawValue: UserDefaults.standard.integer(forKey: "ledgerBackupRetention")) ?? .fifteen
    }

    private func isRestorable(_ item: LedgerDeletedSubscription, asOf date: Date = Date()) -> Bool {
        let calendar = LedgerCalendar.current
        guard let deleted = item.date(in: calendar),
              let expiry = calendar.date(byAdding: .day, value: 30, to: deleted) else { return false }
        return calendar.startOfDay(for: date) < expiry
    }

    func moveCard(_ id: UUID, to target: UUID, startingOrder: [UUID]? = nil) throws {
        var updated = snapshot
        guard updated.moveCard(id, to: target, startingOrder: startingOrder) else {
            if startingOrder != nil { throw StoreError.changedSincePreview }
            return
        }
        if updated != snapshot { try apply(updated, updateReminders: false) }
    }

    func setArchived(_ id: UUID, _ archived: Bool) throws {
        var updated = snapshot
        guard let index = updated.subscriptions.firstIndex(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        guard updated.subscriptions[index].isArchived != archived else { return }
        updated.subscriptions[index].isArchived = archived
        try apply(updated, updateReminders: false)
    }

    func setCardAppearance(_ id: UUID, _ appearance: CardAppearance?) throws {
        var updated = snapshot
        guard let index = updated.subscriptions.firstIndex(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        guard updated.subscriptions[index].appearance != appearance else { return }
        updated.subscriptions[index].appearance = appearance
        try apply(updated, updateReminders: false)
    }

    func setTrackingPaused(_ id: UUID, _ paused: Bool) throws {
        guard var subscription = snapshot.subscriptions.first(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        guard subscription.isTrackingPaused != paused else { return }
        var lifecycle = subscription.lifecycle ?? SubscriptionLifecycle()
        lifecycle.trackingPaused = paused ? true : nil
        subscription.lifecycle = lifecycle.isEmpty ? nil : lifecycle
        try saveLifecycle(subscription, nil)
    }

    func applyBatch(_ change: LedgerBatch, selected: [Subscription]) throws {
        let updated = try change.applying(selected, to: snapshot)
        guard updated != snapshot else { return }
        try apply(updated)
        if case .reminders(let days, _) = change, days != nil { requestNotificationAccess() }
        if case .trackingPaused(false) = change, selected.contains(where: { $0.reminderDays != nil }) {
            requestNotificationAccess()
        }
    }

    func saveSettlements(_ changes: [UUID: LedgerPayment.Settlement], expected: [LedgerPayment]) throws {
        guard snapshot.payments == expected else { throw StoreError.changedSincePreview }
        var next = snapshot
        for index in next.payments.indices where next.payments[index].settlement == nil {
            if let value = changes[next.payments[index].id] {
                next.payments[index].settlement = value
                try LedgerValidation.validate(next.payments[index])
            }
        }
        if next != snapshot { try apply(next) }
    }

    func savePayment(_ payment: LedgerPayment) throws {
        var updated = snapshot
        if let index = updated.payments.firstIndex(where: { $0.id == payment.id }) {
            // A stale editor must not silently release an already recorded
            // refund. A standalone refund may be linked for the first time.
            if let source = updated.payments[index].refundOf, payment.refundOf != source {
                throw StoreError.changedSincePreview
            }
            updated.payments[index] = payment
        } else {
            updated.payments.append(payment)
        }
        if updated != snapshot { try apply(updated) }
    }

    func saveBillingReview(_ review: LedgerBillingReview) throws {
        var updated = snapshot
        if let index = updated.billingReviews.firstIndex(where: {
            $0.subscriptionID == review.subscriptionID && $0.date == review.date
        }) {
            updated.billingReviews[index] = review
        } else {
            updated.billingReviews.append(review)
        }
        if updated != snapshot { try apply(updated) }
    }

    func deleteBillingReview(_ review: LedgerBillingReview) throws {
        var updated = snapshot
        updated.billingReviews.removeAll { $0.subscriptionID == review.subscriptionID && $0.date == review.date }
        if updated != snapshot { try apply(updated) }
    }

    func deletePayment(_ id: UUID) throws {
        var updated = snapshot
        guard let index = updated.payments.firstIndex(where: { $0.id == id }) else {
            throw StoreError.paymentMissing
        }
        updated.payments.remove(at: index)
        try apply(updated)
    }

    func setBudget(_ amount: Decimal?, currencyCode: String) throws {
        var updated = snapshot
        updated.budgets[currencyCode] = amount
        try apply(updated, updateReminders: false)
    }

    func replaceWithBackup(_ backup: LedgerSnapshot, replacing expectedSnapshot: LedgerSnapshot?) throws {
        guard readableSnapshot == expectedSnapshot else { throw StoreError.changedSincePreview }
        do {
            let recovery = try storage.restoreBackup(backup, replacing: expectedSnapshot, checkpointRetention: checkpointRetention)
            snapshot = backup
            importRecovery = recovery
            loadError = nil
            damagedOriginal = storage.damagedOriginal(currentIsUnreadable: false)
        } catch {
            reload()
            refreshNotifications()
            throw error
        }
        refreshNotifications()
        refreshAutomaticBackups()
    }

    func undoImport(_ id: UUID, replacing expectedSnapshot: LedgerSnapshot) throws {
        guard importRecovery?.id == id, readableSnapshot == expectedSnapshot else {
            throw StoreError.changedSincePreview
        }
        do {
            snapshot = try storage.undoImport(id, replacing: expectedSnapshot)
            importRecovery = nil
        } catch {
            reload()
            refreshNotifications()
            throw error
        }
        refreshNotifications()
    }

    func refreshNotifications() {
        reminders.refresh(
            snapshot: loadError == nil ? snapshot : nil,
            privateReminders: UserDefaults.standard.bool(forKey: "privateReminders")
        ) { [weak self] status in
            if self?.authorizationStatus != status { self?.authorizationStatus = status }
        }
    }

    func requestNotificationAccess() {
        guard !requestingNotifications else { return }
        requestingNotifications = true
        reminders.requestAccess { [weak self] in
            self?.requestingNotifications = false
            self?.refreshNotifications()
        }
    }

    func sendTestNotification(completion: @escaping (Bool) -> Void) {
        reminders.sendTestNotification { [weak self] scheduled in
            if !scheduled { self?.refreshNotifications() }
            completion(scheduled)
        }
    }

    private func apply(_ updated: LedgerSnapshot, updateReminders: Bool = true, reason: String? = nil,
                       editing previous: Subscription? = nil) throws {
        guard loadError == nil else { throw StoreError.unreadable }
        var committed = updated
        let now = Date()
        committed.recentlyDeleted.removeAll { !isRestorable($0, asOf: now) }
        committed.appendLifecycleEvents(from: snapshot, on: now, reason: reason)
        // Preserve the historic quote without manufacturing a user review
        // or payment event. Both changes are committed in one atomic save.
        if let previous = previous { committed.preserveLinkedQuotes(from: previous, on: now) }
        do {
            try storage.save(committed, replacing: snapshot, discardingRecovery: importRecovery?.id,
                             checkpointRetention: checkpointRetention)
        } catch {
            let before = snapshot
            reload()
            if loadError != nil || snapshot != before { refreshNotifications() }
            throw error
        }
        snapshot = committed
        importRecovery = nil
        if updateReminders { refreshNotifications() }
    }

    private enum StoreError: LocalizedError {
        case unreadable
        case changedSincePreview
        case recordMissing
        case paymentMissing
        case invalidActionSettings

        var errorDescription: String? {
            switch self {
            case .unreadable: return LedgerLocalization.text("账本无法读取。请在设置中重试，或导入备份恢复账本。")
            case .changedSincePreview: return LedgerLocalization.text("确认前账本已发生变化，请重新查看当前账本。")
            case .recordMissing: return LedgerLocalization.text("找不到该订阅，请返回卡片后重试。")
            case .paymentMissing: return LedgerLocalization.text("找不到这笔支付记录。")
            case .invalidActionSettings: return LedgerLocalization.text("请检查待办规则和日期。")
            }
        }
    }
}
