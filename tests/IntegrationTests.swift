import Foundation

enum IntegrationTests {
    static func run() throws {
        let left = Date(timeIntervalSinceReferenceDate: 1_000)
        for delay in [60, 300, 900] {
            for elapsed in [-1, 0, delay - 1, delay, delay + 1, 86400] {
                let lock = LedgerLockPolicy.requiresAuthentication(leftAt: left, now: left.addingTimeInterval(Double(elapsed)), seconds: delay)
                precondition(lock == (elapsed < 0 || elapsed >= delay))
            }
        }
        precondition(LedgerLockPolicy.requiresAuthentication(leftAt: left, now: left, seconds: 0))
        precondition(LedgerLockPolicy.requiresAuthentication(leftAt: left, now: left, seconds: 99999))
        for zone in ["UTC", "Australia/Lord_Howe", "America/Los_Angeles", "Asia/Taipei"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            func date(_ s: String) -> Date { BillingDay(isoString: s)!.date(in: calendar)! }
            let today = date("2024-02-29")
            let stages = [ReminderStage(days: 7, minutes: 505), ReminderStage(days: 0)]
            var first = Subscription(name: "Station", amount: 9, currencyCode: "USD", renewalDate: today,
                                     reminderDays: 7, reminderStages: stages, notes: "Invisible note",
                                     customSchedule: LedgerCustomSchedule(kind: .dayInterval, interval: 10),
                                     priceChanges: [LedgerPriceChange(date: date("2024-03-10"), amount: 15, calendar: calendar)],
                                     advisory: SubscriptionAdvice(usage: .rarely), calendar: calendar)
            var paid = LedgerPayment(subscriptionID: first.id, subscriptionName: first.name, date: today, amount: 9,
                                     currencyCode: "USD", billingDate: today, calendar: calendar)
            paid.settlement = LedgerPayment.Settlement(source: "USD", currency: "EUR", reference: nil, actual: 8)
            let second = Subscription(name: "News", amount: 100, currencyCode: "USD", cycle: .yearly,
                                      renewalDate: date("2025-01-01"), calendar: calendar)
            let ledger = LedgerSnapshot(subscriptions: [first, second], budgets: ["USD": 50], payments: [paid])
            let copy = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(ledger))
            precondition(copy == ledger && copy.version == 8)
            let rated = LedgerExchangeRates(date: "2024-02-29", unitsPerUSD: ["USD": 1])
            let locale = Locale(identifier: "en_US")
            let data = OrbitDigest.project(ledger, now: today, rates: rated, currency: "USD", calendar: calendar, locale: locale)!
            let page = data.page(on: today, zone: calendar.timeZone)!
            precondition(data.pages.count == 30 && data.page(on: data.expires, zone: calendar.timeZone) == nil)
            precondition(page.bills.first?.amount == LedgerFormatting.amount(15, currencyCode: "USD", locale: locale))
            precondition(page.available == LedgerFormatting.amount(41, currencyCode: "USD", locale: locale))
            precondition(data.pages[1].forecast == LedgerFormatting.amount(45, currencyCode: "USD", locale: locale))
            let json = try JSONEncoder().encode(data)
            let shared = String(decoding: json, as: UTF8.self)
            precondition(!shared.contains(first.id.uuidString) && !shared.contains(first.notes) && !shared.contains("News"))
            let decoded = try JSONDecoder().decode(OrbitDigest.self, from: json)
            precondition(decoded == data)
            let archived = try LedgerBatch.archive(true).applying([first, second], to: ledger)
            precondition(archived.subscriptions.allSatisfy { $0.isArchived } && archived.payments == ledger.payments)
            let paused = try LedgerBatch.trackingPaused(true).applying([first], to: ledger)
            precondition(paused.subscriptions[0].isTrackingPaused && !paused.subscriptions[1].isTrackingPaused)
            let quiet = try LedgerBatch.reminders(nil, nil).applying([first], to: ledger)
            precondition(quiet.subscriptions[0].reminderStages == nil && quiet.subscriptions[0].reminderDays == nil)
            let recategorized = try LedgerBatch.category(.storage).applying([first, second], to: ledger)
            precondition(recategorized.subscriptions.allSatisfy { $0.category == .storage })
            first.amount = 20
            precondition((try? LedgerBatch.archive(true).applying([second, first], to: ledger)) == nil)
            precondition((try? LedgerBatch.reminders(1, stages).applying([second], to: ledger)) == nil)
        }
        print("Batch consistency, v8 round trip and private widget projection passed")
    }
}
