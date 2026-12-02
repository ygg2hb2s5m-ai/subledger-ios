import Combine
import Foundation
import UserNotifications

final class LedgerStore: ObservableObject {
    @Published private(set) var snapshot = LedgerSnapshot()
    @Published private(set) var loadError: String?
    @Published private(set) var damagedOriginal: LedgerDamagedOriginal?
    @Published private(set) var importRecovery: LedgerImportRecovery?
    @Published private(set) var authorizationStatus: UNAuthorizationStatus?
    @Published private(set) var requestingNotifications = false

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
    private let reminders = RenewalNotifications()

    init(storage: LedgerStorage = LedgerStorage()) {
        self.storage = storage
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
        try saveLifecycle(subscription, nil)
    }

    func saveLifecycle(_ subscription: Subscription, _ reason: String?) throws {
        let previous = snapshot.subscriptions.first { $0.id == subscription.id }
        var updated = snapshot
        if let index = updated.subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            var edited = subscription
            edited.archived = updated.subscriptions[index].archived
            edited.cardTheme = updated.subscriptions[index].cardTheme
            updated.subscriptions[index] = edited
        } else {
            updated.subscriptions.append(subscription)
        }
        if updated != snapshot { try apply(updated, reason: reason) }
        if subscription.status != .cancelled, subscription.reminderDays != nil, !subscription.isTrackingPaused,
           previous?.reminderDays != subscription.reminderDays || previous?.isTrackingPaused == true {
            requestNotificationAccess()
        }
    }

    func delete(_ id: UUID) throws {
        var updated = snapshot
        guard let index = updated.subscriptions.firstIndex(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        updated.subscriptions.remove(at: index)
        try apply(updated)
    }

    func moveCard(_ id: UUID, to target: UUID) throws {
        var updated = snapshot
        updated.moveCard(id, to: target)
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

    func setCardTheme(_ id: UUID, _ theme: SubscriptionCategory?) throws {
        var updated = snapshot
        guard let index = updated.subscriptions.firstIndex(where: { $0.id == id }) else {
            throw StoreError.recordMissing
        }
        guard updated.subscriptions[index].cardTheme != theme else { return }
        updated.subscriptions[index].cardTheme = theme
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

    func savePayment(_ payment: LedgerPayment) throws {
        var updated = snapshot
        if let index = updated.payments.firstIndex(where: { $0.id == payment.id }) {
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
        try apply(updated)
    }

    func replaceWithBackup(_ backup: LedgerSnapshot, replacing expectedSnapshot: LedgerSnapshot?) throws {
        guard readableSnapshot == expectedSnapshot else { throw StoreError.changedSincePreview }
        do {
            let recovery = try storage.restoreBackup(backup, replacing: expectedSnapshot)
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

    private func apply(_ updated: LedgerSnapshot, updateReminders: Bool = true, reason: String? = nil) throws {
        guard loadError == nil else { throw StoreError.unreadable }
        var committed = updated
        committed.appendLifecycleEvents(from: snapshot, reason: reason)
        try storage.save(committed, discardingRecovery: importRecovery?.id)
        snapshot = committed
        importRecovery = nil
        if updateReminders { refreshNotifications() }
    }

    private enum StoreError: LocalizedError {
        case unreadable
        case changedSincePreview
        case recordMissing
        case paymentMissing

        var errorDescription: String? {
            switch self {
            case .unreadable: return "账本无法读取。请在设置中重试，或导入备份恢复账本。"
            case .changedSincePreview: return "确认前账本已发生变化，请重新查看当前账本。"
            case .recordMissing: return "找不到该订阅，请返回卡片后重试。"
            case .paymentMissing: return "找不到这笔支付记录。"
            }
        }
    }
}
