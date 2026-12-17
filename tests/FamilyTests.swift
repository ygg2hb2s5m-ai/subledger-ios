import Foundation

enum FamilyTests {
    static func run() throws {
        typealias Profile = FamilySplit.Profile
        typealias Member = FamilySplit.Member
        let a = Member(name: "Cedar"), b = Member(name: "Elm")
        let profile = Profile(members: [a, b])
        precondition(!Profile(members: []).isValid)
        precondition(!Profile(members: [a, Member(name: "cedar")]).isValid)
        precondition(!Profile(members: [a, Member(id: a.id, name: "Echo")]).isValid)
        precondition(!Profile(members: [Member(name: "  ")]).isValid)
        precondition(!Profile(myWeight: 0, members: [a]).isValid)
        precondition(!Profile(members: [Member(name: "Oak", weight: Int.max)]).isValid)
        precondition(profile.shares(amount: 10, currency: "USD") == [334, 333, 333].map { Decimal($0) / 100 })
        precondition(profile.shares(amount: 10, currency: "JPY") == [4, 3, 3])
        precondition(profile.shares(amount: 1, currency: "KWD") == [334, 333, 333].map { Decimal($0) / 1000 })
        precondition(profile.shares(amount: Decimal(1) / 10000, currency: "CNY") == [Decimal(1) / 10000, 0, 0])
        precondition(profile.shares(amount: 0, currency: "EUR") == [0, 0, 0])
        precondition(profile.shares(amount: .nan, currency: "USD") == nil)
        precondition(profile.shares(amount: 10, currency: "USXX") == nil)
        precondition(profile.shares(amount: 1_000_000_000, currency: "USD") == nil)
        precondition(profile.shares(amount: Decimal(1) / 100000, currency: "USD") == nil)
        let weighted = Profile(myWeight: 2, members: [a, b])
        precondition(weighted.shares(amount: 10, currency: "USD") == [500, 250, 250].map { Decimal($0) / 100 })
        for size in 1...11 {
            let members = (1...size).map { Member(name: "Member \($0)", weight: $0 * 8) }
            let group = Profile(myWeight: 100, members: members)
            for units in [1, 11, 12346, 999_999_999, 9_999_999_989_999] {
                for currency in ["USD", "JPY", "KWD"] {
                    let value = Decimal(units) / 10000
                    let shares = group.shares(amount: value, currency: currency)!
                    precondition(shares.count == size + 1 && shares.reduce(0, +) == value)
                }
            }
        }
        let day = BillingDay(isoString: "2028-02-29")!
        let date = day.date(in: LedgerCalendar.current)!
        var plan = Subscription(name: "Stream", amount: 10, currencyCode: "USD", renewalDate: date)
        let original = LedgerSnapshot(subscriptions: [plan])
        var legacy = try JSONSerialization.jsonObject(with: LedgerStorage.encodeBackup(original)) as! [String: Any]
        legacy["version"] = 7
        let migrated = try LedgerStorage.decodeBackup(JSONSerialization.data(withJSONObject: legacy))
        precondition(migrated.version == 8 && migrated == original && migrated.subscriptions.first?.family == nil)
        var family = FamilySplit(profile: profile)
        var bill = family.bill(on: day, for: plan, in: original, now: date)!
        precondition(bill.balance!.burden == 10 && bill.balance!.mine == Decimal(334) / 100)
        precondition(bill.settingReceived(1, for: UUID()) == nil)
        precondition(bill.settingReceived(4, for: a.id) == nil)
        precondition(bill.settingReceived(-1, for: a.id) == nil)
        precondition(bill.settingReceived(Decimal(1) / 1000, for: a.id) == nil)
        bill = bill.settingReceived(2, for: a.id)!
        precondition(bill.balance!.outstanding == Decimal(466) / 100 && bill.balance!.burden == 8)
        precondition(bill.settingReceived(0, for: a.id)!.receipts.isEmpty)
        bill = bill.settingReceived(Decimal(333) / 100, for: a.id)!
        bill = bill.settingReceived(Decimal(333) / 100, for: b.id)!
        precondition(bill.balance!.collected == Decimal(666) / 100 && bill.balance!.outstanding == 0)
        precondition(bill.balance!.burden == bill.balance!.mine)
        family.replace(bill)
        family.profile = weighted
        plan.family = family
        plan.amount = 20
        plan.currencyCode = "TWD"
        let ledger = LedgerSnapshot(subscriptions: [plan])
        precondition(family.bill(on: day, for: plan, in: ledger, now: date)! == bill)
        let next = BillingDay(isoString: "2028-03-29")!
        let following = family.bill(on: next, for: plan, in: ledger, now: date)!
        precondition(following.balance!.mine == 10 && following.currency == "TWD" && following.receipts.isEmpty)
        precondition(FamilySplit.dates(for: plan, in: ledger, on: date).contains(next))
        let encoded = try LedgerStorage.encodeBackup(ledger)
        let restored = try LedgerStorage.decodeBackup(encoded)
        precondition(restored == ledger && restored.payments.isEmpty)
        precondition(!String(decoding: LedgerStorage.exportCSV(ledger), as: UTF8.self).contains(a.name))
        let blank = LedgerSnapshot(subscriptions: [plan], payments: [])
        precondition(LedgerAnalytics.billingSummary(for: plan, dueOn: date, in: blank, on: date).paid == 0)
        let payment = LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: date, amount: 21,
                                    currencyCode: "TWD", billingDate: date)
        let refund = LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: date, amount: 1,
                                   currencyCode: "TWD", kind: .refund, billingDate: date, refundOf: payment.id)
        let open = FamilySplit(profile: profile)
        let received = LedgerSnapshot(subscriptions: [plan], payments: [payment])
        let adjusted = LedgerSnapshot(subscriptions: [plan], payments: [payment, refund])
        precondition(open.bill(on: day, for: plan, in: received, now: date)!.amount == 21)
        precondition(open.bill(on: day, for: plan, in: adjusted, now: date)!.amount == 20)
        precondition(LedgerCloudPlan.combining(local: ledger, remote: adjusted, ancestor: original) == nil)
        var bad = bill
        bad.receipts.append(bill.receipts[0])
        precondition(bad.balance == nil)
        bad.receipts = [.init(memberID: UUID(), amount: 1)]
        precondition(bad.balance == nil)
        for badFamily in [FamilySplit(profile: nil), FamilySplit(profile: profile, bills: [bad]),
                          FamilySplit(profile: profile, bills: [bill, bill])] {
            var broken = ledger
            broken.subscriptions[0].family = badFamily
            let corrupt = try JSONEncoder().encode(broken)
            precondition((try? LedgerStorage.decodeBackup(corrupt)) == nil)
        }
        family.profile = nil
        precondition(family.isValid && family.bill(on: day, for: plan, in: ledger) == bill)
        precondition(family.bill(on: next, for: plan, in: ledger) == nil)
        print("Family allocations, reimbursements, frozen history, v7 migration and malformed backups passed")
    }
}
