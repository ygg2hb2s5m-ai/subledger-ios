import Foundation

/// A read-only review of the ledger. Every proposed write is returned separately
/// and needs a user action in the UI. No merchant or device history is queried.
enum SubscriptionAdvisor {
    enum Focus: String, CaseIterable, Identifiable {
        case review, trials, overlaps, prices, followUps, all
        var id: String { rawValue }
    }

    enum Match: Int {
        case family, sameService, bundle, similar
    }

    struct Overlap: Identifiable {
        let id: UUID
        let name: String
        let planName: String?
        let kind: Match
    }

    struct Trial {
        let end: Date
        let daysLeft: Int
        let decideBy: Date
        let balance: (date: Date, amount: Decimal, currencyCode: String)?
    }

    struct Rise: Equatable {
        let bill: Date
        let from: Decimal
        let to: Decimal
        let isQuote: Bool
        let nextChange: LedgerPriceChange
        let addedCost: Decimal

        func proposal(for subscription: Subscription) -> [LedgerPriceChange]? {
            LedgerPriceProjection.applying(nextChange, replacing: nil, to: subscription.priceChanges ?? [])
        }
    }

    struct Item: Identifiable {
        var id: UUID { plan.id }
        let plan: Subscription
        let service: ServiceRecord?
        let savings: [LedgerSavingsOption]
        let overlap: [Overlap]
        let trial: Trial?
        let rise: Rise?
        let followUp: Date?
        let underused: Bool

        var pending: Bool { plan.renewalMode == .pendingCancellation }
        var needsReview: Bool { pending || trial != nil || rise != nil || !overlap.isEmpty || underused }

        func belongs(to focus: Focus) -> Bool {
            switch focus {
            case .all: return true
            case .review: return needsReview
            case .trials: return trial != nil
            case .overlaps: return !overlap.isEmpty
            case .prices: return rise != nil
            case .followUps: return pending
            }
        }

        func priority(_ today: Date) -> Int {
            if pending, (followUp ?? today) <= today { return 0 }
            if let trial = trial, trial.decideBy <= today { return 1 }
            if rise != nil { return 2 }
            if trial != nil { return 3 }
            if pending { return 4 }
            if underused { return 5 }
            if !overlap.isEmpty { return 6 }
            return 7
        }
    }

    static func pendingFollowUps(in snapshot: LedgerSnapshot, on date: Date = Date(),
                                 calendar: Calendar = LedgerCalendar.current) -> Int {
        let today = calendar.startOfDay(for: date)
        return snapshot.subscriptions.filter {
            !$0.isArchived && $0.status == .active && $0.renewalMode == .pendingCancellation
                && ($0.advisory?.followUp?.date(in: calendar) ?? today) <= today
        }.count
    }

