import Foundation

/// The ledger owner pays the merchant. Reimbursements settle only the family
/// balance and never become merchant payments, refunds or recurring charges.
struct FamilySplit: Codable, Equatable {
    struct Member: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var weight = 1
    }

    struct Profile: Codable, Equatable {
        static let limit = 11   // plus the ledger owner
        var myWeight = 1
        var members: [Member]

        var isValid: Bool {
            guard (1...100).contains(myWeight), (1...Self.limit).contains(members.count) else { return false }
            var names = Set<String>()
            var ids = Set<UUID>()
            for member in members {
                let name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                guard (1...100).contains(member.weight),
                      name == member.name, !name.isEmpty, name.count <= 40,
                      !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                      ids.insert(member.id).inserted, names.insert(key).inserted else { return false }
            }
            return true
        }

        /// Largest-remainder apportionment in exact minor units. Ties follow
        /// the saved order (owner first). Preserve higher ledger precision
        /// only when the original charge actually requires it.
        func shares(amount: Decimal, currency: String) -> [Decimal]? {
            guard isValid, let scale = FamilySplit.scale(amount: amount, currency: currency) else { return nil }
            let amountUnits = NSDecimalNumber(decimal: amount * Decimal(scale)).int64Value
            let weights = ([myWeight] + members.map(\.weight)).map { Int64($0) }
            let divisor = weights.reduce(0, +)
            let products = weights.map { amountUnits * $0 }
            var allocated = products.map { $0 / divisor }
            let remainder = amountUnits - allocated.reduce(0, +)
            let order = products.indices.sorted { left, right in
                let a = products[left] % divisor
                let b = products[right] % divisor
                return a == b ? left < right : a > b
            }
            for index in order.prefix(Int(remainder)) { allocated[index] += 1 }
            return allocated.map { Decimal($0) / Decimal(scale) }
        }
    }

    private static func scale(amount: Decimal, currency: String) -> Int64? {
        guard !amount.isNaN, amount >= 0, amount <= 999_999_999,
              LedgerValidation.currencyCodes.contains(currency) else { return nil }
        let places: Int
        switch currency {
        case "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF",
             "UGX", "UYI", "VND", "VUV", "XAF", "XOF", "XPF": places = 0
        case "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND": places = 3
        case "CLF", "UYW": places = 4
        default: places = 2
        }
        var source = amount, rounded = Decimal.zero
        for digits in places...4 {
            NSDecimalRound(&rounded, &source, digits, .plain)
            if rounded == amount { return [1, 10, 100, 1000, 10000][digits] }
        }
        return nil
    }

    struct Receipt: Codable, Equatable {
        let memberID: UUID
        let amount: Decimal
    }

    struct Share: Identifiable {
        let member: Member
        let amount: Decimal
        let received: Decimal
        var id: UUID { member.id }
        var balance: Decimal { amount - received }
    }

    struct Balance {
        let mine: Decimal
        let members: [Share]
        var collected: Decimal { members.reduce(0) { $0 + $1.received } }
        var outstanding: Decimal { members.reduce(0) { $0 + $1.balance } }
        var burden: Decimal { mine + outstanding }
    }

    /// Once saved, the original roster, currency and total stay attached to
    /// this civil date, independent of future membership or price changes.
    struct Bill: Identifiable, Codable, Equatable {
        let day: BillingDay
        let profile: Profile
        let amount: Decimal
        let currency: String
        var receipts: [Receipt] = []
        var id: BillingDay { day }

        var balance: Balance? {
            guard day.isValid, receipts.count <= profile.members.count,
                  let amounts = profile.shares(amount: amount, currency: currency),
                  let scale = FamilySplit.scale(amount: amount, currency: currency) else { return nil }
            var paid = [UUID: Decimal]()
            for receipt in receipts {
                guard !receipt.amount.isNaN, receipt.amount > 0, receipt.amount <= amount,
                      FamilySplit.scale(amount: receipt.amount, currency: currency) ?? .max <= scale,
                      paid.updateValue(receipt.amount, forKey: receipt.memberID) == nil else { return nil }
            }
            var shares: [Share] = []
            for (index, member) in profile.members.enumerated() {
                let received = paid.removeValue(forKey: member.id) ?? 0
                guard received <= amounts[index + 1] else { return nil }
                shares.append(Share(member: member, amount: amounts[index + 1], received: received))
            }
            return paid.isEmpty ? Balance(mine: amounts[0], members: shares) : nil
        }

        func settingReceived(_ amount: Decimal, for member: UUID) -> Bill? {
            guard !amount.isNaN, amount >= 0, profile.members.contains(where: { $0.id == member }) else { return nil }
            var updated = self
            updated.receipts.removeAll { $0.memberID == member }
            if amount > 0 { updated.receipts.append(Receipt(memberID: member, amount: amount)) }
            return updated.balance == nil ? nil : updated
        }
    }

    var profile: Profile?
    var bills: [Bill] = []

    var isValid: Bool {
        guard profile != nil || !bills.isEmpty, profile?.isValid ?? true, bills.count <= 3_660 else { return false }
        var days = Set<BillingDay>()
        return bills.allSatisfy { days.insert($0.day).inserted && $0.balance != nil }
    }

    mutating func replace(_ bill: Bill) {
        bills.removeAll { $0.day == bill.day }
        bills.append(bill)
        bills.sort { $0.day.isoString > $1.day.isoString }
    }

    func bill(on day: BillingDay, for plan: Subscription, in ledger: LedgerSnapshot,
              now: Date = Date(), calendar: Calendar = LedgerCalendar.current) -> Bill? {
        if let saved = bills.first(where: { $0.day == day }) { return saved }
        guard let profile = profile, let due = day.date(in: calendar) else { return nil }
        let summary = LedgerAnalytics.billingSummary(for: plan, dueOn: due, in: ledger, on: now, calendar: calendar)
        guard summary.review?.state.blocksProjection != true else { return nil }
        let total: Decimal
        if summary.paid > 0 && (summary.paid >= summary.quotedAmount || summary.refunded > 0) {
            total = max(0, summary.paid - summary.refunded)
        } else {
            total = summary.quotedAmount
        }
        return Bill(day: day, profile: profile, amount: total, currency: summary.currencyCode)
    }
}

extension FamilySplit {
    /// In addition to recent and upcoming renewals, include every explicitly
    /// linked payment, bill review and previously recorded split. This keeps
    /// history reachable after a change of schedule or termination.
    static func dates(for plan: Subscription, in ledger: LedgerSnapshot, on now: Date = Date(),
                      calendar: Calendar = LedgerCalendar.current) -> [BillingDay] {
        var days = Set(plan.family?.bills.map(\.day) ?? [])
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .month, value: -24, to: today) ?? today
        let end = calendar.date(byAdding: .month, value: 12, to: today) ?? today
        days.formUnion(plan.renewalDates(from: start, through: end, calendar: calendar).map {
            BillingDay($0, calendar: calendar)
        })
        if let next = plan.nextRenewal(on: today, calendar: calendar) {
            days.insert(BillingDay(next, calendar: calendar))
        }
        for payment in ledger.payments where payment.subscriptionID == plan.id {
            if let key = payment.billingDay { days.insert(key) }
        }
        for review in ledger.billingReviews where review.subscriptionID == plan.id {
            if let key = BillingDay(isoString: review.dateText) { days.insert(key) }
        }
        return days.sorted { ($0.year, $0.month, $0.day) < ($1.year, $1.month, $1.day) }
    }
}
