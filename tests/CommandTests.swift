import Foundation

enum CommandTests {
    static func run() throws {
        let cal = LedgerCalendar.current
        let today = cal.startOfDay(for: Date())
        let later = cal.date(byAdding: .day, value: 7, to: today)!
        var one = Subscription(name: "North", amount: 13, currencyCode: "USD", renewalDate: today)
        one.notes = "Hidden receipt"
        let nextWeek = Subscription(name: "South", amount: 20, currencyCode: "EUR", renewalDate: later)
        let payment = LedgerPayment(subscriptionID: one.id, subscriptionName: one.name, date: today, amount: 4,
                                    currencyCode: "USD", billingDate: today)
        let table = LedgerExchangeRates(date: "2026-01-01", unitsPerUSD: ["USD": 1, "EUR": 2])
        var ledger = LedgerSnapshot(subscriptions: [one, nextWeek], payments: [payment])
        func reply(_ kind: LedgerCommand.Kind) -> String? {
            LedgerCommand(kind).answer(in: ledger, rates: table, currency: "USD", now: today)
        }
        let summary = reply(.upcoming)!
        precondition(summary.contains("North") && !summary.contains("South") && !summary.contains(one.notes))
        precondition(summary.contains(LedgerFormatting.amount(9, currencyCode: "USD")))
        precondition(reply(.month)!.contains(LedgerFormatting.amount(4, currencyCode: "USD")))
        let draft = LedgerCommand(.payment, service: "  north ", amount: 9.99)
        precondition(draft.uniqueMatch(in: ledger)?.id == one.id && draft.amount == Decimal(999) / 100)
        precondition(reply(.payment) == nil && reply(.add) == nil)
        precondition(LedgerCommand(.add, amount: .nan).amount == nil)
        precondition(LedgerCommand(.payment, amount: -1).amount == nil)
        ledger.payments.append(LedgerPayment(subscriptionID: one.id, subscriptionName: one.name,
                                             date: today, amount: 9, currencyCode: "USD", billingDate: today))
        precondition(!reply(.upcoming)!.contains(one.name))
        ledger.subscriptions.append(Subscription(name: "North", amount: 5, currencyCode: "EUR", renewalDate: today))
        precondition(draft.uniqueMatch(in: ledger) == nil)
        let history = Data(#"{"version":7,"subscriptions":[],"budgets":{}}"#.utf8)
        let migrated = try JSONDecoder().decode(LedgerSnapshot.self, from: history)
        precondition(migrated.version == 8 && migrated.subscriptions.isEmpty)
        print("Voice summaries, draft validation, ambiguous matches and v7 migration passed")
    }
}
