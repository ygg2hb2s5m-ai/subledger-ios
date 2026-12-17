import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum AdvisorTests {
    static func main() throws {
        for timeZone in ["Pacific/Kiritimati", "America/Los_Angeles", "Asia/Kathmandu", "America/Santiago"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: timeZone)!
            try run(calendar)
        }
        print("Advisor tests passed across four time zones")
    }

    private static func run(_ calendar: Calendar) throws {
        typealias Advisor = SubscriptionAdvisor
        func date(_ value: String) -> Date {
            BillingDay(isoString: value)!.date(in: calendar)!
        }
        let today = date("2024-03-10"), previous = date("2024-02-29"), next = date("2024-03-31")
        func plan(_ name: String, price: Decimal = 10, trial: Date? = nil) -> Subscription {
            Subscription(name: name, amount: price, currencyCode: "USD", renewalDate: date("2024-01-31"),
                         trialEndDate: trial, calendar: calendar)
        }
        func evaluate(_ subscriptions: [Subscription], _ payments: [LedgerPayment] = [],
                      _ reviews: [LedgerBillingReview] = []) -> [Advisor.Item] {
            let ledger = LedgerSnapshot(subscriptions: subscriptions, payments: payments, billingReviews: reviews)
            return Advisor.review(ledger, on: today, calendar: calendar)
        }
        let music = plan("Apple Music"), cloud = plan("iCloud+"), prime = plan("Apple One")
        let spotify = plan("Spotify Premium"), tv = plan("Netflix")
        var family = plan("苹果音乐")
        family.planName = "家庭版"
        var hidden = plan("Spotify")
        hidden.isArchived = true
        var inactive = plan("Spotify")
        inactive.status = .cancelled
        var once = plan("Spotify")
        once.cycle = .once
        let all = evaluate([music, family, cloud, prime, spotify, tv, hidden, inactive, once])
        precondition(all.count == 6)
        let overlaps = all.first { $0.id == music.id }!.overlap
        precondition(overlaps.first { $0.id == family.id }?.kind == .family)
        precondition(overlaps.first { $0.id == prime.id }?.kind == .bundle)
        precondition(overlaps.first { $0.id == spotify.id }?.kind == .similar)
        precondition(overlaps.count == 3)
        precondition(all.first { $0.id == tv.id }?.overlap.isEmpty == true)
        precondition(evaluate([plan("NetFlix"), plan("网飞")]).allSatisfy { $0.overlap.first?.kind == .sameService })
        precondition(evaluate([plan("Photo"), plan("Photo Stories")]).allSatisfy { $0.overlap.isEmpty })
        let trial = plan("Trial", trial: date("2024-03-12"))
        let quoted = LedgerBillingReview(subscriptionID: trial.id, date: next, amount: 20,
                                         currencyCode: "EUR", calendar: calendar)
        let partiallyPaid = LedgerPayment(subscriptionID: trial.id, subscriptionName: trial.name,
                                          date: today, amount: 6, currencyCode: "EUR", billingDate: next, calendar: calendar)
        let trialItem = evaluate([trial], [partiallyPaid], [quoted])[0]
        precondition(trialItem.trial?.decideBy == today && trialItem.trial?.daysLeft == 2)
        precondition(trialItem.trial?.balance?.currencyCode == "EUR" && trialItem.trial?.balance?.amount == 14)
        precondition(trialItem.rise == nil)
        precondition(evaluate([plan("Today", trial: today)])[0].trial?.daysLeft == 0)
        precondition(evaluate([plan("Expired", trial: previous)])[0].trial == nil)
        let record = Advisor.recording(.unused, for: tv, on: today, calendar: calendar)
        precondition(evaluate([record])[0].underused)
        precondition(!evaluate([tv])[0].underused)
        precondition(!evaluate([Advisor.recording(.rarely, for: tv, on: date("2023-10-11"), calendar: calendar)])[0].underused)
        let first = Advisor.recording(.followUp(today), for: record, calendar: calendar)
        let pending = Advisor.recording(.followUp(next), for: first, calendar: calendar)
        precondition(Advisor.pendingFollowUps(in: LedgerSnapshot(subscriptions: [first, pending]), on: today, calendar: calendar) == 1)
        precondition(pending.nextRenewal(on: today, calendar: calendar) == next)
        precondition(Advisor.recording(.keep, for: pending, calendar: calendar) == record)
        let confirmed = Advisor.recording(.confirmedEnd(next), for: pending, calendar: calendar)
        precondition(confirmed.renewalMode == .disabled && confirmed.nextRenewal(on: today, calendar: calendar) == nil)
        precondition(confirmed.advisory?.usage == .unused && confirmed.advisory?.followUp == nil)
        let backup = try LedgerStorage.encodeBackup(LedgerSnapshot(subscriptions: [pending]))
        let restored = try LedgerStorage.decodeBackup(backup)
        precondition(restored.subscriptions == [pending])
        let paid = LedgerPayment(subscriptionID: tv.id, subscriptionName: tv.name, date: previous, amount: 13,
                                 currencyCode: "USD", billingDate: previous, calendar: calendar)
        let item = evaluate([tv], [paid])[0]
        precondition(item.rise?.nextChange.effectiveOn.date(in: calendar) == next)
        precondition(item.rise?.addedCost == 36 && item.rise?.isQuote == false)
        var adjusted = tv
        adjusted.priceChanges = item.rise?.proposal(for: tv)
        precondition(adjusted.price(on: today, calendar: calendar) == 10)
        precondition(adjusted.price(on: next, calendar: calendar) == 13)
        precondition(evaluate([adjusted], [paid])[0].rise == nil)
        let refund = LedgerPayment(subscriptionID: tv.id, subscriptionName: tv.name, date: today, amount: 1,
                                   currencyCode: "USD", kind: .refund, refundOf: paid.id, calendar: calendar)
        precondition(evaluate([tv], [paid, refund])[0].rise == nil)
        precondition(evaluate([tv], [paid, paid])[0].rise == nil)
        var unlinked = paid
        unlinked.billingDate = nil
        precondition(evaluate([tv], [unlinked])[0].rise?.to == 13)
        unlinked.date = today
        precondition(evaluate([tv], [unlinked])[0].rise == nil)
        var foreign = paid
        foreign.currencyCode = "EUR"
        precondition(evaluate([tv], [foreign])[0].rise == nil)
        var planWithSale = tv
        planWithSale.priceChanges = [LedgerPriceChange(date: date("2024-06-01"), amount: 0, calendar: calendar)]
        let offer = LedgerBillingReview(subscriptionID: tv.id, date: next, amount: 12, currencyCode: "USD", calendar: calendar)
        let discounted = evaluate([planWithSale], [], [offer])[0]
        precondition(discounted.rise?.isQuote == true && discounted.rise?.addedCost == 6)
        precondition(discounted.savings.first?.nextTwelveMonths == 32)
        precondition(discounted.rise?.proposal(for: planWithSale)?.count == 2)
        var skipped = offer
        skipped.state = .skipped
        precondition(evaluate([tv], [], [skipped])[0].rise == nil)
        let followUp = Advisor.recording(.followUp(date("2024-03-09")), for: family, calendar: calendar)
        precondition(Advisor.pendingFollowUps(in: LedgerSnapshot(subscriptions: [followUp]), on: today, calendar: calendar) == 1)
        let many = evaluate([family] + (0..<20).map { _ in plan("Apple Music") })
        precondition(many.count == 21 && many.allSatisfy { $0.overlap.contains { $0.kind == .family } })
    }
}