    static func review(_ snapshot: LedgerSnapshot, on date: Date = Date(),
                       calendar: Calendar = LedgerCalendar.current) -> [Item] {
        let today = calendar.startOfDay(for: date)
        let plans = snapshot.subscriptions.filter {
            !$0.isArchived && $0.status == .active && $0.cycle != .once
        }
        let payments = Dictionary(grouping: snapshot.payments, by: \.subscriptionID)
        let reviews = Dictionary(grouping: snapshot.billingReviews, by: \.subscriptionID)
        let options = LedgerAnalytics.savingsOptions(snapshot, on: today, calendar: calendar)
        let savings = Dictionary(grouping: options, by: { $0.subscription.id })
        let identities = plans.map(Identity.init)
        // Keep candidate storage bounded even for large imported ledgers
        // with hundreds of matching plans. Retain representatives from
        // both family and non-family accounts and each bundle component.
        let groups = groupsOfServices(identities.filter { savings[$0.plan.id] != nil })
        var result: [Item] = []
        for identity in identities {
            let plan = identity.plan
            let bills = LedgerSnapshot(subscriptions: [plan], payments: payments[plan.id] ?? [],
                                       billingReviews: reviews[plan.id] ?? [])
            let trial = trialDetails(plan, in: bills, today: today, calendar: calendar)
            let pending = plan.renewalMode == .pendingCancellation
            let next = plan.nextRenewal(on: today, calendar: calendar)
            guard pending || trial != nil || (next != nil && !plan.renewalMode.stopsRepeating) else { continue }
            let possible = savings[plan.id] ?? []
            let related = possible.isEmpty ? [] : relatedServices(identity, groups: groups)
            let rise = priceRise(plan, bills: bills, today: today, calendar: calendar)
            let usage = plan.advisory?.usage
            let age = plan.advisory?.usageRecorded?.date(in: calendar).flatMap {
                LedgerCalendar.civilDays(from: $0, to: today, calendar: calendar)
            }
            // Don't treat missing or old reports as evidence of non-use.
            let underused = !possible.isEmpty && (usage == .rarely || usage == .unused)
                && age.map { (0...90).contains($0) } == true
            result.append(Item(plan: plan, service: identity.record, savings: possible, overlap: related,
                               trial: trial, rise: rise,
                               followUp: pending ? plan.advisory?.followUp?.date(in: calendar) : nil,
                               underused: underused))
        }
        return result.sorted {
            let a = $0.priority(today), b = $1.priority(today)
            if a != b { return a < b }
            let first = $0.followUp ?? $0.trial?.end ?? $0.savings.first?.firstChargeDate ?? .distantFuture
            let second = $1.followUp ?? $1.trial?.end ?? $1.savings.first?.firstChargeDate ?? .distantFuture
            if first != second { return first < second }
            return $0.plan.name.localizedStandardCompare($1.plan.name) == .orderedAscending
        }
    }

    private static func trialDetails(_ plan: Subscription, in bills: LedgerSnapshot,
                                     today: Date, calendar: Calendar) -> Trial? {
        guard let end = plan.trialEnding(in: calendar), end >= today,
              plan.shouldProjectTrial(end, calendar: calendar),
              let days = LedgerCalendar.civilDays(from: today, to: end, calendar: calendar) else { return nil }
        let state = LedgerAnalytics.lifecycleState(for: plan, in: bills, on: today, calendar: calendar)
        guard state.phase == .trial || state.phase == .scheduled else { return nil }
        // Two civil days is a review suggestion. Providers set the actual deadline.
        let decideBy = calendar.date(byAdding: .day, value: -2, to: end) ?? today
        var balance = state.trialBalancePreview
        if balance == nil, !plan.renewalMode.stopsRepeating, let next = state.nextChargeDate, next >= end {
            let bill = LedgerAnalytics.billingSummary(for: plan, dueOn: next, in: bills, on: today, calendar: calendar)
            if bill.state == .notDue || bill.state == .unconfirmed || bill.state == .partiallyPaid {
                balance = (next, max(0, bill.quotedAmount - bill.paid), bill.currencyCode)
            }
        }
        return Trial(end: end, daysLeft: days, decideBy: max(today, calendar.startOfDay(for: decideBy)), balance: balance)
    }

