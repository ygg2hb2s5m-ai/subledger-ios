import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
struct CloudTests {
    static func main() throws {
        typealias Plan = LedgerCloudPlan
        let empty = LedgerSnapshot()
        let instant = Date(timeIntervalSince1970: 1_700_000_000)
        let first = Subscription(name: "Film", amount: 4, currencyCode: "USD", renewalDate: instant)
        let second = Subscription(name: "Music", amount: 7, currencyCode: "USD", renewalDate: instant)
        let base = LedgerSnapshot(subscriptions: [first, second], budgets: ["USD": 50])
        var local = base, remote = base
        local.subscriptions[0].name = "Films"
        local.budgets["EUR"] = 70
        remote.subscriptions[1].amount = 8
        remote.budgets.removeValue(forKey: "USD")
        func direction(_ local: LedgerSnapshot, _ remote: LedgerSnapshot?, _ ancestor: LedgerSnapshot? = nil,
                       known: Bool = false) -> Plan {
            Plan.decide(local: local, remote: remote, ancestor: ancestor, previouslySynced: known)
        }
        precondition(direction(empty, nil) == .idle)
        precondition(direction(empty, base) == .download)
        precondition(direction(base, nil) == .upload)
        precondition(direction(base, nil, base) == .review)
        precondition(direction(base, nil, known: true) == .review)
        precondition(direction(empty, base, known: true) == .review)
        precondition(direction(base, local, known: true) == .review)
        precondition(direction(local, local) == .aligned)
        precondition(direction(local, remote) == .review)
        precondition(direction(local, remote, base) == .review)
        precondition(direction(local, base, base) == .upload)
        precondition(direction(base, remote, base) == .download)
        precondition(direction(base, empty, base) == .review)
        precondition(direction(empty, base, base) == .review)
        precondition(Plan.combining(local: local, remote: remote, ancestor: nil) == nil)
        let combined = Plan.combining(local: local, remote: remote, ancestor: base)
        precondition(combined?.subscriptions == [local.subscriptions[0], remote.subscriptions[1]])
        precondition(combined?.budgets == ["EUR": 70])
        let reversed = Plan.combining(local: remote, remote: local, ancestor: base)
        precondition(combined == reversed)
        var sameCard = remote
        sameCard.subscriptions[0].amount += 1
        precondition(Plan.combining(local: local, remote: sameCard, ancestor: base) == nil)
        var sameBudget = remote
        sameBudget.budgets["EUR"] = 100
        precondition(Plan.combining(local: local, remote: sameBudget, ancestor: base) == nil)
        var paid = base
        paid.payments = [LedgerPayment(subscriptionID: first.id, subscriptionName: first.name, date: instant,
                                       amount: 4, currencyCode: "USD", billingDate: instant)]
        var deleted = base
        deleted.recentlyDeleted = [LedgerDeletedSubscription(subscription: deleted.subscriptions.removeFirst(), deletedOn: instant)]
        precondition(Plan.combining(local: paid, remote: deleted, ancestor: base) == nil)
        let kept = Plan.combining(local: paid, remote: remote, ancestor: base)
        precondition(kept?.payments == paid.payments && kept?.subscriptions == remote.subscriptions)
        let removed = Plan.combining(local: remote, remote: deleted, ancestor: base)
        precondition(removed?.recentlyDeleted == deleted.recentlyDeleted && removed?.subscriptions == [remote.subscriptions[1]])
        var sorted = base
        sorted.subscriptions.reverse()
        let reordered = Plan.combining(local: sorted, remote: local, ancestor: base)
        precondition(reordered?.subscriptions == Array(local.subscriptions.reversed()))
        var preferences = local
        preferences.actionCenter = LedgerActionSettings(trialLeadDays: 3)
        var other = remote
        other.actionCenter = LedgerActionSettings(trialLeadDays: 5)
        precondition(Plan.combining(local: preferences, remote: other, ancestor: base) == nil)
        try LedgerRecoveryDrill.run(incoming: paid, current: base)
        try LedgerRecoveryDrill.run(incoming: deleted, current: nil)
        var invalid = paid
        invalid.payments.append(invalid.payments[0])
        do {
            try LedgerRecoveryDrill.run(incoming: invalid, current: base)
            preconditionFailure("A corrupt ledger must fail its restore drill")
        } catch { }
        print("Cloud reconciliation, conflict protection, restore and rollback tests passed")
    }
}
