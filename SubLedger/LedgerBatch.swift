import Foundation

enum LedgerBatch {
    case archive(Bool)
    case category(SubscriptionCategory)
    case cover(String)
    case trackingPaused(Bool)
    case reminders(Int?, [ReminderStage]?)

    /// Apply only to unchanged rows. An unrelated edit need not block the batch.
    func applying(_ expected: [Subscription], to ledger: LedgerSnapshot) throws -> LedgerSnapshot {
        let before = Dictionary(expected.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard !before.isEmpty, before.count == expected.count else { throw mismatch }
        var result = ledger
        var count = 0
        for index in ledger.subscriptions.indices {
            var item = ledger.subscriptions[index]
            guard let saved = before[item.id] else { continue }
            guard saved == item else { throw mismatch }
            count += 1
            switch self {
            case .archive(let enabled): item.isArchived = enabled
            case .category(let category): item.category = category
            case .cover(let preset): item.appearance = CardAppearance(preset: preset)
            case .trackingPaused(let paused):
                var state = item.lifecycle ?? SubscriptionLifecycle()
                state.trackingPaused = paused ? true : nil
                item.lifecycle = state.isEmpty ? nil : state
            case .reminders(let days, let stages):
                item.reminderDays = days
                item.reminderStages = stages
            }
            try LedgerValidation.validate(item)
            result.subscriptions[index] = item
        }
        guard count == expected.count else { throw mismatch }
        return result
    }

    private var mismatch: LedgerIssue {
        LedgerIssue(featureText("A selected subscription changed. Reselect the cards and try again.",
                                "所选订阅已发生变化，请重新选择卡片。"))
    }
}