    /// A payment is evidence for one bill only. Avoid turning refunds, installments,
    /// manual FX conversions, or an isolated amount far in the past into new rates.
    private static func priceRise(_ plan: Subscription, bills: LedgerSnapshot, today: Date,
                                  calendar: Calendar) -> Rise? {
        guard !plan.renewalMode.stopsRepeating,
              let next = plan.nextRenewal(on: today, calendar: calendar),
              let since = calendar.date(byAdding: .month, value: -13, to: today) else { return nil }
        let reviews = bills.billingReviews.compactMap { review -> (Date, LedgerBillingReview)? in
            guard let due = BillingDay(isoString: review.dateText)?.date(in: calendar),
                  due >= since && due <= next else { return nil }
            return (due, review)
        }
        let payments = bills.payments.compactMap { payment -> (Date, LedgerPayment)? in
            guard let date = payment.transactionDate(in: calendar), date <= today else { return nil }
            // An unlinked receipt can suggest a price only when its transaction
            // falls exactly on a scheduled date; it never settles the bill.
            let due = payment.billingDay?.date(in: calendar) ?? date
            guard due >= since && due <= next else { return nil }
            return (due, payment)
        }
        guard let latest = (reviews.map(\.0) + payments.map(\.0)).max(),
              plan.nextRenewal(on: latest, calendar: calendar) == latest else { return nil }
        let linked = payments.filter { $0.0 == latest }.map(\.1)
        let quote = reviews.first(where: { $0.0 == latest })?.1
        let refunds = Set(bills.payments.compactMap(\.refundOf))
        guard !linked.contains(where: { refunds.contains($0.id) || $0.kind == .refund }) else { return nil }
        let previous = plan.price(on: latest, calendar: calendar)
        let price: Decimal
        if let quote = quote {
            guard quote.state == .pending, quote.currencyCode == plan.currencyCode else { return nil }
            price = quote.amount
        } else {
            guard linked.count == 1, let payment = linked.first, payment.kind == .paid,
                  payment.currencyCode == plan.currencyCode else { return nil }
            price = payment.amount
        }
        guard previous > 0, price > previous else { return nil }
        var effective = next
        if latest == next, !linked.isEmpty {
            guard let after = calendar.date(byAdding: .day, value: 1, to: latest),
                  let due = plan.nextRenewal(on: after, calendar: calendar) else { return nil }
            effective = due
        }
        // Never replace a planned change or jump over another effective price.
        guard plan.currentPriceIndex(on: latest, calendar: calendar) == plan.currentPriceIndex(on: effective, calendar: calendar),
              plan.price(on: effective, calendar: calendar) == previous else { return nil }
        let change = LedgerPriceChange(date: effective, amount: price, calendar: calendar)
        guard let schedule = LedgerPriceProjection.applying(change, replacing: nil, to: plan.priceChanges ?? []),
              let end = calendar.date(byAdding: .month, value: 12, to: effective) else { return nil }
        var proposed = plan
        proposed.priceChanges = schedule
        let dates = plan.renewalDates(from: effective, through: end.addingTimeInterval(-1), calendar: calendar)
        let added = dates.reduce(Decimal.zero) { result, day in
            result + proposed.price(on: day, calendar: calendar) - plan.price(on: day, calendar: calendar)
        }
        return Rise(bill: latest, from: previous, to: price, isQuote: quote != nil,
                    nextChange: change, addedCost: added)
    }

    private struct Identity {
        let plan: Subscription
        let record: ServiceRecord?
        let key: String
        let family: Bool
        var groups: [String] {
            var keys = ["service/" + key]
            guard let name = record?.name else { return keys }
            for (nameOfBundle, components) in bundles where name == nameOfBundle || components.contains(name) {
                keys.append("bundle/" + nameOfBundle)
            }
            for (type, services) in alternatives where services.contains(name) {
                keys.append("type/" + type)
            }
            return keys
        }

