import Combine
import Foundation
import UserNotifications

final class LedgerStore: ObservableObject {
    @Published private(set) var snapshot = LedgerSnapshot()
    @Published private(set) var loadError: String?
    @Published private(set) var authorizationStatus: UNAuthorizationStatus?
    @Published private(set) var requestingNotifications = false

    var readableSnapshot: LedgerSnapshot? { loadError == nil ? snapshot : nil }

    private let storage: LedgerStorage
    private let reminders = RenewalNotifications()

    init(storage: LedgerStorage = LedgerStorage()) {
        self.storage = storage
        reload()
    }

    func reload() {
        do {
            snapshot = try storage.load()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func save(_ subscription: Subscription) throws {
        let previous = snapshot.subscriptions.first { $0.id == subscription.id }
        var updated = snapshot
        if let index = updated.subscriptions.firstIndex(where: { $0.id == subscription.id }) {
            updated.subscriptions[index] = subscription
        } else {
            updated.subscriptions.append(subscription)
        }
        try apply(updated)
        if subscription.status == .active, subscription.reminderDays != nil,
           previous?.status != .active || previous?.reminderDays != subscription.reminderDays {
            requestNotificationAccess()
        }
    }

    func delete(_ id: UUID) throws {
        var updated = snapshot
        updated.subscriptions.removeAll { $0.id == id }
        try apply(updated)
    }

    func setBudget(_ amount: Decimal?, currencyCode: String) throws {
        var updated = snapshot
        updated.budgets[currencyCode] = amount
        try apply(updated)
    }

    func replaceWithBackup(_ backup: LedgerSnapshot, replacing expectedSnapshot: LedgerSnapshot?) throws {
        guard readableSnapshot == expectedSnapshot else { throw StoreError.changedSincePreview }
        try storage.save(backup)
        snapshot = backup
        loadError = nil
        refreshNotifications()
    }

    func refreshNotifications() {
        reminders.refresh(snapshot: loadError == nil ? snapshot : nil) { [weak self] status in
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

    private func apply(_ updated: LedgerSnapshot) throws {
        guard loadError == nil else { throw StoreError.unreadable }
        try storage.save(updated)
        snapshot = updated
        refreshNotifications()
    }

    private enum StoreError: LocalizedError {
        case unreadable
        case changedSincePreview

        var errorDescription: String? {
            switch self {
            case .unreadable: return "账本无法读取。请在设置中重试，或导入备份恢复账本。"
            case .changedSincePreview: return "确认前账本已发生变化。请重新打开备份查看最新数量。"
            }
        }
    }
}
