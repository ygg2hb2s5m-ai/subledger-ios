import Foundation

/// Compare a complete validated local ledger with the last acknowledged copy
/// and the current remote head. A missing download is never an empty ledger.
enum LedgerCloudPlan: Equatable {
    case idle, aligned, upload, download, review

    static func decide(local: LedgerSnapshot, remote: LedgerSnapshot?,
                       ancestor: LedgerSnapshot?, previouslySynced: Bool) -> Self {
        let empty = LedgerSnapshot()
        guard let remote = remote else {
            if previouslySynced || ancestor != nil { return .review }
            return local == empty ? .idle : .upload
        }
        if local == remote { return .aligned }
        guard let ancestor = ancestor else {
            // Restoring an empty new installation is safe. A missing or
            // damaged anchor on an existing device requires a decision.
            return !previouslySynced && local == empty ? .download : .review
        }
        if local == empty || remote == empty { return .review }
        if local == ancestor { return .download }
        if remote == ancestor { return .upload }
        return .review
    }

    /// Only offered after a conflict. Combine whole, independent subscription
    /// histories, never two edits to the same payment, refund, or subscription.
    /// Preserve ordering or decline the merge if the ordering is ambiguous.
    static func combining(local: LedgerSnapshot, remote: LedgerSnapshot,
                          ancestor: LedgerSnapshot?) -> LedgerSnapshot? {
        guard let base = ancestor else { return nil }
        let here = changedIDs(base, local)
        let there = changedIDs(base, remote)
        guard here.isDisjoint(with: there) else { return nil }

        var merged = local
        let originalIDs = Set(base.subscriptions.map(\.id))
        let shared = originalIDs.intersection(local.subscriptions.map(\.id)).intersection(remote.subscriptions.map(\.id))
        let priorOrder = base.subscriptions.map(\.id).filter(shared.contains)
        let localOrder = local.subscriptions.map(\.id).filter(shared.contains)
        let remoteOrder = remote.subscriptions.map(\.id).filter(shared.contains)
        guard localOrder == priorOrder || remoteOrder == priorOrder || localOrder == remoteOrder else { return nil }
        if localOrder == priorOrder && remoteOrder != priorOrder {
            merged.subscriptions = replace(remote.subscriptions, with: local.subscriptions, changed: here, key: \.id)
        } else {
            merged.subscriptions = replace(local.subscriptions, with: remote.subscriptions, changed: there, key: \.id)
        }
        merged.recentlyDeleted = replace(local.recentlyDeleted, with: remote.recentlyDeleted, changed: there, key: \.id)
        merged.payments = replace(local.payments, with: remote.payments, changed: there, key: \.subscriptionID)
        merged.billingReviews = replace(local.billingReviews, with: remote.billingReviews, changed: there, key: \.subscriptionID)
        merged.lifecycleEvents = replace(local.lifecycleEvents, with: remote.lifecycleEvents, changed: there, key: \.subscriptionID)
        for currency in Set(base.budgets.keys).union(remote.budgets.keys) {
            let old = base.budgets[currency], newer = remote.budgets[currency]
            if old != newer {
                guard local.budgets[currency] == old || local.budgets[currency] == newer else { return nil }
                merged.budgets[currency] = newer
            }
        }
        if remote.actionCenter != base.actionCenter {
            guard local.actionCenter == base.actionCenter || local.actionCenter == remote.actionCenter else { return nil }
            merged.actionCenter = remote.actionCenter
        }
        // Reject duplicate identifiers, broken links and over-limit results.
        guard merged != local, merged != remote,
              (try? LedgerStorage.encodeBackup(merged)) != nil else { return nil }
        return merged
    }

    private static func changedIDs(_ base: LedgerSnapshot, _ value: LedgerSnapshot) -> Set<UUID> {
        var changed: Set<UUID> = []
        func record<T: Identifiable & Equatable>(_ old: [T], _ new: [T], owner: KeyPath<T, UUID>) {
            var previous = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for row in new {
                let prior = previous.removeValue(forKey: row.id)
                if prior != row {
                    if let prior = prior { changed.insert(prior[keyPath: owner]) }
                    changed.insert(row[keyPath: owner])
                }
            }
            changed.formUnion(previous.values.map { $0[keyPath: owner] })
        }
        record(base.subscriptions, value.subscriptions, owner: \.id)
        record(base.recentlyDeleted, value.recentlyDeleted, owner: \.id)
        record(base.payments, value.payments, owner: \.subscriptionID)
        record(base.billingReviews, value.billingReviews, owner: \.subscriptionID)
        record(base.lifecycleEvents, value.lifecycleEvents, owner: \.subscriptionID)
        return changed
    }

    private static func replace<T: Identifiable>(_ original: [T], with source: [T], changed: Set<UUID>,
                                                  key: KeyPath<T, UUID>) -> [T] {
        let edits = source.filter { changed.contains($0[keyPath: key]) }
        var indexed = Dictionary(edits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = original.compactMap { row in
            changed.contains(row[keyPath: key]) ? indexed.removeValue(forKey: row.id) : row
        }
        result += edits.filter { indexed[$0.id] != nil }
        return result
    }
}

/// Exercise the same checkpoint, import and undo code as a real restore in an
/// isolated temporary directory. No path to the live ledger is accepted.
enum LedgerRecoveryDrill {
    enum Failure: Error { case mismatch }

    static func run(incoming: LedgerSnapshot, current: LedgerSnapshot?) throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let sandbox = LedgerStorage(fileURL: directory.appendingPathComponent("rehearsal.json"))
        let original = current ?? LedgerSnapshot()
        try sandbox.save(original)
        let checkpoint = try sandbox.createCheckpoint(retaining: .fifteen)
        guard try sandbox.checkpointSnapshot(checkpoint) == original,
              let recovery = try sandbox.restoreBackup(incoming, replacing: original),
              try sandbox.load() == incoming,
              try sandbox.undoImport(recovery.id, replacing: incoming) == original,
              try sandbox.load() == original else { throw Failure.mismatch }
    }
}