        init(_ subscription: Subscription) {
            plan = subscription
            let found = ServiceCatalog.match(subscription.name)
            record = found
            let raw = subscription.name.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                                                locale: Locale(identifier: "en_US_POSIX"))
            // For a custom service the entire normalized name must match.
            let normalized = raw.split { !$0.isLetter && !$0.isNumber && $0 != "+" }.joined(separator: " ")
            key = found.map { "known/" + $0.id } ?? (normalized.isEmpty ? subscription.id.uuidString : "custom/" + normalized)
            let title = (raw + " " + (subscription.planName ?? "")).lowercased()
            let words = Set(title.split { !$0.isLetter }.map(String.init))
            family = subscription.family?.profile != nil
                || !words.isDisjoint(with: ["family", "familia", "famille", "familienabo", "familie", "familiar", "семейный"])
                || ["家庭", "全家", "ファミリー", "가족", "عائل"].contains(where: { title.contains($0) })
        }
    }

    private static let bundles: [String: Set<String>] = [
        "Apple One": ["Apple Music", "Apple TV+", "Apple Arcade", "iCloud+"],
        "Amazon Prime": ["Prime Video"],
        "YouTube Premium": ["YouTube Music"]
    ]

    // Like-for-like suggestions are explicitly weaker than a product match.
    // A broad category alone (e.g. "Entertainment") is never evidence.
    private static let alternatives: [String: Set<String>] = [
        "music": ["Spotify", "Apple Music", "YouTube Music", "Amazon Music", "TIDAL", "Deezer", "QQ 音乐", "网易云音乐", "酷狗音乐"],
        "cloud": ["iCloud+", "Google One", "Dropbox", "OneDrive", "MEGA", "Box"],
        "ai": ["ChatGPT", "Claude", "Perplexity", "Gemini"],
        "vpn": ["NordVPN", "ExpressVPN", "Surfshark", "Proton VPN"]
    ]

    private static func groupsOfServices(_ members: [Identity]) -> [String: [Identity]] {
        var groups: [String: [Identity]] = [:]
        var counts: [String: Int] = [:]
        for member in members {
            for group in member.groups {
                let bucket = group + "/" + member.key + (member.family ? "/family" : "/other")
                guard counts[bucket, default: 0] < 8 else { continue }
                counts[bucket, default: 0] += 1
                groups[group, default: []].append(member)
            }
        }
        return groups
    }

    private static func relatedServices(_ plan: Identity, groups: [String: [Identity]]) -> [Overlap] {
        var seen = Set([plan.plan.id])
        var results: [Overlap] = []
        for key in plan.groups {
            guard let members = groups[key] else { continue }
            for member in members {
                guard !seen.contains(member.plan.id) else { continue }
                let kind: Match
                if plan.key == member.key {
                    kind = plan.family != member.family ? .family : .sameService
                } else if key.hasPrefix("bundle/") {
                    let bundle = String(key.dropFirst("bundle/".count))
                    // Two components of one bundle aren't duplicates of each other.
                    guard plan.record?.name == bundle || member.record?.name == bundle else { continue }
                    kind = .bundle
                } else if key.hasPrefix("type/") {
                    kind = .similar
                } else {
                    continue
                }
                seen.insert(member.plan.id)
                results.append(Overlap(id: member.plan.id, name: member.plan.name,
                                       planName: member.plan.planName, kind: kind))
            }
        }
        return results.sorted {
            if $0.kind.rawValue != $1.kind.rawValue { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func recording(_ usage: SubscriptionAdvice.Usage?, for plan: Subscription, on date: Date,
                          calendar: Calendar = LedgerCalendar.current) -> Subscription {
        var updated = plan
        var info = plan.advisory ?? SubscriptionAdvice()
        info.usage = usage
        info.usageRecorded = usage == nil ? nil : BillingDay(date, calendar: calendar)
        updated.advisory = info == SubscriptionAdvice() ? nil : info
        return updated
    }

    enum Decision { case followUp(Date), keep, confirmedEnd(Date) }

    /// This edits the ledger only. A cancellation in progress must not suppress
    /// a future charge. Confirmed nonrenewal keeps the provider's access date.
    static func recording(_ decision: Decision, for plan: Subscription,
                          calendar: Calendar = LedgerCalendar.current) -> Subscription {
        var updated = plan
        var life = plan.lifecycle ?? SubscriptionLifecycle()
        var info = plan.advisory ?? SubscriptionAdvice()
        switch decision {
        case .followUp(let date):
            guard !plan.renewalMode.stopsRepeating else { return plan }
            if plan.renewalMode != .pendingCancellation {
                info.previousMode = life.renewalMode
            }
            life.renewalMode = .pendingCancellation
            info.followUp = BillingDay(date, calendar: calendar)
        case .keep:
            guard plan.renewalMode == .pendingCancellation else { return plan }
            life.renewalMode = info.previousMode
            info.previousMode = nil
            info.followUp = nil
        case .confirmedEnd(let end):
            guard plan.renewalMode == .pendingCancellation,
                  let localDate = BillingDay(end, calendar: calendar).date(in: LedgerCalendar.current) else { return plan }
            life.renewalMode = .disabled
            life.verification = .userConfirmed
            life.endsOn = localDate
            updated.autoRenew = false
            info.previousMode = nil
            info.followUp = nil
        }
        updated.lifecycle = life.isEmpty ? nil : life
        updated.advisory = info == SubscriptionAdvice() ? nil : info
        return updated
    }
}
