import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
struct CoreTests {
    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func orbitDissolves() throws {
        let effects = OrbitDissolve.allCases
        try expect(effects.count == 12 && Set(effects.map { $0.ink.motion }).count == 12, "Every Orbit cover has its own effect")
        var signatures = Set<[Int]>()
        for profile in effects {
            let path = "SubLedger/Assets.xcassets/\(profile.rawValue).imageset/\(profile.rawValue).png"
            let image = try Data(contentsOf: URL(fileURLWithPath: path))
            try expect(image.count > 24 && Array(image[16..<24]) == [0, 0, 3, 132, 0, 0, 2, 28],
                       "Orbit artwork is 900 by 540 pixels")
            var signature: [Int] = []
            for i in 0...40 {
                let y = CGFloat(i) / 40
                try expect(abs(profile.edge(at: y)) <= 0.045001, "Erosion stays inside the live mask strip")
                let x = CGFloat((i * 13) % 41) / 40
                let path = profile.path(x: x, y: y, family: 1 - x, variation: y, jitter: y * 2 - 1)
                let start = path.offset(at: 0)
                try expect(start.x == 0 && start.y == 0, "Dust starts on the original ink")
                for step in 1...12 {
                    let p = path.offset(at: CGFloat(step) / 12)
                    try expect(p.x.isFinite && p.y.isFinite && abs(p.x) < 2 && abs(p.y) < 2, "Bounded particle trajectory")
                    signature.append(Int(p.x * 1000))
                    signature.append(Int(p.y * 1000))
                }
                if profile == .singularity {
                    let p = path.offset(at: 1)
                    try expect(abs(x + p.x - 0.69) < 0.00001 && abs(y + p.y - 0.48) < 0.00001, "Gravity well converges")
                }
            }
            try expect(signatures.insert(signature).inserted, "No two Orbit effects use the same movement")
        }
        try expect(OrbitDissolve.duration(for: "simple") < OrbitDissolve.duration(for: "standard") &&
                   OrbitDissolve.duration(for: "immersive") > OrbitDissolve.duration(for: "standard"), "Preview respects speed")
    }

    private static func orbitCoverMotion() throws {
        // Compare visible paths independently of their colours and layer order.
        for material in CoverMaterial.allCases {
            let finish = OrbitScene(material: material, accent: 0xFFEDCC, seed: 97)
            try expect(!finish.tracks.isEmpty && finish.tracks.allSatisfy {
                $0.duration > 0 && $0.start + $0.duration <= finish.duration + 1e-6 && $0.points.allSatisfy(\.isFinite)
            }, "Every material has a bounded, finite highlight")
        }
        var signatures = Set<Set<[Int]>>()
        for profile in OrbitDissolve.allCases {
            let scene = OrbitScene(profile)
            let name = profile.rawValue
            try expect(scene == OrbitScene(profile), "\(name) replays deterministically")
            try expect(scene.duration > 0 && scene.duration <= 4.8 && (1...80).contains(scene.tracks.count),
                       "\(name) has a finite playback and bounded layer count")
            var paths = Set<[Int]>()
            for track in scene.tracks {
                let points = track.points
                try expect(points.count >= 4 && points.count.isMultiple(of: 2) && points.allSatisfy(\.isFinite),
                           "\(name) contains complete, finite coordinate pairs")
                try expect(track.start >= 0 && track.duration > 0 && track.start + track.duration <= scene.duration + 1e-6,
                           "\(name) finishes every track before playback ends")
                try expect([track.width, track.aspect, track.angle, track.alpha, track.tail].allSatisfy(\.isFinite) &&
                           track.width > 0 && track.aspect > 0 && (0...1).contains(track.alpha) &&
                           (track.kind != .trail || track.tail > 0), "\(name) has valid sprite and stroke parameters")

                // A beam illuminates a fixed curve. Only moving lights and
                // travelling strokes count towards the motion signature.
                guard track.kind != .beam, track.alpha > 0 else { continue }
                let segments = points.count / 2 - 1
                var path: [Int] = []
                for step in 0...20 {
                    let t = Double(step) / 20
                    let sample = Double(segments) * t
                    let i = min(Int(sample), segments - 1)
                    let f = sample - Double(i)
                    let x = points[2 * i] * (1 - f) + points[2 * i + 2] * f
                    let y = points[2 * i + 1] * (1 - f) + points[2 * i + 3] * f
                    try expect(x.isFinite && y.isFinite, "\(name) interpolates through its final keyframe")
                    if (0.15...0.85).contains(t) && (0...900).contains(x) && (0...540).contains(y) {
                        path.append(Int(x.rounded()))
                        path.append(Int(y.rounded()))
                    }
                }
                if path.count >= 4 && stride(from: 2, to: path.count, by: 2).contains(where: {
                    abs(path[$0] - path[0]) + abs(path[$0 + 1] - path[1]) >= 12
                }) { paths.insert(path) }
            }
            try expect(!paths.isEmpty, "\(name) moves across visible artwork beyond a static pulse")
            try expect(signatures.insert(paths).inserted, "\(name) has distinct on-card motion")
            _ = try JSONEncoder().encode(scene)
        }
    }

    private static func orbitEntrance() throws {
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(a.x - b.x, a.y - b.y)
        }
        let portrait = CGRect(x: 0, y: 0, width: 393, height: 852)
        let card = CGRect(x: 66, y: 201, width: 311, height: 311 / 1.586)
        let dot = CGPoint(x: 38, y: card.minY + 83.5)
        let left = OrbitEntrance(bounds: portrait, card: card, pin: dot, radius: 22)
        let rightCard = card.offsetBy(dx: -50, dy: 0)
        let rightDot = CGPoint(x: portrait.maxX - dot.x, y: dot.y)
        let right = OrbitEntrance(bounds: portrait, card: rightCard, pin: rightDot, radius: 22)
        let noRail = OrbitEntrance(bounds: portrait, card: card, pin: nil, radius: 22)
        let empty = OrbitEntrance(bounds: portrait, card: nil, pin: dot, radius: 22)
        let landscape = CGRect(x: 0, y: 0, width: 852, height: 393)
        let clipped = OrbitEntrance(bounds: landscape, card: CGRect(x: 166, y: 145, width: 570, height: 359),
                                    pin: CGPoint(x: 138, y: 228), radius: 22)
        try expect(abs(OrbitEntrance.duration - 1.16) < 0.0001, "Launch timing matches the preview")
        try expect(left.revealsCard && right.revealsCard && left.card == card && right.card == rightCard &&
                   distance(left.star(at: 1), dot) < 0.001 && distance(right.star(at: 1), rightDot) < 0.001,
                   "Both date rail directions land on the measured light")
        try expect(noRail.revealsCard && noRail.pin == nil &&
                   distance(noRail.star(at: 1), CGPoint(x: card.minX, y: card.minY + 22)) < 0.001,
                   "Without a rail the light settles on the card")
        try expect(OrbitEntrance(bounds: portrait, card: card, pin: left.center, radius: 22).pin == nil,
                   "Ignore a stale rail point outside the row")
        for (path, bounds) in [(empty, portrait), (clipped, landscape)] {
            try expect(!path.revealsCard && path.pin == nil && bounds.contains(path.card) &&
                       distance(CGPoint(x: path.card.midX, y: path.card.midY), path.center) < 0.001,
                       "Missing and partially offscreen cards fall back to the centered reveal")
        }

        let steps = Int(ceil(120 * OrbitEntrance.duration))
        for path in [left, right, noRail, empty, clipped] {
            let tip = CGPoint(x: path.center.x + 51.4, y: path.center.y - 41.4)
            let initial = path.contour(at: 0), final = path.contour(at: 1)
            try expect(initial.count == 25 && final.count == 25 && distance(initial[0], tip) < 0.001 &&
                       distance(path.star(at: 0), tip) < 0.001, "The eight cubics start under the launch mark's star")
            for points in [initial, final] {
                for i in stride(from: 0, to: 24, by: 3) {
                    let a = points[(i + 23) % 24], b = points[i], c = points[i + 1]
                    let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
                    let dot = (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y)
                    try expect(abs(cross) < 0.001 && dot > 0, "Adjacent cubic tangents agree, including the seam")
                }
            }
            try expect(distance(final[0], CGPoint(x: path.card.maxX - 22, y: path.card.minY)) < 0.001 &&
                       distance(final[12], CGPoint(x: path.card.minX + 22, y: path.card.maxY)) < 0.001,
                       "The orbit reaches opposite corners of the card")
            try expect(distance(path.star(at: 0.57999), path.star(at: 0.58001)) < 0.1,
                       "The star crosses the first corner without skipping between cubic segments")
            var previous = tip
            for frame in 0...steps {
                let t = CGFloat(frame) / CGFloat(steps)
                let star = path.star(at: t)
                try expect(star.x.isFinite && star.y.isFinite && distance(previous, star) < 18,
                           "The light moves continuously at the display sample rate")
                previous = star
                for lane: CGFloat in [-1, 0, 1] {
                    let points = path.contour(at: t, lane: lane)
                    try expect(points.count == 25 && distance(points[0], points[24]) < 0.001 &&
                               points.allSatisfy { $0.x.isFinite && $0.y.isFinite }, "Each moving ribbon stays closed")
                    if frame == steps {
                        try expect(zip(points, final).allSatisfy { distance($0, $1) < 0.001 },
                                   "All ribbons finish on a single outline")
                    }
                }
            }
        }
    }

    static func main() throws {
        #if LEDGER_INTEGRATION
        ServiceTests.main()
        try CloudTests.main()
        try AdvisorTests.main()
        try RateTests.main()
        try CycleTests.main()
        try ReminderTests.main()
        try IntegrationTests.run()
        try AnnualTests.run()
        try FamilyTests.run()
        try MotionTests.run()
        try FutureTests.run()
        try CalendarActivityTests.run()
        try CommandTests.run()
        try CoverTests.run()
        #endif
        try appLanguageResolution()
        try localReminderTiming()
        try reminderEventsAndSnoozes()
        try trialCardAndHistory()
        try recurrences()
        try draftSchedule()
        try extendedBillingCycles()
        try weeklyRecurrenceYearLimit()
        try mixedCurrencyAnalytics()
        try overviewExchangeRates()
        try convertedOverviewTotals()
        try paymentStatements()
        try statementComparisons()
        try comparisonCurrencies()
        try linkedRefunds()
        try linkedRefundStorage()
        try statementCurrencyAndDates()
        try spendMixBalances()
        try spendMixRounding()
        try currencyDisplayKeepsLedgerPrecision()
        try monthCalendar()
        try iCalendarExport()
        try forecastCSVExport()
        try forecastBoundariesAndRoundTrip()
        try legacyForecastFixture()
        try inputValidation()
        try storageAndExport()
        try archiveAndDeckOrder()
        try orbitTimeline()
        try orbitDissolves()
        try orbitCoverMotion()
        try orbitEntrance()
        try paymentsAndFinanceOverview()
        try pendingRenewalsExcludeSettledCharges()
        try remainingMonthAndWeeklyBalances()
        try renewalWeekLocalDates()
        try renewalYearForecast()
        try recurringSavingsPreview()
        try lifecycleProjections()
        try billingEligibility()
        try occurrenceReviewsAndTimeline()
        try outstandingBalanceFocus()
        try historicalBalanceFocus()
        try historicalActionsAndCivilDays()
        try linkedQuotePreservation()
        try datedPrices()
        try priceProjection()
        try datedPriceCorrections()
        try datedPriceBackups()
        try expectedBillBackfill()
        try versionFourRecycleAndTimeline()
        try portableCardCover()
        try importRecoveryLifecycle()
        try ordinarySavePreservesExternalLedgerChanges()
        try checkpointRetentionPreservesHealthyFallback()
        print("Core tests passed")
    }

    private static func trialCardAndHistory() throws {
        let cal = calendar("America/Los_Angeles")
        let now = day(2026, 3, 6, in: cal)
        let end = day(2026, 3, 8, in: cal)
        let due = day(2026, 3, 12, in: cal)
        var plan = Subscription(name: "Trial", amount: 24, currencyCode: "USD", cycle: .quarterly,
                                renewalDate: due, trialEndDate: end, autoRenew: true, calendar: cal)
        let quote = LedgerBillingReview(subscriptionID: plan.id, date: due, amount: 16, currencyCode: "EUR", calendar: cal)
        let paid = LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: now, amount: 3,
                                 currencyCode: "EUR", billingDate: due, calendar: cal)
        let snapshot = LedgerSnapshot(subscriptions: [plan], payments: [paid], billingReviews: [quote])
        let state = LedgerAnalytics.lifecycleState(for: plan, in: snapshot, on: now, calendar: cal)
        try expect(state.focusDate == end && state.trialBalancePreview?.date == due &&
                   state.trialBalancePreview?.amount == 13 && state.trialBalancePreview?.currencyCode == "EUR",
                   "Trial card distinguishes trial end from the next outstanding bill and respects prepayments")
        var prepaid = snapshot
        prepaid.payments.append(LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: now,
                                               amount: 13, currencyCode: "EUR", billingDate: due, calendar: cal))
        let next = day(2026, 6, 12, in: cal)
        let rolled = LedgerAnalytics.lifecycleState(for: plan, in: prepaid, on: now, calendar: cal)
        try expect(rolled.trialBalancePreview?.date == next && rolled.trialBalancePreview?.amount == 24 &&
                   rolled.trialBalancePreview?.currencyCode == "USD", "A prepaid first bill is never due a second time")
        var skipped = snapshot
        skipped.billingReviews[0].state = .skipped
        try expect(LedgerAnalytics.lifecycleState(for: plan, in: skipped, on: now, calendar: cal).trialBalancePreview?.date == next,
                   "A skipped first bill advances the trial estimate to the next scheduled renewal")
        var endsToday = plan
        endsToday.trialEndDate = day(2026, 3, 12, in: LedgerCalendar.current)
        prepaid.subscriptions = [endsToday]
        prepaid.billingReviews.append(LedgerBillingReview(subscriptionID: plan.id, date: next, amount: 19,
                                                           currencyCode: "GBP", calendar: cal))
        let sameDay = LedgerAnalytics.lifecycleState(for: endsToday, in: prepaid, on: due, calendar: cal)
        try expect(sameDay.billing?.state == .paid && sameDay.trialBalancePreview?.date == next &&
                   sameDay.trialBalancePreview?.currencyCode == "GBP" && sameDay.trialBalancePreview?.amount == 19,
                   "Keep today's paid status and show the next bill's own quote on the last day of the trial")
        var disputed = snapshot
        disputed.billingReviews[0].state = .disputed
        try expect(LedgerAnalytics.lifecycleState(for: plan, in: disputed, on: now, calendar: cal).trialBalancePreview == nil,
                   "A disputed quote cannot promise a trial conversion amount")
        for mode in [SubscriptionLifecycle.RenewalMode.disabled, .manual, .notApplicable] {
            plan.lifecycle = SubscriptionLifecycle(renewalMode: mode)
            let off = LedgerAnalytics.lifecycleState(for: plan, in: snapshot, on: now, calendar: cal)
            try expect(off.trialBalancePreview == nil, "A final bill must not look like an automatic renewal")
        }
        let entry = "已归档 · 订阅中 · 每月 · 已开启 · 2026-03-12 · USD 24 · 未设置提醒 · 退款 · 提前 3 天提醒 · 有效"
        let display = LedgerLifecycleEvent.Kind.edited.displayValue(entry)
        try expect(display.hasPrefix("已归档 · ") && display.contains(" · 未设置提醒 · 退款 · ") &&
                   display.contains(LedgerLocalization.format("提前 %lld 天提醒", 3)) &&
                   LedgerLifecycleEvent.Kind.reviewed.displayValue("refundPending") == LedgerBillingReview.State.refundPending.title &&
                   LedgerLifecycleEvent.Kind.archived.displayValue("未归档") == LedgerLocalization.text("未归档") &&
                   LedgerLifecycleEvent.Kind.edited.displayValue("Custom · 已归档") == "Custom · 已归档",
                   "Localize system details without translating user labels or unknown legacy content")
    }

    private static func localReminderTiming() throws {
        let zone = calendar("America/Los_Angeles")
        let event = day(2026, 3, 9, in: zone)
        try expect(LedgerReminderClock(minutes: nil).minutes == 540 &&
                   LedgerReminderClock(minutes: 1440).minutes == 540 &&
                   LedgerReminderClock(minutes: -1).minutes == 540, "Existing reminder default and invalid inputs")
        let custom = LedgerReminderClock(minutes: 18 * 60 + 42)
        guard let evening = custom.date(for: event, lead: 1, calendar: zone),
              let spring = LedgerReminderClock(minutes: 150).date(for: event, lead: 1, calendar: zone) else {
            throw Failure(message: "Expected local schedule across the DST boundary")
        }
        try expect(zone.component(.day, from: evening) == 8 && zone.component(.hour, from: evening) == 18 &&
                   zone.component(.minute, from: evening) == 42, "Lead time is measured in local days")
        try expect(zone.component(.day, from: spring) == 8 && zone.component(.hour, from: spring) == 3,
                   "A missing 02:30 advances to a valid instant on that day")
        try expect(LedgerReminderClock(minutes: 0).date(for: event, lead: 0, calendar: zone) == zone.startOfDay(for: event),
                   "Midnight is a valid user preference")
        var plan = Subscription(name: "Reminder", amount: 1, renewalDate: event)
        try expect(LedgerReminderClock.canDefer(plan), "An active reminder can be deferred")
        plan.status = .cancelled
        try expect(!LedgerReminderClock.canDefer(plan), "An old notification cannot restart a cancelled reminder")
        plan.status = .active
        plan.lifecycle = SubscriptionLifecycle(trackingPaused: true)
        try expect(!LedgerReminderClock.canDefer(plan), "Pausing reminders blocks old snooze actions")
        plan.lifecycle = nil
        plan.reminderDays = nil
        try expect(!LedgerReminderClock.canDefer(plan), "Disabling reminders blocks old snooze actions")
    }

    private static func reminderEventsAndSnoozes() throws {
        let zone = calendar("America/Los_Angeles")
        let today = day(2026, 3, 7, in: zone)
        let tomorrow = day(2026, 3, 8, in: zone)
        let later = day(2026, 3, 9, in: zone)
        let plan = Subscription(name: "Reminder", amount: 24, currencyCode: "USD", cycle: .once,
                                renewalDate: later, reminderDays: 1, calendar: zone)
        var ledger = LedgerSnapshot(subscriptions: [plan])
        func events() -> [LedgerReminderEvent] {
            LedgerAnalytics.reminderEvents(ledger, from: today, through: later, asOf: today, calendar: zone)
        }
        func canDefer(_ event: LedgerReminderEvent) -> Bool {
            LedgerReminderClock.isCurrent(event.id, in: ledger, snoozing: true, now: today, calendar: zone)
        }
        guard let original = events().first else { throw Failure(message: "Missing charge reminder") }
        try expect(original.date == later && original.lead == 1 && canDefer(original), "A pending charge supports deferral")
        ledger.subscriptions[0].name = "Updated · household"
        ledger.subscriptions[0].reminderDays = 0
        let revised = LedgerReminderClock.currentEvent(original.id, in: ledger, snoozing: false, now: today, calendar: zone)
        try expect(revised?.name == "Updated · household" && revised?.lead == 0,
                   "A foreground banner rechecks the current service name and lead even when event identity is unchanged")
        ledger.subscriptions = [plan]
        let tokyo = calendar("Asia/Tokyo")
        try expect(LedgerReminderClock.isCurrent(original.id, in: ledger, snoozing: true,
                                                 now: day(2026, 3, 9, in: tokyo), calendar: tokyo),
                   "A snooze remains tied to the same civil day after travel and after its original lead time")
        let afterMidnight = day(2026, 3, 10, in: zone).addingTimeInterval(1800)
        try expect(!LedgerReminderClock.isCurrent(original.id, in: ledger, snoozing: true, now: afterMidnight, calendar: zone)
                   && LedgerReminderClock.isCurrent(original.id, in: ledger, snoozing: true, allowOvernight: true,
                                                    now: afterMidnight, calendar: zone),
                   "Honor an existing one-hour snooze across midnight without reviving yesterday's banner")
        ledger.subscriptions[0].renewalDate = day(2026, 3, 10, in: LedgerCalendar.current)
        try expect(!canDefer(original), "An old banner cannot snooze a rescheduled charge")
        ledger.subscriptions = [plan]
        var review = LedgerBillingReview(subscriptionID: plan.id, date: later, amount: 16, currencyCode: "EUR", calendar: zone)
        ledger.billingReviews = [review]
        func payment(_ value: Decimal, _ currency: String, _ bill: Date) -> LedgerPayment {
            LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: today, amount: value,
                          currencyCode: currency, billingDate: bill, calendar: zone)
        }
        ledger.payments = [payment(24, "USD", later), payment(3, "EUR", later)]
        try expect(canDefer(original), "Partial payment and unrelated currency do not settle a bill")
        ledger.payments.append(payment(13, "EUR", later))
        try expect(!canDefer(original) && events().isEmpty, "The last payment retires both reminders and snoozes")
        ledger.subscriptions[0].trialEndDate = day(2026, 3, 9, in: LedgerCalendar.current)
        guard let trial = events().first else { throw Failure(message: "Expected independent trial reminder") }
        ledger.payments = []
        try expect(events().count == 1 && trial.kind == .trial && canDefer(trial) && !canDefer(original),
                   "Same-day trial takes priority and cannot be mistaken for a charge")
        ledger.subscriptions = [plan]
        for status in [LedgerBillingReview.State.skipped, .voided, .disputed, .refundPending] {
            review.state = status
            ledger.billingReviews = [review]
            try expect(events().isEmpty && !canDefer(original), "An inactive bill must not generate a charge reminder")
        }

        ledger.subscriptions = [Subscription(id: plan.id, name: plan.name, amount: 24, currencyCode: "USD",
                                               cycle: .once, renewalDate: today, reminderDays: 3, calendar: zone)]
        let failed = LedgerBillingReview(subscriptionID: plan.id, date: today, amount: 16, currencyCode: "EUR",
                                         state: .failed, retryOn: tomorrow, graceEndsOn: later, calendar: zone)
        ledger.billingReviews = [failed]
        guard let retry = events().first(where: { $0.kind == .retry }),
              let grace = events().first(where: { $0.kind == .graceEnd }) else {
            throw Failure(message: "Missing short-notice retry or grace reminder")
        }
        try expect(events().count == 2 && retry.lead == 0 && grace.lead == 0 && canDefer(retry) && canDefer(grace),
                   "Short-notice retries use the event day without repeating the failed charge")
        ledger.billingReviews[0].retryOn = nil
        try expect(!canDefer(retry) && canDefer(grace), "Changing one event leaves the other snooze intact")
        ledger.billingReviews = [LedgerBillingReview(subscriptionID: plan.id, date: today, amount: 16, currencyCode: "EUR",
                                                     state: .failed, retryOn: tomorrow, calendar: zone)]
        ledger.subscriptions[0].lifecycle = SubscriptionLifecycle(graceEndsOn: tomorrow, calendar: zone)
        let overlap = events()
        try expect(overlap.count == 1 && overlap.first?.kind == .graceEnd && overlap.first?.lead == 0,
                   "An overlapping service deadline must not suppress a short-notice retry")
        ledger.payments = [payment(16, "EUR", today)]
        try expect(events().count == 1 && events().first?.lead == 3,
                   "Settling a retry leaves the independent service deadline at its normal lead")
        ledger.subscriptions[0].lifecycle = nil
        ledger.billingReviews = [failed]
        try expect(events().isEmpty && !canDefer(retry) && !canDefer(grace), "Payment clears both review reminders")
        ledger.subscriptions[0].lifecycle = SubscriptionLifecycle(graceEndsOn: later, calendar: zone)
        try expect(events().count == 1 && events().first?.kind == .graceEnd && !canDefer(grace),
                   "Service grace is independent of an old bill's grace period")
        ledger.subscriptions[0].lifecycle?.trackingPaused = true
        try expect(events().isEmpty, "Paused tracking suppresses every reminder kind")

        let bill = day(2026, 3, 1, in: zone)
        let noon = today.addingTimeInterval(12 * 3600)
        let base = LedgerSnapshot(subscriptions: [Subscription(id: plan.id, name: plan.name, amount: 24,
            currencyCode: "USD", cycle: .once, renewalDate: bill, reminderDays: 3, calendar: zone)])
        ledger = base
        ledger.billingReviews = [LedgerBillingReview(subscriptionID: plan.id, date: bill, amount: 24, currencyCode: "USD",
                                                     state: .failed, retryOn: tomorrow, graceEndsOn: later, calendar: zone)]
        func retryEvents(at hour: Int = 9) -> [LedgerReminderEvent] {
            LedgerAnalytics.reminderEvents(ledger, from: today, through: later, asOf: noon, calendar: zone,
                                           clock: LedgerReminderClock(minutes: hour * 60))
        }
        ledger.appendLifecycleEvents(from: base, on: noon)
        let late = retryEvents()
        try expect(late.count == 2 && late.allSatisfy { $0.lead == 0 },
                   "A late first entry can still schedule the upcoming retry and grace day")
        try expect(late.allSatisfy {
            LedgerReminderClock.currentEvent($0.id, in: ledger, snoozing: false, now: noon, calendar: zone,
                                             clock: LedgerReminderClock(minutes: 540))?.lead == 0
        }, "Foreground delivery preserves the event-day fallback for a retry first logged after its reminder time")
        ledger.lifecycleEvents = []
        ledger.appendLifecycleEvents(from: base, on: day(2026, 3, 5, in: zone).addingTimeInterval(10 * 3600))
        let mixed = retryEvents()
        try expect(mixed.first(where: { $0.kind == .retry })?.lead == 0 &&
                   mixed.first(where: { $0.kind == .graceEnd })?.lead == 3,
                   "Only the lead that had already elapsed at creation falls back to the event day")
        let previous = ledger
        ledger.billingReviews[0].note = "Followed up"
        ledger.appendLifecycleEvents(from: previous, on: noon)
        let edited = retryEvents(at: 11)
        try expect(edited.count == 2 && edited.allSatisfy { $0.lead == 3 },
                   "A later local reminder hour and a note edit must not replay an earlier warning")
    }

    private static func appLanguageResolution() throws {
        let regional = Locale(identifier: "fr_CA")
        let french = LedgerLocalization.resolve(preference: "", preferredLanguages: ["sw-KE", "fr-CA"], systemLocale: regional)
        try expect(french.language == .french && french.locale.regionCode == "CA",
                   "Follow System uses the first supported language and preserves its regional format")
        let fallback = LedgerLocalization.resolve(preference: "", preferredLanguages: ["sw-KE"], systemLocale: regional)
        try expect(fallback.language == .english, "An unsupported system language falls back to English")
        let hongKong = LedgerLocalization.resolve(preference: "", preferredLanguages: ["zh-HK"], systemLocale: Locale(identifier: "zh_HK"))
        try expect(hongKong.language == .traditionalChinese && hongKong.locale.regionCode == "HK",
                   "Traditional Chinese language matching preserves Hong Kong date and currency conventions")
        let simplified = LedgerLocalization.resolve(preference: "", preferredLanguages: ["zh-Hans-SG"], systemLocale: Locale(identifier: "zh_SG"))
        try expect(simplified.language == .simplifiedChinese, "An explicit Simplified Chinese script tag takes precedence")
        let arabic = LedgerLocalization.resolve(preference: "ar", preferredLanguages: ["en-US"], systemLocale: Locale(identifier: "en_US"))
        try expect(arabic.language.isRightToLeft && arabic.locale.regionCode == "SA" && arabic.calendar.identifier == .gregorian,
                   "Manual Arabic selection mirrors the UI and preserves Gregorian billing dates")
        let brazilian = LedgerLocalization.resolve(preference: "", preferredLanguages: ["pt-PT"], systemLocale: Locale(identifier: "pt_PT"))
        try expect(brazilian.language == .brazilianPortuguese && brazilian.locale.regionCode == "BR",
                   "Portuguese uses the Brazilian catalog and number conventions")
    }

    private static func weeklyRecurrenceYearLimit() throws {
        let utc = calendar("UTC")
        let anchor = day(9999, 12, 22, in: utc)
        let lastWeeklyCharge = day(9999, 12, 29, in: utc)
        let afterLastCharge = day(9999, 12, 30, in: utc)
        let through = utc.date(byAdding: .day, value: 14, to: afterLastCharge) ?? afterLastCharge
        let weekly = Subscription(name: "每周", amount: 10, cycle: .weekly, renewalDate: anchor, calendar: utc)
        let biweekly = Subscription(name: "每两周", amount: 10, cycle: .biweekly, renewalDate: anchor, calendar: utc)
        let snapshot = LedgerSnapshot(subscriptions: [weekly, biweekly])
        var paused = weekly
        paused.status = .paused
        try expect(LedgerAnalytics.upcoming(snapshot, on: afterLastCharge, calendar: utc).isEmpty &&
                   weekly.renewalDates(from: anchor, through: through, calendar: utc) == [anchor, lastWeeklyCharge] &&
                   biweekly.renewalDates(from: anchor, through: through, calendar: utc) == [anchor] &&
                   paused.nextRenewal(on: anchor, calendar: utc) == nil &&
                   paused.lifecycleState(on: anchor, calendar: utc).phase == .paused,
                   "Weekly and biweekly forecasts respect year 9999 and open-ended pauses")
    }

    private static func extendedBillingCycles() throws {
        let saoPaulo = calendar("America/Sao_Paulo")
        let start = saoPaulo.startOfDay(for: day(2018, 11, 4, in: saoPaulo))
        let last = day(2018, 12, 2, in: saoPaulo)
        let biweekly = Subscription(name: "双周", amount: 6, cycle: .biweekly, renewalDate: start, calendar: saoPaulo)
        try expect(biweekly.renewalDates(from: start, through: last, calendar: saoPaulo) == [
            start, day(2018, 11, 18, in: saoPaulo), last
        ], "Biweekly billing keeps a 14-day civil interval across a midnight daylight saving gap")

        let utc = calendar("UTC")
        let anchor = day(2023, 8, 31, in: utc)
        let semiannual = Subscription(name: "半年", amount: 60, cycle: .semiannual, renewalDate: anchor, calendar: utc)
        try expect(semiannual.renewalDates(from: anchor, through: day(2024, 8, 31, in: utc), calendar: utc) == [
            anchor, day(2024, 2, 29, in: utc), day(2024, 8, 31, in: utc)
        ], "Semiannual billing clamps the anchored day when needed and recovers it afterward")

        let snapshot = LedgerSnapshot(subscriptions: [biweekly, semiannual])
        let totals = LedgerAnalytics.totals(snapshot)
        try expect(totals.first?.yearly == 276 && totals.first?.monthly == 23,
                   "Normalization uses 26 biweekly and two semiannual charges per year")
        let backup = try LedgerStorage.encodeBackup(snapshot)
        try expect(try LedgerStorage.decodeBackup(backup) == snapshot, "Version-one backups preserve the added cycle values")
    }

    private static func draftSchedule() throws {
        let utc = calendar("UTC")
        let anchor = day(2024, 1, 31, in: utc)
        let midday = anchor.addingTimeInterval(12 * 3600)
        var plan = Subscription(name: "Monthly", amount: 9, renewalDate: anchor, calendar: utc)
        try expect(LedgerDraftSchedule.charges(for: plan, on: midday, calendar: utc) == [
            anchor, day(2024, 2, 29, in: utc), day(2024, 3, 31, in: utc)
        ], "The preview includes today and restores the original anchor after a short month")
        let leap = Subscription(name: "Annual", amount: 29, cycle: .yearly,
                                renewalDate: day(2024, 2, 29, in: utc), calendar: utc)
        try expect(LedgerDraftSchedule.charges(for: leap, on: day(2026, 1, 1, in: utc), calendar: utc) == [
            day(2026, 2, 28, in: utc), day(2027, 2, 28, in: utc), day(2028, 2, 29, in: utc)
        ], "Annual previews resume leap day without drifting from the saved schedule")
        for status in [SubscriptionStatus.paused, .cancelled, .completed] {
            plan.status = status
            try expect(LedgerDraftSchedule.charges(for: plan, on: anchor, calendar: utc).isEmpty,
                       "Inactive drafts do not preview future charges")
        }
        let once = Subscription(name: "Once", amount: 3, cycle: .once, renewalDate: anchor, calendar: utc)
        try expect(LedgerDraftSchedule.charges(for: once, on: midday, calendar: utc) == [anchor] &&
                   LedgerDraftSchedule.charges(for: once, on: day(2024, 2, 1, in: utc), calendar: utc).isEmpty,
                   "A one-off appears only once and an overdue bill stays out of the upcoming schedule")

        let february = day(2024, 2, 29, in: utc)
        let saved = Subscription(name: "Month end", amount: 9, renewalDate: anchor, trialEndDate: anchor, calendar: utc)
        var trial = LedgerDraftSchedule(charge: anchor, end: anchor)
        trial.setEnd(february)
        try expect(trial.charge == anchor && !trial.hasTrialConflict(preserving: saved, mode: .enabled, calendar: utc),
                   "Correcting a saved trial must not move the recurring anchor or detach past payments")
        try expect(trial.hasTrialConflict(preserving: nil, mode: .enabled, calendar: utc) &&
                   trial.hasTrialConflict(preserving: saved, mode: .notApplicable, calendar: utc) &&
                   trial.hasTrialConflict(preserving: saved, mode: .disabled, calendar: utc),
                   "A new or nonrepeating charge cannot fall inside its free trial")
        trial.removeTrial()
        trial.restoreTrial(starting: midday, calendar: utc)
        try expect(trial.charge == anchor && trial.end == february,
                   "Toggling a saved trial off and back on restores its independent deadline")
        trial.alignCharge()
        trial.setEnd(day(2024, 3, 2, in: utc))
        try expect(trial.charge == trial.end, "Explicitly aligned dates stay together")
        trial.removeTrial()
        try expect(trial.charge == anchor && trial.end == nil, "Disabling an aligned trial restores the original date")
        trial.selectTrial(7, starting: anchor, calendar: utc)
        trial.selectTrial(14, starting: anchor, calendar: utc)
        trial.updateStart(day(2024, 2, 15, in: utc), calendar: utc)
        try expect(trial.charge == february && trial.end == february, "A changed start follows the most recent trial length")
        trial.removeTrial()
        trial.restoreTrial(starting: day(2024, 2, 15, in: utc), calendar: utc)
        try expect(trial.length == 14 && trial.end == february && trial.charge == february,
                   "Restoring a preset keeps the chosen duration and first charge")
        let manual = day(2024, 4, 1, in: utc)
        trial.setCharge(manual)
        trial.updateStart(february, calendar: utc)
        try expect(trial.charge == manual && trial.end == day(2024, 3, 14, in: utc),
                   "Changing a trial start preserves a separately chosen later charge")
        trial.selectTrial(30, starting: anchor, calendar: utc)
        trial.removeTrial()
        try expect(trial.charge == manual && trial.end == nil && trial.length == nil,
                   "Turning off a new preset restores the latest manually entered charge")

        let la = calendar("America/Los_Angeles")
        let spring = day(2025, 3, 8, in: la).addingTimeInterval(18 * 3600)
        let fall = day(2025, 11, 1, in: la)
        try expect(LedgerDraftSchedule.trialEnd(after: 7, starting: spring, calendar: la) == day(2025, 3, 15, in: la) &&
                   LedgerDraftSchedule.trialEnd(after: 7, starting: fall, calendar: la) == day(2025, 11, 8, in: la),
                   "Trial shortcuts count local calendar days and return local midnight across both clock changes")
        try expect(LedgerDraftSchedule.trialEnd(after: 0, starting: spring, calendar: la) == nil &&
                   LedgerDraftSchedule.trialEnd(after: 1, starting: day(9999, 12, 31, in: utc), calendar: utc) == nil,
                   "A trial shortcut cannot create an empty trial or a date outside the backup format")
    }

    private static func recurrences() throws {
        let utc = calendar("UTC")
        let anchor = day(2024, 1, 31, in: utc)
        let monthly = Subscription(name: "音乐", amount: 15, renewalDate: anchor, calendar: utc)
        try expect(monthly.nextRenewal(on: day(2024, 1, 1, in: utc), calendar: utc) == anchor,
                   "A renewal cannot precede the first charge")
        try expect(monthly.nextRenewal(on: day(2024, 2, 1, in: utc), calendar: utc) == day(2024, 2, 29, in: utc),
                   "A month-end renewal clamps to leap day")
        try expect(monthly.nextRenewal(on: day(2024, 3, 1, in: utc), calendar: utc) == day(2024, 3, 31, in: utc),
                   "A month-end renewal recovers its original day")

        let quarterly = Subscription(name: "剪辑", amount: 20, cycle: .quarterly, renewalDate: anchor, calendar: utc)
        try expect(quarterly.nextRenewal(on: day(2024, 3, 1, in: utc), calendar: utc) == day(2024, 4, 30, in: utc),
                   "Quarterly billing retains its three-month interval")

        let yearly = Subscription(name: "云盘", amount: 40, cycle: .yearly, renewalDate: day(2024, 2, 29, in: utc), calendar: utc)
        try expect(yearly.nextRenewal(on: day(2025, 1, 1, in: utc), calendar: utc) == day(2025, 2, 28, in: utc),
                   "Yearly leap-day billing has a nonleap fallback")
        try expect(yearly.nextRenewal(on: day(2028, 1, 1, in: utc), calendar: utc) == day(2028, 2, 29, in: utc),
                   "Yearly billing returns to leap day in the next leap year")

        let california = calendar("America/Los_Angeles")
        let start = day(2025, 3, 2, in: california)
        let end = day(2025, 3, 16, in: california)
        let weekly = Subscription(name: "每周", amount: 3, cycle: .weekly, renewalDate: start, calendar: california)
        try expect(weekly.renewalDates(from: start, through: end, calendar: california) == [
            start, day(2025, 3, 9, in: california), end
        ], "Weekly billing follows calendar days through daylight saving and includes both edges")
        let china = calendar("Asia/Shanghai")
        try expect(weekly.nextRenewal(on: day(2025, 3, 1, in: china), calendar: china) == day(2025, 3, 2, in: china),
                   "Billing dates retain their Gregorian day when changing time zones")

        let saoPaulo = calendar("America/Sao_Paulo")
        let gapDay = saoPaulo.startOfDay(for: day(2018, 11, 4, in: saoPaulo))
        let afterGap = day(2018, 11, 5, in: saoPaulo)
        let followingSunday = day(2018, 11, 11, in: saoPaulo)
        let lastSunday = day(2018, 11, 18, in: saoPaulo)
        let onGapDay = Subscription(name: "每周提醒", amount: 3, cycle: .weekly, renewalDate: gapDay, calendar: saoPaulo)
        try expect(onGapDay.nextRenewal(on: afterGap, calendar: saoPaulo) == followingSunday,
                   "A weekly anchor on a midnight daylight saving gap does not return a past charge")
        try expect(onGapDay.renewalDates(from: gapDay, through: lastSunday, calendar: saoPaulo) == [gapDay, followingSunday, lastSunday],
                   "A midnight daylight saving gap does not truncate weekly forecasts")
        let afterGapPlan = Subscription(name: "Weekly", amount: 3, cycle: .weekly, renewalDate: afterGap, calendar: saoPaulo)
        try expect(afterGapPlan.lifecycleState(on: gapDay, calendar: saoPaulo).daysRemaining == 1,
                   "Tomorrow is one civil day away even when today's first local hour is 01:00")
        let laterPlan = Subscription(name: "Later", amount: 3, cycle: .weekly,
                                     renewalDate: day(2018, 11, 8, in: saoPaulo), reminderDays: 3, calendar: saoPaulo)
        let later = laterPlan.lifecycleState(on: gapDay, calendar: saoPaulo)
        try expect(later.daysRemaining == 4 && later.primary == .active,
                   "A short day must not pull a renewal into a three-day warning window early")

        let once = Subscription(name: "单次", amount: 10, cycle: .once, renewalDate: anchor, calendar: utc)
        let today = day(2024, 2, 1, in: utc)
        try expect(once.isOverdue(on: today, calendar: utc), "Outstanding one-time charges become overdue")
        try expect(once.nextRenewal(on: today, calendar: utc) == anchor, "Upcoming summaries can include overdue charges")
        try expect(once.renewalDates(from: today, through: today, calendar: utc).isEmpty,
                   "Overdue charges do not enter later forecasts")
        var completed = once
        completed.status = .completed
        try expect(!completed.isOverdue(on: today, calendar: utc) && completed.nextRenewal(on: today, calendar: utc) == nil,
                   "Settled charges are no longer overdue")
        var paused = monthly
        paused.status = .paused
        try expect(paused.nextRenewal(on: today, calendar: utc) == nil, "Paused subscriptions do not renew")
    }

    private static func mixedCurrencyAnalytics() throws {
        let utc = calendar("UTC")
        let juneFirst = day(2026, 6, 1, in: utc)
        let juneLast = day(2026, 6, 30, in: utc)
        let records = [
            Subscription(name: "影音", amount: 15, renewalDate: juneFirst, calendar: utc),
            Subscription(name: "办公年付", amount: 120, currencyCode: "USD", cycle: .yearly, renewalDate: juneFirst, calendar: utc),
            Subscription(name: "每周服务", amount: 1, currencyCode: "USD", cycle: .weekly, renewalDate: juneFirst, calendar: utc),
            Subscription(name: "单笔服务", amount: 5, cycle: .once, renewalDate: juneFirst, calendar: utc),
            Subscription(name: "已取消服务", amount: 100, renewalDate: juneFirst, status: .cancelled, calendar: utc)
        ]
        let snapshot = LedgerSnapshot(subscriptions: records, budgets: ["CNY": 30, "EUR": 60])
        let totals = LedgerAnalytics.totals(snapshot)
        try expect(totals.map(\.currencyCode) == ["CNY", "EUR", "USD"], "Forecasts keep currencies and budget-only rows distinct")
        try expect(totals[0].monthly == 15 && totals[0].yearly == 180 && totals[0].budget == 30,
                   "Normalized costs exclude one-time and canceled entries")
        try expect(totals[1].monthly == 0 && totals[1].budget == 60, "A budget alone still appears in forecasts")
        try expect(totals[2].yearly == 172 && totals[2].budget == nil, "USD yearly costs sum only like currencies")

        let renewals = LedgerAnalytics.renewals(snapshot, from: juneFirst, through: juneLast, calendar: utc)
        try expect(renewals.count == 8, "Scheduled charges include every weekly and one-time occurrence")
        try expect(Set(renewals.map(\.id)).count == renewals.count, "Every charge has its own stable view identity")
        try expect(LedgerAnalytics.expenses(for: renewals) == ["CNY": 20, "USD": 125],
                   "Calendar-period expenses contain actual scheduled charges per currency")
        let upcoming = LedgerAnalytics.upcoming(snapshot, on: day(2026, 6, 2, in: utc), calendar: utc)
        try expect(upcoming.first?.isOverdue == true && upcoming.first?.subscription.cycle == .once,
                   "Past-due one-time charges sort before upcoming charges")
    }

    private static func overviewExchangeRates() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "SubLedger/ExchangeRates.json"))
        guard let rates = LedgerExchangeRates.decode(data),
              let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quotes = payload["usd"] as? [String: Any] else {
            throw Failure(message: "The offline currency table must work without a download")
        }
        let expected = ["zh-Hans": "CNY", "zh-Hant": "TWD", "en": "USD", "es": "EUR", "de": "EUR", "fr": "EUR",
                        "pt-BR": "BRL", "ja": "JPY", "ko": "KRW", "ar": "SAR", "hi": "INR", "id": "IDR", "ru": "RUB"]
        let british = Locale(identifier: "en_GB")
        for language in LedgerLanguage.allCases {
            let code = LedgerExchangeRates.displayCurrency(preference: language.rawValue, systemLocale: british)
            try expect(code == expected[language.rawValue] && rates.total(["USD": 1, "EUR": 1], in: code) != nil,
                       "Explicit \(language.rawValue) selects its own supported currency even on a British device")
        }
        try expect(LedgerExchangeRates.displayCurrency(preference: "", systemLocale: british) == "GBP" &&
                   LedgerExchangeRates.displayCurrency(preference: "", systemLocale: Locale(identifier: "de_CH")) == "CHF",
                   "Following the system respects the device region")

        func rejected(_ key: String, _ value: Any) throws -> Bool {
            var candidate = payload
            candidate[key] = value
            return LedgerExchangeRates.decode(try JSONSerialization.data(withJSONObject: candidate)) == nil
        }
        try expect(try rejected("date", "2026-02-30"), "Reject an impossible rate date")
        try expect(try rejected("usd", ["usd": 1]), "Reject an incomplete update")
        for (code, invalid) in [("usd", 2), ("eur", 0), ("cny", -1)] {
            var broken = quotes
            broken[code] = invalid
            try expect(try rejected("usd", broken), "Reject an invalid \(code) quote before replacing the offline table")
        }
    }

    private static func convertedOverviewTotals() throws {
        let rates = LedgerExchangeRates(date: "2026-06-01", unitsPerUSD: [
            "USD": 1, "EUR": Decimal(8) / 10, "CNY": 7, "JPY": 150
        ])
        let utc = calendar("UTC")
        let today = day(2026, 6, 1, in: utc)
        let radio = Subscription(name: "Radio", amount: 10, currencyCode: "USD", renewalDate: today, calendar: utc)
        let drive = Subscription(name: "Drive", amount: 8, currencyCode: "EUR", renewalDate: today, calendar: utc)
        let paid = LedgerPayment(subscriptionID: radio.id, subscriptionName: radio.name, date: today,
                                 amount: 10, currencyCode: "USD", billingDate: today, calendar: utc)
        let refund = LedgerPayment(subscriptionID: drive.id, subscriptionName: drive.name, date: today,
                                   amount: 12, currencyCode: "EUR", kind: .refund, calendar: utc)
        let snapshot = LedgerSnapshot(subscriptions: [radio, drive], budgets: ["USD": 10, "CNY": 50], payments: [paid, refund])
        guard let overview = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: utc) else {
            throw Failure(message: "The mixed-currency overview should be available")
        }
        let plan = overview.currentMonth.totals
        let timeline = OrbitTimeline(snapshot: snapshot, today: today, calendar: utc)
        try expect(plan == ["USD": 10, "EUR": 8] && timeline.forecast == plan &&
                   rates.total(plan, in: "CNY") == 140 && rates.total(plan, in: "USD") == 20 && rates.total(plan, in: "EUR") == 16,
                   "Overview and Orbit share the full monthly plan regardless of display currency")
        func combined(_ table: LedgerExchangeRates) -> LedgerCombinedOverview {
            LedgerCombinedOverview(report: overview, snapshot: snapshot, on: today, calendar: utc, rates: table, currency: "CNY")
        }
        let all = combined(rates)
        try expect(all.forecast == 140 && all.budget == 120 && all.remaining == 70 &&
                   all.monthlyCost == 140 && all.nextYear == 1_680 && all.missing.isEmpty,
                   "Combined budgets and projections respect linked payments without counting them twice")
        try expect(all.paid == -35 && all.trend.last?.net == -35 && all.trend.first?.hasRecords == false,
                   "A refund can make net spending negative while months without entries remain distinct")
        let partial = LedgerExchangeRates(date: rates.date, unitsPerUSD: ["CNY": 7, "USD": 1])
        let incomplete = combined(partial)
        try expect(incomplete.forecast == nil && incomplete.paid == nil && incomplete.budget == 120 &&
                   incomplete.missing == ["EUR"] && incomplete.trend.last?.hasRecords == true,
                   "A missing quote affects only dependent totals and never erases the presence of records")
        func accepts(_ date: String) -> Bool {
            rates.accepts(LedgerExchangeRates(date: date, unitsPerUSD: rates.unitsPerUSD), today: day(2026, 6, 2, in: utc))
        }
        try expect(accepts("2026-06-02") && !accepts("2026-05-31") && !accepts("2026-06-15") && !rates.accepts(partial, today: today),
                   "Only recent, complete updates can replace the cached rates")
        let cents: [String: Decimal] = ["EUR": Decimal(1) / 100, "JPY": 2]
        try expect(rates.total(cents, in: "USD") == Decimal(3) / 100 && rates.total(cents, in: "JPY") == 4,
                   "Round only the combined result to the target currency's minor unit")
        try expect(rates.total(["USD": 9, "GBP": 1], in: "CNY") == nil && rates.total(plan, in: "GBP") == nil,
                   "An unavailable source or target rate must not yield a partial total")
        try expect(rates.total([:], in: "USD") == 0 && rates.total(["GBP": 2, "EUR": 0], in: "GBP") == 2,
                   "Empty, zero and same-currency amounts do not need exchange rates")
    }

    private static func linkedRefunds() throws {
        for zone in ["America/Los_Angeles", "Pacific/Kiritimati", "Asia/Kathmandu"] {
            let cal = calendar(zone)
            let paidOn = day(2024, 2, 29, in: cal), returnedOn = day(2024, 3, 10, in: cal)
            let due = day(2024, 3, 1, in: cal)
            let plan = Subscription(name: "Radio", amount: 10, currencyCode: "USD", renewalDate: due, calendar: cal)
            let paid = LedgerPayment(subscriptionID: plan.id, subscriptionName: "Radio", date: paidOn,
                                     amount: 10, currencyCode: "USD", billingDate: due, calendar: cal)
            let other = LedgerPayment(subscriptionID: plan.id, subscriptionName: "Radio", date: paidOn,
                                      amount: 10, currencyCode: "USD", billingDate: due, calendar: cal)
            let small = Decimal(1) / 10_000
            func refund(_ amount: Decimal, on date: Date, for payment: LedgerPayment) -> LedgerPayment {
                LedgerPayment(subscriptionID: plan.id, subscriptionName: "Renamed", date: date,
                              amount: amount, currencyCode: "USD", kind: .refund,
                              billingDate: due, refundOf: payment.id, calendar: cal)
            }
            let first = refund(small, on: paidOn, for: paid)
            let last = refund(10 - small, on: returnedOn, for: paid)
            let separate = refund(3, on: returnedOn, for: other)
            let rows = [last, first, other, separate, paid]
            let index = LedgerRefundIndex(payments: rows)
            let noon = due.addingTimeInterval(12 * 3600)
            try expect(index.candidates(subscriptionID: plan.id, excluding: nil, currency: "USD", billingDate: noon,
                                        today: returnedOn, calendar: cal) == [other],
                       "A midday bill picker matches the same civil date and skips fully refunded payments")
            try expect(index.candidates(subscriptionID: plan.id, excluding: other.id, currency: nil,
                                        billingDate: nil, today: returnedOn, calendar: cal).isEmpty &&
                       index.candidates(subscriptionID: plan.id, excluding: nil, currency: "JPY",
                                        billingDate: nil, today: returnedOn, calendar: cal).isEmpty,
                       "Do not offer a self-reference or reinterpret an existing amount in another currency")
            let similar = refund(3, on: returnedOn, for: other)
            var originalEdit = separate
            originalEdit.paymentMethod = "Work"
            let differentBill = LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: paidOn,
                                              amount: 10, currencyCode: "USD", billingDate: returnedOn, calendar: cal)
            try expect(other.needsDuplicateCheck(in: [paid]) && similar.needsDuplicateCheck(in: rows) &&
                       !originalEdit.needsDuplicateCheck(in: [similar, separate]) && !differentBill.needsDuplicateCheck(in: rows) &&
                       !refund(3, on: returnedOn, for: paid).needsDuplicateCheck(in: rows),
                       "Warn about duplicate cash movements, not edits or separate confirmed bills and payments")
            try expect(index.source(for: last) == paid && index.refunds(for: paid) == [last, first] &&
                       index.remaining(for: paid) == 0 && index.remaining(for: paid, excluding: first.id) == small &&
                       index.remaining(for: paid, excluding: separate.id) == 0 && index.remaining(for: other) == 7 &&
                       index.remaining(for: last) == 0, "Only refunds explicitly tied to the payment consume its balance")
            let snapshot = LedgerSnapshot(payments: rows)
            try expect(try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(snapshot)) == snapshot,
                       "A detached payment keeps its refunds across backup even when the original comes last")
            let bill = LedgerSnapshot(subscriptions: [plan], payments: [first, paid, last])
            try expect(LedgerAnalytics.billingSummary(for: plan, dueOn: due, in: bill, on: due, calendar: cal).state == .partiallyRefunded &&
                       LedgerAnalytics.billingSummary(for: plan, dueOn: due, in: bill, on: returnedOn, calendar: cal).state == .refunded &&
                       LedgerAnalytics.actualExpenses(bill, from: due, through: returnedOn, calendar: cal)["USD"]?.net == -last.amount,
                       "A refund applies to its bill but reduces spending only in its transaction month")
            try rejects { try LedgerValidation.validatePayments(rows + [refund(small, on: returnedOn, for: paid)]) }
            try rejects { try LedgerValidation.validatePayments([paid, refund(1, on: day(2024, 2, 28, in: cal), for: paid)]) }
            try rejects { try LedgerValidation.validatePayments([paid, last, refund(1, on: returnedOn, for: last)]) }
            try rejects { try LedgerValidation.validatePayments([paid, refund(0, on: returnedOn, for: paid)]) }
            var changed = paid
            changed.amount -= small
            try rejects { try LedgerValidation.validatePayments([changed, first, last]) }
            changed = paid
            changed.billingDate = nil
            try rejects { try LedgerValidation.validatePayments([changed, last]) }
            var broken = last
            broken.refundOf = last.id
            try rejects { try LedgerValidation.validatePayments([paid, broken]) }
            broken = last
            broken.kind = .paid
            try rejects { try LedgerValidation.validatePayments([paid, broken]) }
            broken = last
            broken.currencyCode = "EUR"
            try rejects { try LedgerValidation.validatePayments([paid, broken]) }
            let unrelated = LedgerPayment(subscriptionID: UUID(), subscriptionName: "Radio", date: paidOn,
                                           amount: 10, currencyCode: "USD", billingDate: due, calendar: cal)
            try rejects { try LedgerValidation.validatePayments([unrelated, refund(1, on: due, for: unrelated)]) }
        }
    }

    private static func linkedRefundStorage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("ledger.json")
        let storage = LedgerStorage(fileURL: url)
        let paid = LedgerPayment(subscriptionID: UUID(), subscriptionName: "Cloud", amount: 12, currencyCode: "USD")
        var credit = LedgerPayment(subscriptionID: paid.subscriptionID, subscriptionName: "Cloud", date: paid.date,
                                   amount: 4, currencyCode: "USD", kind: .refund)
        let legacy = LedgerSnapshot(payments: [paid, credit])
        let data = try LedgerStorage.encodeBackup(legacy)
        try expect(!String(decoding: data, as: UTF8.self).contains("refundOf") &&
                   LedgerRefundIndex(payments: legacy.payments).remaining(for: paid) == 12,
                   "Unlinked refunds never acquire a guessed association")
        try storage.save(legacy)
        credit.refundOf = paid.id
        let linked = LedgerSnapshot(payments: [paid, credit])
        try storage.save(linked, replacing: legacy)
        let checkpoint = try storage.createCheckpoint(retaining: .seven)
        try expect(try storage.checkpointSnapshot(checkpoint) == linked,
                   "Linking an existing refund keeps its identity and survives a checkpoint")
        let orphan = LedgerSnapshot(payments: [credit])
        try rejects { try storage.save(orphan, replacing: linked) }
        try rejects { _ = try storage.restoreBackup(orphan, replacing: linked) }
        try expect(try storage.load() == linked, "Deleting a referenced payment leaves the original ledger intact")
        let invalidData = try JSONEncoder().encode(orphan)
        try rejects { _ = try LedgerStorage.decodeBackup(invalidData) }
        try invalidData.write(to: url)
        try rejects { _ = try storage.load() }
        let csv = String(decoding: LedgerStorage.exportPaymentCSV(linked), as: UTF8.self)
        try expect(!csv.contains(paid.id.uuidString) && !csv.contains(credit.id.uuidString),
                   "Refund links stay in ledger backups, never in transaction CSV")
    }

    private static func paymentStatements() throws {
        let local = calendar("America/Los_Angeles")
        let rates = LedgerExchangeRates(date: "2024-03-10", unitsPerUSD: ["USD": 1, "EUR": 0.5, "CNY": 7])
        let today = day(2024, 3, 10, in: local).addingTimeInterval(15 * 3600)
        let leapDay = day(2024, 2, 29, in: local)
        let deleted = UUID()
        func record(_ date: Date, _ amount: Decimal, _ code: String, _ kind: LedgerPayment.Kind = .paid,
                    _ name: String = "Café 北极星", method: String? = "工作 Card") -> LedgerPayment {
            LedgerPayment(subscriptionID: deleted, subscriptionName: name, date: date,
                          amount: amount, currencyCode: code, kind: kind, paymentMethod: method,
                          billingDate: leapDay, calendar: local)
        }
        // All records outlive their original subscription. Several entries
        // share a billing day but have different transaction dates.
        let earlier = record(day(2024, 1, 31, in: local), 20, "USD")
        let previous = record(leapDay, 5, "EUR")
        let priorRefund = record(day(2024, 2, 1, in: local), 1, "USD", .refund, "Other")
        let first = record(day(2024, 3, 1, in: local), 6, "USD", .paid, "Other", method: nil)
        let payment = record(today, 3, "EUR")
        let refund = record(today, 4, "EUR", .refund)
        let zero = record(day(2024, 3, 9, in: local), 0, "USD", .paid, "Free", method: nil)
        let tomorrow = record(day(2024, 3, 11, in: local), 8, "GBP")
        let next = record(day(2024, 4, 1, in: local), 2, "EUR")
        let payments = [tomorrow, refund, previous, zero, payment, first, next, earlier, priorRefund]
        func statement(_ month: Date?, query: String = "", kind: LedgerPayment.Kind? = nil) -> LedgerStatement {
            LedgerStatement(payments: payments, month: month, today: today, calendar: local,
                            rates: rates, currency: "USD", query: query, kind: kind)
        }
        let current = statement(today)
        let ordered = [payment, refund].sorted { $0.id.uuidString < $1.id.uuidString } + [zero, first]
        try expect(current.month == day(2024, 3, 1, in: local) && current.rows == ordered &&
                   current.futureRows.isEmpty && current.paidCount == 3 && current.refundCount == 1,
                   "A DST month includes today's payments in stable order, even for a deleted subscription")
        try expect(current.net == 4 && current.paid == 12 && current.refunded == 8 && current.previousNet == 9 &&
                   current.sources == ["EUR"] && current.converted && current.rateDate == rates.date &&
                   current.missing.isEmpty && !current.isFiltered,
                   "The current month stops at today but comparison includes the whole previous leap month")
        let snapshot = LedgerSnapshot(payments: payments)
        guard let report = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: local) else {
            throw Failure(message: "Expected an Overview with retained payments")
        }
        let overview = LedgerCombinedOverview(report: report, snapshot: snapshot, on: today, calendar: local,
                                             rates: rates, currency: "USD")
        try expect(current.amounts == report.currentMonthActual && current.net == overview.paid &&
                   current.previousNet == overview.trend.dropLast().last?.net,
                   "Statement and Overview include exactly the same transaction days and FX amounts")
        let single = LedgerStatement(payments: payments, month: today, today: today, calendar: local,
                                     rates: rates, currency: "USD", subscriptionID: deleted)
        try expect(single.isPartial && !single.isFiltered && single.rows == ordered && !current.isPartial,
                   "Per-subscription exports disclose a partial report without exposing a resettable filter")
        let futureOnly = statement(nil, query: "GBP")
        try expect(futureOnly.hasEntries && futureOnly.rows.isEmpty && futureOnly.futureRows == [tomorrow] &&
                   statement(day(2024, 4, 1, in: local)).isFutureMonth && !current.isFutureMonth && !futureOnly.isFutureMonth,
                   "Imported future payments remain discoverable, but later months cannot record payments")
        let filtered = statement(today, query: "  ｃＡｆＥ   北极  ＥＵＲ  CARD 工作 \n")
        try expect(filtered.isFiltered && filtered.rows == Array(ordered.prefix(2)) &&
                   filtered.net == -2 && filtered.previousNet == 10,
                   "Whole and partial search words span service, currency and payment method in both months")
        let refunds = statement(today, kind: .refund)
        try expect(refunds.isFiltered && refunds.rows == [refund] && refunds.net == -8 && refunds.previousNet == -1 &&
                   refunds.paid == 0 && refunds.refunded == 8 && refunds.paidCount == 0 && refunds.refundCount == 1,
                   "Refund filters keep the original record and compare like-for-like, preserving the sign")
        let absent = statement(today, query: "card", kind: .paid)
        try expect(absent.rows == [payment] && absent.net == 6, "A missing payment method is safe during filtering")
        let blank = statement(today, query: "\n    ")
        let empty = statement(today, query: "No match")
        let free = statement(today, query: "Free")
        try expect(!blank.isFiltered && blank.rows == current.rows && empty.net == nil && empty.paid == nil &&
                   empty.refunded == nil && empty.previousNet == nil && free.rows == [zero] &&
                   free.paidCount == 1 && free.net == 0 && free.previousNet == nil,
                   "A zero transaction is distinct from no recorded activity")
        let all = statement(nil)
        try expect(all.month == nil && all.previousNet == nil && all.rows.count == 7 && all.net == 33 &&
                   all.futureRows == [next, tomorrow] && all.missing.isEmpty &&
                   statement(nil, query: "GBP").futureRows == [tomorrow] &&
                   statement(day(2024, 4, 1, in: local)).rows.isEmpty,
                   "Only All exposes future records for editing, never in totals or statement rows")

        func compare(_ report: LedgerStatement) -> LedgerMonthComparison? {
            LedgerMonthComparison(statement: report, today: today, calendar: local, rates: rates)
        }
        let future = statement(day(2024, 4, 1, in: local))
        try expect(compare(all) == nil && compare(empty) == nil && compare(future) == nil && all.previousRows.isEmpty,
                   "An all-time, two-empty-month or future report offers no comparison")
        guard let comparison = compare(current) else { throw Failure(message: "Expected a monthly comparison") }
        let sameDay = comparison.breakdown(through: nil, fullPrevious: false)
        let full = comparison.breakdown(through: nil, fullPrevious: true)
        try expect(comparison.lastDay == 10 && comparison.priorLength == 29 && comparison.currentLength == 31 &&
                   comparison.points.count == 10 && comparison.priorSeries.count == 29 &&
                   comparison.points[8].current == 6 && comparison.points[8].currentCount == 2 &&
                   comparison.points[9].current == 4 && comparison.points[9].previous == -1 &&
                   comparison.points[9].previousCount == 1 && comparison.priorSeries[28] == 9,
                   "The chart ends today across DST and keeps the full prior month separate")
        try expect(current.previousRows == [previous, priorRefund] && sameDay.delta == 5 && sameDay.previousDay == 10 &&
                   full.current == current.net && full.previous == current.previousNet && full.delta == -5 &&
                   full.changes.first?.previousRows == current.previousRows && full.changes.first?.currentRows == ordered,
                   "The statement, chart and drill-down agree even when the leap-day payment reverses the change")
        let match = compare(filtered)?.breakdown(through: nil, fullPrevious: true)
        let credits = compare(refunds)?.breakdown(through: nil, fullPrevious: false)
        try expect(match?.delta == -12 && match?.changes.first?.previousRows == [previous] &&
                   credits?.delta == -7 && credits?.changes.first?.previousRows == [priorRefund],
                   "Normalized search and refund filters restrict both months and their transaction lists")
        let oneSide = compare(free)?.breakdown(through: nil, fullPrevious: true)
        let otherSide = compare(statement(today, query: "USD", kind: .refund))?.breakdown(through: nil, fullPrevious: true)
        try expect(oneSide?.currentCount == 1 && oneSide?.previousCount == 0 && oneSide?.delta == nil &&
                   otherSide?.currentCount == 0 && otherSide?.previous == -1 && otherSide?.delta == nil,
                   "A single month of records never implies a change, even if its net was zero")
    }

    private static func statementComparisons() throws {
        let rates = LedgerExchangeRates(date: "2024-04-20", unitsPerUSD: ["USD": 1])
        for zone in ["UTC", "Pacific/Kiritimati", "America/Los_Angeles", "Australia/Lord_Howe"] {
            let local = calendar(zone)
            let today = day(2024, 4, 20, in: local)
            let first = UUID(), second = UUID()
            func paid(_ date: Date, _ amount: Decimal, _ id: UUID) -> LedgerPayment {
                LedgerPayment(subscriptionID: id, subscriptionName: "Radio", date: date, amount: amount,
                              currencyCode: "USD", calendar: local)
            }
            let original = paid(day(2024, 2, 29, in: local), 12, first)
            let refund = LedgerPayment(subscriptionID: first, subscriptionName: "Renamed", date: day(2024, 3, 4, in: local),
                                       amount: 3, currencyCode: "USD", kind: .refund, refundOf: original.id, calendar: local)
            let sameName = paid(day(2024, 3, 2, in: local), 4, second)
            let unchanged = paid(day(2024, 2, 28, in: local), 4, second)
            let payments = [original, sameName, unchanged, refund, paid(day(2024, 1, 31, in: local), 5, first),
                            paid(day(2023, 12, 1, in: local), 0, first)]
            func compare(_ date: Date, scope: UUID? = nil) throws -> LedgerMonthComparison {
                let report = LedgerStatement(payments: payments, month: date, today: today, calendar: local,
                                             rates: rates, currency: "USD", subscriptionID: scope)
                guard let comparison = LedgerMonthComparison(statement: report, today: today, calendar: local, rates: rates)
                else { throw Failure(message: "Missing historical comparison in " + zone) }
                return comparison
            }
            let march = try compare(day(2024, 3, 2, in: local))
            let final = march.breakdown(through: .max, fullPrevious: false)
            let start = march.breakdown(through: .min, fullPrevious: false)
            try expect(start.currentDay == 1 && start.changes.isEmpty && start.delta == nil &&
                       final.currentDay == 31 && final.previousDay == 29 && final.previous == 16 &&
                       march.points[27].previous == 4 && march.points[30].previous == 16,
                       "Out-of-range selections clamp to the local month and shorter February stops at leap day")
            try expect(final.delta == -15 && final.changes.map(\.id) == [first, second] &&
                       final.changes.map(\.delta) == [-15, 0] && final.changes.first?.name == "Renamed" &&
                       final.changes.first?.previousRows == [original] && final.changes.first?.currentRows == [refund],
                       "Linked credits stay in their actual month. Renamed and same-name subscriptions retain identity")
            let february = try compare(day(2024, 2, 29, in: local), scope: first)
            let january = try compare(day(2024, 1, 1, in: local))
            try expect(february.breakdown(through: nil, fullPrevious: false).previousCount == 0 &&
                       february.breakdown(through: nil, fullPrevious: true).delta == 7 &&
                       january.previousMonth == day(2023, 12, 1, in: local) &&
                       january.breakdown(through: nil, fullPrevious: false).delta == 5,
                       "Scope, a longer prior month and a real zero payment survive civil year boundaries")
            let firstDay = day(1, 1, 1, in: local)
            let earliest = LedgerStatement(payments: [paid(firstDay, 1, first)], month: firstDay, today: today,
                                           calendar: local, rates: rates, currency: "USD")
            try expect(LedgerMonthComparison(statement: earliest, today: today, calendar: local, rates: rates) == nil,
                       "Do not compare to dates before supported ledger years")
        }
    }

    private static func comparisonCurrencies() throws {
        let local = calendar("UTC")
        let today = day(2024, 6, 15, in: local)
        let rates = LedgerExchangeRates(date: "2024-06-15", unitsPerUSD: ["USD": 1, "EUR": 3])
        func entry(_ date: Date, _ code: String, _ amount: Decimal = 1) -> LedgerPayment {
            LedgerPayment(subscriptionID: UUID(), subscriptionName: "Radio", date: date, amount: amount,
                          currencyCode: code, calendar: local)
        }
        func compare(_ rows: [LedgerPayment]) throws -> LedgerMonthComparison {
            let report = LedgerStatement(payments: rows, month: today, today: today, calendar: local, rates: rates, currency: "USD")
            guard let result = LedgerMonthComparison(statement: report, today: today, calendar: local, rates: rates)
            else { throw Failure(message: "Missing currency comparison") }
            return result
        }
        let first = entry(day(2024, 6, 1, in: local), "EUR")
        let second = entry(day(2024, 6, 2, in: local), "EUR")
        let prior = entry(day(2024, 5, 1, in: local), "USD", 1.2345)
        let result = try compare([first, second, prior]).breakdown(through: nil, fullPrevious: false)
        let tie = [first.subscriptionID, second.subscriptionID].sorted { $0.uuidString < $1.uuidString }
        try expect(result.current == 0.67 && result.previous == 1.2345 && result.delta == -0.5645 &&
                   result.changes.map(\.id) == [prior.subscriptionID] + tie && result.roundingAdjustment == 0.01,
                   "Round the combined currency net once and reconcile equal contributions in stable ID order")
        let missing = try compare([first, prior, entry(today, "GBP"), entry(day(2024, 5, 31, in: local), "CNY")])
        let before = missing.breakdown(through: 14, fullPrevious: false)
        let after = missing.breakdown(through: nil, fullPrevious: false)
        let both = missing.breakdown(through: nil, fullPrevious: true)
        try expect(before.missing.isEmpty && before.current == 0.33 && missing.points[14].current == nil &&
                   after.missing == ["GBP"] && after.current == nil && after.previous == 1.2345 &&
                   after.delta == nil && after.changes.last?.delta == nil && after.changes.first?.delta == -1.2345 &&
                   both.missing == ["CNY", "GBP"] && both.previous == nil && both.roundingAdjustment == nil,
                   "Unquoted activity suppresses only affected totals on or after its transaction day")
    }

    private static func statementCurrencyAndDates() throws {
        let utc = calendar("UTC")
        let today = day(2024, 10, 31, in: utc)
        let rates = LedgerExchangeRates(date: "2024-10-31", unitsPerUSD: ["USD": 1, "EUR": 3])
        func record(_ amount: Decimal, _ code: String, _ kind: LedgerPayment.Kind, _ date: Date) -> LedgerPayment {
            LedgerPayment(subscriptionID: UUID(), subscriptionName: "Test", date: date, amount: amount,
                          currencyCode: code, kind: kind, calendar: utc)
        }
        func statement(_ entries: [LedgerPayment]) -> LedgerStatement {
            LedgerStatement(payments: entries, month: today, today: today, calendar: utc, rates: rates, currency: "USD")
        }
        let credit = record(1, "EUR", .refund, today)
        let payment = record(2, "EUR", .paid, today)
        let rounded = statement([credit, payment])
        try expect(rounded.net == 0.33 && rounded.paid == 0.67 && rounded.refunded == 0.33 &&
                   rounded.amounts["EUR"]?.paid == 2 && rounded.amounts["EUR"]?.refunded == 1 &&
                   rounded.roundingAdjustment == -0.01 && rounded.paid == statement([payment]).paid,
                   "Converted subtotals do not change under filtering and the separate rounding line reconciles the net")
        let scoped = LedgerStatement(payments: [credit, payment], month: today, today: today, calendar: utc,
                                     rates: rates, currency: "USD", subscriptionID: credit.subscriptionID)
        try expect(scoped.rows == [credit] && scoped.net == -0.33 && scoped.roundingAdjustment == nil,
                   "Two identically named services retain distinct transaction scopes")
        let fractional = LedgerStatement(payments: [record(100.9, "JPY", .paid, today), record(0.001, "USD", .refund, today)],
                                         month: today, today: today, calendar: utc,
                                         rates: LedgerExchangeRates(date: rates.date, unitsPerUSD: ["USD": 1, "JPY": 150]),
                                         currency: "JPY")
        try expect(fractional.paid == 100.9 && fractional.refunded == 0 && fractional.net == 101 &&
                   fractional.roundingAdjustment == 0.1,
                   "A fractional domestic amount and a sub-yen refund never produce a negative refund")
        let precise = record(6.7891, "USD", .paid, today)
        let native = statement([precise])
        let priorFX = statement([precise, record(6, "EUR", .paid, day(2024, 9, 30, in: utc))])
        try expect(priorFX.previousNet == 2 && priorFX.showsRateDate && !priorFX.converted && !native.showsRateDate,
                   "Only the screen shows a rate note when conversion was confined to the prior month")
        try expect(native.net == 6.7891 && native.net == native.paid && !native.converted && native.sources.isEmpty,
                   "Domestic amounts retain all four ledger decimals")
        let invalid = record(10, "CNY", .paid, today)
        let missing = statement([credit, precise, invalid])
        try expect(missing.paid == nil && missing.net == nil && missing.refunded == 0.33 &&
                   missing.rows.count == 3 && missing.missing == ["CNY"] && missing.sources == ["CNY", "EUR"],
                   "An unavailable FX quote suppresses only affected totals, never the recorded rows")
        let priorMissing = statement([precise, record(12, "CNY", .paid, day(2024, 9, 30, in: utc))])
        try expect(priorMissing.previousNet == nil && priorMissing.net == precise.amount &&
                   priorMissing.sources.isEmpty && priorMissing.missing.isEmpty,
                   "Unconvertible prior activity cannot distort this month's net or create a false comparison")
        for zone in ["UTC", "Pacific/Kiritimati", "America/Santiago", "Australia/Lord_Howe"] {
            let local = calendar(zone)
            let end = day(2024, 3, 31, in: local)
            try expect(LedgerStatement.month(byAdding: -1, to: end, calendar: local) == day(2024, 2, 1, in: local) &&
                       LedgerStatement.month(byAdding: 1, to: end, calendar: local) == day(2024, 4, 1, in: local) &&
                       LedgerStatement.month(byAdding: 10, to: end, calendar: local) == day(2025, 1, 1, in: local) &&
                       LedgerStatement.month(byAdding: 0, to: end, calendar: local) == day(2024, 3, 1, in: local),
                       "Month navigation lands on the first local day across short months, years and DST")
            try expect(LedgerStatement.month(byAdding: -1, to: day(1, 1, 1, in: local), calendar: local) == nil &&
                       LedgerStatement.month(byAdding: 1, to: day(9999, 12, 31, in: local), calendar: local) == nil &&
                       LedgerStatement.month(byAdding: .min, to: end, calendar: local) == nil &&
                       LedgerStatement.month(byAdding: .max, to: end, calendar: local) == nil,
                       "Navigation remains within supported ledger years even for extreme offsets")
        }
    }

    private static func spendMixBalances() throws {
        let local = calendar("Pacific/Kiritimati")
        let today = day(2026, 1, 31, in: local)
        let now = today.addingTimeInterval(60)
        let rates = LedgerExchangeRates(date: "2026-01-31", unitsPerUSD: ["USD": 1, "EUR": Decimal(1) / 2])
        func bill(_ category: SubscriptionCategory, _ amount: Decimal, _ currency: String, _ date: Date,
                  trial: Date? = nil, archived: Bool = false) -> Subscription {
            Subscription(name: category.rawValue, amount: amount, currencyCode: currency, category: category, cycle: .once,
                         renewalDate: date, trialEndDate: trial, archived: archived, calendar: local)
        }
        let prior = bill(.storage, 4, "EUR", day(2025, 12, 31, in: local))
        let earlier = bill(.storage, 6, "USD", day(2026, 1, 1, in: local))
        let settled = bill(.education, 2, "EUR", today, trial: today)
        let reviewed = bill(.storage, 10, "USD", today, archived: true)
        let fresh = bill(.health, 6, "USD", today)
        let skipped = bill(.other, 50, "USD", today)
        let next = bill(.other, 70, "GBP", day(2026, 2, 1, in: local), trial: today)
        let snapshot = LedgerSnapshot(subscriptions: [prior, earlier, settled, reviewed, fresh, skipped, next],
            payments: [settled, reviewed].map {
                LedgerPayment(subscriptionID: $0.id, subscriptionName: $0.name, date: today, amount: 2,
                              currencyCode: "EUR", billingDate: today, calendar: local)
            }, billingReviews: [
                LedgerBillingReview(subscriptionID: reviewed.id, date: today, amount: 5, currencyCode: "EUR", calendar: local),
                LedgerBillingReview(subscriptionID: skipped.id, date: today, amount: 50, currencyCode: "USD",
                                    state: .skipped, calendar: local)
            ])
        guard let overview = LedgerAnalytics.financeOverview(snapshot, on: now, calendar: local) else {
            throw Failure(message: "Expected a month boundary in the supplied time zone")
        }
        let combined = LedgerCombinedOverview(report: overview, snapshot: snapshot, on: now, calendar: local,
                                              rates: rates, currency: "USD")
        let plan = LedgerSpendMix(snapshot: snapshot, on: now, calendar: local, rates: rates, currency: "USD", remaining: false)
        let storage = plan.slices.first { $0.id == .storage }
        try expect(plan.total == combined.forecast && plan.total == 26 && plan.previous == combined.previous &&
                   plan.previous == 8 && storage?.amount == 16 && storage?.previousAmount == 8 &&
                   plan.slices.first { $0.id == .health }?.previousAmount == 0,
                   "Monthly categories use scheduled prices, compare December to January and retain archived charges")
        let charges = overview.currentMonth.events.filter { $0.kind == .charge }
        try expect(plan.entries.count == 4 && Set(plan.entries.map(\.id)) == Set(charges.map(\.id)) &&
                   plan.slices.flatMap(\.entries).map(\.id).sorted() == plan.entries.map(\.id).sorted() && plan.missing.isEmpty,
                   "Each charge occurs once, without trials, skipped dates or bills in the next local month")

        let due = LedgerSpendMix(snapshot: snapshot, on: now, calendar: local, rates: rates, currency: "USD", remaining: true)
        let entry = due.entries.first { $0.event.subscription.id == reviewed.id }
        try expect(due.total == combined.remaining && due.total == 12 && due.previous == nil && due.entries.count == 2 &&
                   entry?.currencyCode == "EUR" && entry?.amount == 3 && due.slices.count == 2 &&
                   due.slices.allSatisfy { $0.amount == 6 && $0.share == 0.5 && $0.previousAmount == nil },
                   "Remaining balances use the review currency net of linked payments, with no past or fully paid bills")

        let sectors = due.sectors
        let touches = [0.0, 0.25, 0.4999, 0.5, -0.1, 1, -1].map { LedgerSpendMix.category(at: $0, in: sectors) }
        try expect(sectors.count == 2 && sectors.first?.start == 0 && sectors.last?.end == 1 &&
                   touches == [.health, .health, .health, .storage, .storage, .health, .health],
                   "Noon, half turns and counterclockwise drags use the same boundaries as the dial")
        try expect(sectors.first?.nearestTurn(to: 0.99) == 1.25 &&
                   sectors.last?.nearestTurn(to: 0.01) == -0.25 &&
                   LedgerSpendMix.category(at: .nan, in: sectors) == nil,
                   "The pointer crosses noon by the shorter path and ignores invalid coordinates")

        let partial = LedgerExchangeRates(date: rates.date, unitsPerUSD: ["USD": 1])
        let unknown = LedgerSpendMix(snapshot: snapshot, on: now, calendar: local, rates: partial, currency: "USD", remaining: true)
        try expect(unknown.total == nil && unknown.sectors.isEmpty && unknown.missing == ["EUR"] && unknown.slices.allSatisfy { $0.share == nil } &&
                   unknown.slices.first { $0.id == .health }?.amount == 6 &&
                   unknown.entries.contains { $0.currencyCode == "EUR" && $0.amount == 3 },
                   "A missing quote suppresses shares and the combined total but keeps original bills and known amounts")
        let current = LedgerSpendMix(snapshot: LedgerSnapshot(subscriptions: [prior, fresh]), on: now, calendar: local,
                                     rates: partial, currency: "USD", remaining: false)
        try expect(current.previous == nil && current.total == 6 && current.slices.count == 1 && current.slices.first?.share == 1,
                   "An unknown previous month cannot invalidate this month's only charge")
    }

    private static func spendMixRounding() throws {
        let utc = calendar("UTC")
        let today = day(2026, 1, 1, in: utc)
        let rates = LedgerExchangeRates(date: "2026-01-01", unitsPerUSD: ["USD": 1, "JPY": 150, "KWD": Decimal(35) / 100])
        let categories: [SubscriptionCategory] = [.education, .health, .storage]
        func mix(_ plans: [Subscription], _ target: String) -> LedgerSpendMix {
            LedgerSpendMix(snapshot: LedgerSnapshot(subscriptions: plans), on: today, calendar: utc,
                           rates: rates, currency: target, remaining: false)
        }
        // Three equal fractions round up individually, but only two slices can take the extra minor unit.
        let cent = Decimal(1) / 100
        let cases: [(String, Decimal, String, Decimal)] = [
            ("JPY", 1, "USD", cent), ("USD", cent, "JPY", 1), ("USD", cent, "KWD", Decimal(1) / 1000)
        ]
        for (source, amount, target, unit) in cases {
            let plans = categories.map {
                Subscription(name: $0.rawValue, amount: amount, currencyCode: source, category: $0,
                             cycle: .once, renewalDate: today, calendar: utc)
            }
            let expected = rates.total([source: 3 * amount], in: target)
            for order in [plans, Array(plans.reversed())] {
                let mix = mix(order, target)
                let parts = categories.compactMap { category in mix.slices.first { $0.id == category }?.amount }
                let shares = mix.slices.compactMap(\.share)
                try expect(mix.total == expected && parts.count == 3 && parts.reduce(0, +) == expected &&
                           parts[0] == parts[1] && parts[0] == parts[2] + unit,
                           "Allocate equal remainders consistently in \(target) regardless of deck order")
                try expect(shares.count == 3 && shares.allSatisfy { (0...1).contains($0) } && abs(shares.reduce(0, +) - 1) < 1e-9,
                           "Category shares cover the full total without gaps or double counting")
            }
        }
        let fraction = Decimal(1) / 10_000
        let native = categories.map {
            Subscription(name: $0.rawValue, amount: fraction, currencyCode: "USD", category: $0,
                         cycle: .once, renewalDate: today, calendar: utc)
        }
        let exact = mix(native, "USD")
        try expect(exact.total == 3 * fraction && exact.slices.allSatisfy { $0.amount == fraction },
                   "Native-only balances retain four-place ledger precision instead of allocating pennies")
        let empty = mix([], "USD")
        try expect(empty.total == 0 && empty.entries.isEmpty && empty.slices.isEmpty && empty.sectors.isEmpty, "A quiet month has no category slices")
    }

    private static func currencyDisplayKeepsLedgerPrecision() throws {
        let locale = Locale(identifier: "en_US")
        let fourPlaces = Decimal(string: "999999998.9999", locale: locale)!
        let smallest = Decimal(string: "0.0001", locale: locale)!
        let dollars = LedgerFormatting.amount(fourPlaces, currencyCode: "USD", locale: locale)
        let yen = LedgerFormatting.amount(smallest, currencyCode: "JPY", locale: locale)
        let refund = LedgerFormatting.amount(-smallest, currencyCode: "CHF", locale: Locale(identifier: "fr_FR"))
        try expect(dollars.contains("999,999,998.9999") && yen.contains("0.0001") &&
                   refund.contains("0,0001") && refund.contains(where: { "-−(".contains($0) }),
                   "Currency presentation preserves exact four-place precision, localized separators and a negative sign")
    }

    private static func monthCalendar() throws {
        let shanghai = calendar("Asia/Shanghai")
        let start = day(2026, 6, 1, in: shanghai)
        let last = day(2026, 6, 30, in: shanghai)
        let nextMonth = day(2026, 7, 1, in: shanghai)
        let weekly = Subscription(name: "周付", amount: 5, currencyCode: "USD", cycle: .weekly,
                                  renewalDate: start, trialEndDate: start, calendar: shanghai)
        let oneTime = Subscription(name: "单次", amount: 25, cycle: .once, renewalDate: last, calendar: shanghai)
        let trialOnly = Subscription(name: "试用", amount: 100, currencyCode: "EUR", renewalDate: nextMonth,
                                     trialEndDate: last, calendar: shanghai)
        let paused = Subscription(name: "已暂停", amount: 40, renewalDate: start, status: .paused,
                                  trialEndDate: start, calendar: shanghai)
        let snapshot = LedgerSnapshot(subscriptions: [weekly, oneTime, trialOnly, paused])
        guard let month = LedgerAnalytics.month(snapshot, containing: last, calendar: shanghai) else {
            throw Failure(message: "Calendar did not project June")
        }
        try expect(month.interval.start == start && month.interval.end == nextMonth, "Month interval has local boundaries")
        try expect(month.events.filter { $0.subscription.id == weekly.id && $0.kind == .charge }.count == 5,
                   "Every weekly occurrence appears in the month")
        let openingEvents = month.events.filter { $0.date == start }
        try expect(openingEvents.map(\.kind) == [.trialEnd, .charge] && Set(openingEvents.map(\.id)).count == 2,
                   "A trial and charge on the same day remain separate events")
        try expect(month.events.map(\.date) == month.events.map(\.date).sorted() && month.events.last?.date == last,
                   "Month events are ordered by day and include the final day")
        try expect(month.events.last?.subscription.id == oneTime.id && !month.events.contains { $0.subscription.id == paused.id },
                   "A one-time charge appears, and inactive events are excluded")
        try expect(month.totals == ["CNY": 25, "USD": 25], "Month totals separate currencies and exclude trial-only events")
        let entireRange = LedgerAnalytics.scheduledEvents(snapshot, from: start, through: last, calendar: shanghai)
        try expect(entireRange.map(\.id) == month.events.map(\.id), "Month and inclusive range use the same projection")
        let lastDayEvents = LedgerAnalytics.scheduledEvents(snapshot, from: last.addingTimeInterval(3_600), through: last, calendar: shanghai)
        try expect(lastDayEvents.map(\.kind) == [.trialEnd, .charge], "The range compares local days, ignoring times on either boundary")
        try expect(LedgerAnalytics.scheduledEvents(snapshot, from: nextMonth, through: last, calendar: shanghai).isEmpty,
                   "A reversed civil day range returns no schedule")

        let utc = calendar("UTC")
        let utcMonth = LedgerAnalytics.month(snapshot, containing: day(2026, 6, 1, in: utc), calendar: utc)
        try expect(utcMonth?.events.map(\.id) == month.events.map(\.id), "Event identities follow civil dates across time zones")
        let july = LedgerAnalytics.month(snapshot, containing: nextMonth, calendar: shanghai)
        try expect(july?.events.first?.date == nextMonth && july?.events.first?.kind == .charge,
                   "A charge on the next month boundary belongs to the next month")
    }

    private static func iCalendarExport() throws {
        let utc = calendar("UTC")
        let start = day(2024, 2, 29, in: utc)
        let name = String(repeating: "订阅📆", count: 25) + ",;\\\r\nZ"
        let record = Subscription(name: name, amount: 9, cycle: .once, renewalDate: start, trialEndDate: start,
                                  managementURL: "https://private.example", notes: "private note", calendar: utc)
        let snapshot = LedgerSnapshot(subscriptions: [record])
        let contents = LedgerAnalytics.forecastICalendar(snapshot, startingOn: start, calendar: utc)
        guard let text = String(data: contents, encoding: .utf8) else { throw Failure(message: "Calendar export is invalid UTF-8") }
        let lines = text.components(separatedBy: "\r\n")
        try expect(lines.allSatisfy { $0.utf8.count <= 75 } && lines.contains { $0.hasPrefix(" ") },
                   "iCalendar folds long physical lines within 75 UTF-8 bytes")
        let unfolded = text.replacingOccurrences(of: "\r\n ", with: "")
        let id = record.id.uuidString.lowercased()
        try expect(text.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n") && text.hasSuffix("END:VCALENDAR\r\n"),
                   "iCalendar has a valid container with CRLF line endings")
        try expect(unfolded.contains("UID:\(id)-trialEnd-20240229@subledger.local") &&
                   unfolded.contains("UID:\(id)-charge-20240229@subledger.local"), "Same-day trial and charge have distinct calendar UIDs")
        try expect(unfolded.components(separatedBy: "DTSTART;VALUE=DATE:20240229\r\n").count == 3,
                   "Trial and charge are separate all-day events")
        let escaped = String(repeating: "订阅📆", count: 25) + "\\,\\;\\\\\\nZ"
        try expect(unfolded.contains("SUMMARY:预计扣费 · " + escaped + "\r\n"), "Text escapes commas, semicolons, slashes and CRLF")
        try expect(!unfolded.contains("private note") && !unfolded.contains("private.example"), "Calendar omits private notes and URLs")
    }

    private static func forecastCSVExport() throws {
        let utc = calendar("UTC")
        let start = day(2024, 2, 29, in: utc)
        let name = " \t＝账单，\"测试\""
        let amount = Decimal(9_999_999_989_999) / 10_000
        let record = Subscription(name: name, amount: amount, currencyCode: "USD", cycle: .once, renewalDate: start,
                                  trialEndDate: start, managementURL: "https://private.example", notes: "private note", calendar: utc)
        let text = String(decoding: LedgerAnalytics.forecastCSV(LedgerSnapshot(subscriptions: [record]), startingOn: start, calendar: utc), as: UTF8.self)
        let expected = "\u{FEFF}\"日期\",\"类型\",\"名称\",\"币种\",\"金额\"\r\n" +
            "\"2024-02-29\",\"试用结束\",\"' \t＝账单，\"\"测试\"\"\",\"\",\"\"\r\n" +
            "\"2024-02-29\",\"预计扣费\",\"' \t＝账单，\"\"测试\"\"\",\"USD\",\"999999998.9999\"\r\n"
        try expect(text == expected, "Forecast CSV escapes values and formulas, omits private fields, and preserves exact amounts")
    }

    private static func forecastBoundariesAndRoundTrip() throws {
        let california = calendar("America/Los_Angeles")
        let start = day(2024, 2, 29, in: california)
        let dates = [day(2024, 2, 28, in: california), start, day(2024, 5, 28, in: california), day(2024, 5, 29, in: california)]
        let records = zip(["outside first", "first", "last", "outside last"], dates).map { name, date in
            Subscription(name: name, amount: 12, cycle: .once, renewalDate: date, calendar: california)
        }
        let snapshot = LedgerSnapshot(subscriptions: records)
        let ics = LedgerAnalytics.forecastICalendar(snapshot, startingOn: start, calendar: california)
        let csv = LedgerAnalytics.forecastCSV(snapshot, startingOn: start, calendar: california)
        let calendarText = String(decoding: ics, as: UTF8.self)
        let datesInCalendar = calendarText.components(separatedBy: "\r\n").filter { $0.hasPrefix("DTSTART;VALUE=DATE:") }
        try expect(datesInCalendar == ["DTSTART;VALUE=DATE:20240229", "DTSTART;VALUE=DATE:20240528"],
                   "Calendar includes exactly the first and 90th local civil days across daylight saving")
        let csvText = String(decoding: csv, as: UTF8.self)
        try expect(csvText.contains("2024-02-29") && csvText.contains("2024-05-28") && !csvText.contains("outside"),
                   "Forecast CSV uses the same inclusive 90-day window")

        let utc = calendar("UTC")
        let laterThatDay = day(2024, 2, 29, in: utc).addingTimeInterval(20 * 3_600)
        let restored = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(snapshot))
        try expect(LedgerAnalytics.forecastICalendar(restored, startingOn: laterThatDay, calendar: utc) == ics &&
                   LedgerAnalytics.forecastCSV(restored, startingOn: laterThatDay, calendar: utc) == csv,
                   "Restored records re-export byte-for-byte from the same civil day in another time zone")

        let lastSupportedDay = day(9999, 12, 31, in: utc)
        let lastDayCharge = Subscription(name: "最终", amount: 0, cycle: .weekly, renewalDate: lastSupportedDay, calendar: utc)
        let finalCalendar = LedgerAnalytics.forecastICalendar(LedgerSnapshot(subscriptions: [lastDayCharge]),
                                                              startingOn: lastSupportedDay, calendar: utc)
        let finalDates = String(decoding: finalCalendar, as: UTF8.self).components(separatedBy: "\r\n")
            .filter { $0.hasPrefix("DTSTART;VALUE=DATE:") }
        try expect(finalDates == ["DTSTART;VALUE=DATE:99991231"], "The export stays within four-digit RFC calendar years")
    }

    private static func legacyForecastFixture() throws {
        // Preserve byte compatibility with existing calendar exports.
        let fixture = #"""
        {
          "version": 1, "budgets": {}, "subscriptions": [
            {
              "id": "00000000-0000-4000-8000-000000000002", "name": "双周📆,;\\\n续费",
              "amount": 10.0501, "currencyCode": "USD", "category": "other", "cycle": "biweekly", "status": "active",
              "renewalDate": {"year": 2024, "month": 2, "day": 15}, "trialEndDate": {"year": 2024, "month": 2, "day": 29},
              "managementURL": "https://private.example", "notes": "private note"
            },
            {
              "id": "00000000-0000-4000-8000-000000000001", "name": " ＋\u0301半年\"云\"",
              "amount": 999999998.9999, "currencyCode": "CNY", "category": "other", "cycle": "semiannual", "status": "active",
              "renewalDate": {"year": 2023, "month": 8, "day": 31}, "managementURL": "", "notes": ""
            },
            {
              "id": "00000000-0000-4000-8000-000000000003", "name": "边界当日",
              "amount": 0, "currencyCode": "JPY", "category": "other", "cycle": "once", "status": "active",
              "renewalDate": {"year": 2024, "month": 5, "day": 28}, "managementURL": "", "notes": ""
            },
            {
              "id": "00000000-0000-4000-8000-000000000004", "name": "排除下一日",
              "amount": 1, "currencyCode": "CNY", "category": "other", "cycle": "once", "status": "active",
              "renewalDate": {"year": 2024, "month": 5, "day": 29}, "managementURL": "", "notes": ""
            }
          ]
        }
        """#
        let snapshot = try LedgerStorage.decodeBackup(Data(fixture.utf8))
        let california = calendar("America/Los_Angeles")
        let start = day(2024, 2, 29, in: california).addingTimeInterval(18 * 3_600)
        let ics = LedgerAnalytics.forecastICalendar(snapshot, startingOn: start, calendar: california)
        let csv = LedgerAnalytics.forecastCSV(snapshot, startingOn: start, calendar: california)
        func fingerprint(_ data: Data) -> UInt64 {
            data.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        }
        try expect(fingerprint(ics) == 0xe84ba3aa367bfe06, "The shared 90-day iCalendar fixture matches the archived export")
        try expect(fingerprint(csv) == 0x0f44b89d117f0e33, "The shared 90-day CSV fixture matches the archived export")
    }

    private static func archiveAndDeckOrder() throws {
        let utc = calendar("UTC")
        let date = day(2024, 6, 1, in: utc)
        let records = (0..<6).map { index in
            Subscription(name: "Card \(index)", amount: 5, cycle: .monthly, renewalDate: date,
                         status: index == 3 ? .paused : .active, trialEndDate: date, calendar: utc)
        }
        let ids = records.map(\.id)
        let original = LedgerSnapshot(subscriptions: records)
        let oldBackup = try LedgerStorage.encodeBackup(original)
        let oldRecords = try LedgerStorage.decodeBackup(oldBackup).subscriptions
        try expect(!String(decoding: oldBackup, as: UTF8.self).contains("\"archived\"") &&
                   oldRecords.allSatisfy { $0.archived == nil && !$0.isArchived }, "Old backups default to an unarchived deck")

        var snapshot = original
        for index in [1, 3, 5] { snapshot.subscriptions[index].isArchived = true }
        let active = [ids[4], ids[0], ids[2]]
        var arranged = snapshot
        let moved = arranged.moveCard(ids[2], to: ids[4], startingOrder: active)
        try expect(moved && arranged.subscriptions.map(\.id) == [ids[2], ids[1], ids[4], ids[3], ids[0], ids[5]],
                   "First manual drag starts from the visible order, keeping archived slots intact")
        let archived = arranged.moveCard(ids[5], to: ids[1], startingOrder: [ids[5], ids[1], ids[3]])
        try expect(archived && arranged.subscriptions.map(\.id) == [ids[2], ids[1], ids[4], ids[5], ids[0], ids[3]],
                   "Archived cards can start in date order without changing the live deck")
        let before = snapshot
        let invalidOrders = [[ids[0], ids[2]], [ids[0], ids[2], ids[2]], active + [ids[2]],
                             [ids[0], ids[2], UUID()], [ids[0], ids[2], ids[1]]]
        for order in invalidOrders {
            let accepted = snapshot.moveCard(ids[0], to: ids[2], startingOrder: order)
            try expect(!accepted && snapshot == before, "A stale or incomplete displayed order is rejected")
        }
        for (source, target) in [(ids[0], ids[1]), (ids[0], UUID()), (ids[0], ids[0]), (UUID(), ids[0])] {
            let accepted = snapshot.moveCard(source, to: target, startingOrder: active)
            try expect(!accepted && snapshot == before, "An invalid target or source never applies the displayed order")
        }
        snapshot.moveCard(ids[0], to: ids[4])
        try expect(snapshot.subscriptions.map(\.id) == [ids[2], ids[1], ids[4], ids[3], ids[0], ids[5]],
                   "Moving a card down uses its target's position and preserves archived slots")
        snapshot.moveCard(ids[5], to: ids[1])
        let order = [ids[2], ids[5], ids[4], ids[1], ids[0], ids[3]]
        snapshot.moveCard(ids[0], to: ids[5])
        snapshot.moveCard(ids[3], to: ids[3])
        snapshot.moveCard(UUID(), to: ids[1])
        try expect(snapshot.subscriptions.map(\.id) == order, "Archived moves and invalid moves preserve unrelated slots")

        let beforeEvents = LedgerAnalytics.scheduledEvents(original, from: date, through: date, calendar: utc)
        let afterEvents = LedgerAnalytics.scheduledEvents(snapshot, from: date, through: date, calendar: utc)
        try expect(afterEvents.map(\.id) == beforeEvents.map(\.id) && afterEvents.count == 10 &&
                   LedgerAnalytics.totals(snapshot).map(\.yearly) == LedgerAnalytics.totals(original).map(\.yearly),
                   "Archiving leaves charges, trials and statistics governed by billing status")
        try expect(snapshot.subscriptions.first(where: { $0.id == ids[1] })?.reminderDays == 3,
                   "Archiving preserves reminder settings")

        let currentBackup = try LedgerStorage.encodeBackup(snapshot)
        let decoded = try LedgerStorage.decodeBackup(currentBackup)
        try expect(decoded == snapshot && decoded.subscriptions.filter(\.isArchived).map(\.id) == [ids[5], ids[1], ids[3]],
                   "Backup round trip preserves archive flags and deck order")
        for index in snapshot.subscriptions.indices { snapshot.subscriptions[index].isArchived = false }
        let restored = try LedgerStorage.encodeBackup(snapshot)
        try expect(!String(decoding: restored, as: UTF8.self).contains("\"archived\"") && snapshot.subscriptions.map(\.id) == order,
                   "Restoring cards omits archive flags and preserves persisted order")
    }

    private static func orbitTimeline() throws {
        let cal = calendar("America/Los_Angeles")
        let now = day(2026, 3, 6, in: cal)
        let past = day(2026, 3, 3, in: cal)
        let end = day(2026, 3, 8, in: cal)
        let due = day(2026, 3, 12, in: cal)
        let trial = Subscription(name: "Trial", amount: 24, currencyCode: "USD", cycle: .quarterly,
                                 renewalDate: due, trialEndDate: end, autoRenew: true, calendar: cal)
        let quote = LedgerBillingReview(subscriptionID: trial.id, date: due, amount: 16, currencyCode: "EUR", calendar: cal)
        let partial = LedgerPayment(subscriptionID: trial.id, subscriptionName: trial.name, date: now, amount: 3,
                                    currencyCode: "EUR", billingDate: due, calendar: cal)
        let issue = Subscription(name: "Retry", amount: 5, renewalDate: now, calendar: cal)
        let retry = LedgerBillingReview(subscriptionID: issue.id, date: now, amount: 5, currencyCode: issue.currencyCode,
                                        state: .failed, retryOn: due, calendar: cal)
        let today = Subscription(name: "Today", amount: 5, renewalDate: now, calendar: cal)
        let peer = Subscription(name: "Same day", amount: 6, renewalDate: end, archived: true, calendar: cal)
        let cancelled = Subscription(name: "Ended", amount: 3, renewalDate: past, status: .cancelled,
                                     lifecycle: SubscriptionLifecycle(endsOn: past, calendar: cal), calendar: cal)
        let paused = Subscription(name: "Paused", amount: 5, renewalDate: due, status: .paused, calendar: cal)
        let prepaid = Subscription(name: "Prepaid", amount: 5, renewalDate: now, calendar: cal)
        let paid = LedgerPayment(subscriptionID: prepaid.id, subscriptionName: prepaid.name, date: now, amount: 5,
                                 currencyCode: prepaid.currencyCode, billingDate: now, calendar: cal)
        let cards = [cancelled, prepaid, peer, paused, trial, today, issue]
        let snapshot = LedgerSnapshot(subscriptions: cards, payments: [partial, paid], billingReviews: [retry, quote])
        let timeline = OrbitTimeline(snapshot: snapshot, today: now.addingTimeInterval(43200), calendar: cal)
        try expect(timeline.ordered(cards) == [issue, today, peer, trial, prepaid, cancelled, paused],
                   "Issues lead the deck, then upcoming dates, then historical and undated entries")
        try expect(timeline.ordered([trial, peer]) == [trial, peer] && timeline.ordered([]).isEmpty,
                   "Filtered subsets keep their own order when focus dates match")
        try expect(timeline.forecast == LedgerAnalytics.month(snapshot, containing: now, calendar: cal)?.totals &&
                   timeline.states[trial.id]?.trialBalancePreview?.amount == 13,
                   "Timeline uses the ledger's monthly forecast and trial balance")
        for record in cards {
            let state = timeline.states[record.id]
            let direct = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: now, calendar: cal)
            try expect(state?.primary == direct.primary && state?.focusDate == direct.focusDate &&
                       state?.nextChargeDate == direct.nextChargeDate && state?.billing?.state == direct.billing?.state,
                       "Indexed dates and payment states agree with full-ledger projections for \(record.name)")
        }
    }

    private static func paymentsAndFinanceOverview() throws {
        let utc = calendar("UTC")
        let june1 = day(2024, 6, 1, in: utc)
        let today = day(2024, 6, 15, in: utc)
        let anchor = day(2024, 6, 21, in: utc)
        let nextDay = day(2024, 6, 22, in: utc)
        let monthly = Subscription(name: "月订阅", amount: 30, renewalDate: anchor, trialEndDate: anchor, archived: true,
                                   planName: "家庭版", paymentMethod: "银行卡 •• 1234", startsOn: anchor, autoRenew: false, calendar: utc)
        let yearly = Subscription(name: "年订阅", amount: 120, currencyCode: "USD", cycle: .yearly,
                                  renewalDate: day(2024, 5, 31, in: utc), calendar: utc)
        let once = Subscription(name: "单次购买", amount: 9, cycle: .once, renewalDate: nextDay, autoRenew: false, calendar: utc)
        let detached = UUID()
        let paid = LedgerPayment(subscriptionID: detached, subscriptionName: "=旧套餐", date: june1,
                                 amount: Decimal(321_234) / 10_000, currencyCode: "CNY", paymentMethod: "银行卡 •• 4321", calendar: utc)
        let refund = LedgerPayment(subscriptionID: detached, subscriptionName: "旧套餐", date: today,
                                   amount: 6, currencyCode: "CNY", kind: .refund, calendar: utc)
        let usdRefund = LedgerPayment(subscriptionID: yearly.id, subscriptionName: "年订阅", date: today,
                                      amount: 1, currencyCode: "USD", kind: .refund, calendar: utc)
        let zero = LedgerPayment(subscriptionID: detached, subscriptionName: "免费续费", date: today,
                                 amount: 0, currencyCode: "USD", calendar: utc)
        let future = LedgerPayment(subscriptionID: detached, subscriptionName: "未来实付记录", date: anchor,
                                   amount: 1_000, currencyCode: "CNY", calendar: utc)
        let previous = LedgerPayment(subscriptionID: detached, subscriptionName: "上月实际付费", date: day(2024, 5, 31, in: utc),
                                     amount: 10, currencyCode: "CNY", calendar: utc)
        let snapshot = LedgerSnapshot(subscriptions: [monthly, yearly, once], payments: [paid, refund, usdRefund, zero, future, previous])

        let backup = try LedgerStorage.encodeBackup(snapshot)
        let restored = try LedgerStorage.decodeBackup(backup)
        try expect(restored == snapshot && restored.version == LedgerSnapshot.formatVersion && restored.subscriptions.map(\.id) == [monthly.id, yearly.id, once.id],
                   "Current backups round-trip metadata, transactions, detached references and deck order")
        let old = Data(#"{"version":1,"subscriptions":[],"budgets":{}}"#.utf8)
        let migrated = try LedgerStorage.decodeBackup(old)
        try expect(migrated == LedgerSnapshot() && migrated.version == LedgerSnapshot.formatVersion && migrated.payments.isEmpty,
                   "Legacy backups normalize to the current format without inferred payments")
        let minimal = String(decoding: try LedgerStorage.encodeBackup(migrated), as: UTF8.self)
        try expect(!minimal.contains("\"payments\""), "An empty payment list remains optional in portable data")

        try expect(monthly.nextRenewal(on: anchor, calendar: utc) == anchor && monthly.nextRenewal(on: nextDay, calendar: utc) == nil,
                   "Disabling auto-renew preserves exactly the explicit charge date")
        try expect(once.nextRenewal(on: nextDay, calendar: utc) == nextDay, "One-time charges remain with auto-renew off")
        try expect(!monthly.hasStarted(on: today, calendar: utc) && monthly.hasStarted(on: anchor, calendar: utc),
                   "The subscription is pending before its configured start day")

        guard let overview = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: utc) else {
            throw Failure(message: "Finance overview should be available for June")
        }
        try expect(overview.currentMonth.totals == ["CNY": 39] && overview.previousMonth.totals == ["USD": 120],
                   "Civil-month forecasts keep planned costs independent of recorded payments")
        try expect(overview.currentMonthActual["CNY"]?.net == paid.amount - refund.amount &&
                   overview.currentMonthActual["USD"]?.net == -1 && overview.currentMonthActual["USD"]?.paidCount == 1,
                   "Actual totals are net by original currency and exclude future-dated records from the already-paid metric")
        try expect(overview.upcomingWeek.map(\.date) == [anchor, anchor] && overview.upcomingWeek.map(\.kind) == [.trialEnd, .charge] && overview.activeCount == 2 &&
                   overview.nextTwelveMonths == ["CNY": 39, "USD": 120], "Seven days and twelve months use distinct forecast windows")
        try expect(overview.recentMonthlyTrend.count == 6 && overview.recentMonthlyTrend[4].amounts["CNY"]?.net == 10,
                   "Earlier months use actual payment dates, including detached subscriptions")
        let actualFullMonth = LedgerAnalytics.actualExpenses(snapshot, from: june1, through: day(2024, 6, 30, in: utc), calendar: utc)
        try expect(actualFullMonth["CNY"]?.net == paid.amount - refund.amount + 1_000,
                   "Explicit date-range reports include all user-entered history in range")
        var withoutSubscriptions = snapshot
        withoutSubscriptions.subscriptions.removeAll()
        try expect(LedgerAnalytics.actualExpenses(withoutSubscriptions, from: june1, through: today, calendar: utc) == overview.currentMonthActual,
                   "Deleting subscriptions cannot erase or rewrite payments")

        let csv = String(decoding: LedgerStorage.exportPaymentCSV(snapshot), as: UTF8.self)
        try expect(csv.contains("\"2024-06-01\",\"已支付\",\"'=旧套餐\",\"CNY\",\"32.1234\",\"银行卡 •• 4321\"") &&
                   csv.contains("\"2024-06-15\",\"退款\",\"旧套餐\",\"CNY\",\"6\",\"\""), "Actual CSV preserves exact values, kinds and historical labels")

        try rejects { _ = try LedgerStorage.encodeBackup(LedgerSnapshot(payments: [paid, paid])) }
        try rejects { try LedgerValidation.validatePaymentMethod("银行卡 4111-1111-1111-1111") }
        try LedgerValidation.validatePaymentMethod("银行卡 •• 4321")
        var invalid = paid
        invalid.amount = Decimal(1) / 100_000
        try rejects { try LedgerValidation.validate(invalid) }
        invalid.amount = -1
        try rejects { try LedgerValidation.validate(invalid) }

        let invalidDate = #"{"version":2,"subscriptions":[],"budgets":{},"payments":[{"id":"45C5631D-C421-4B8B-BB5A-5217DD7A8CAF","subscriptionID":"E500CEBF-A55A-4595-8CCA-1E48A454374D","subscriptionName":"日期无效","date":{"year":2024,"month":2,"day":30},"amount":10,"currencyCode":"CNY","kind":"paid"}]}"#
        try rejects { _ = try LedgerStorage.decodeBackup(Data(invalidDate.utf8)) }
    }

    private static func pendingRenewalsExcludeSettledCharges() throws {
        let utc = calendar("UTC")
        let yesterday = day(2026, 12, 2, in: utc)
        let today = day(2026, 12, 3, in: utc)
        let nextWeek = day(2026, 12, 10, in: utc)
        let once = Subscription(name: "一次性", amount: 10, currencyCode: "USD", cycle: .once,
                                renewalDate: yesterday, calendar: utc)
        let weekly = Subscription(name: "周付", amount: 20, currencyCode: "USD", cycle: .weekly,
                                  renewalDate: today, trialEndDate: today, calendar: utc)
        let payments = [
            LedgerPayment(subscriptionID: once.id, subscriptionName: once.name, date: yesterday,
                          amount: 10, currencyCode: "USD", billingDate: yesterday, calendar: utc),
            LedgerPayment(subscriptionID: weekly.id, subscriptionName: weekly.name, date: yesterday,
                          amount: 20, currencyCode: "USD", billingDate: today, calendar: utc)
        ]
        let snapshot = LedgerSnapshot(subscriptions: [once, weekly], payments: payments)
        let pending = LedgerAnalytics.upcoming(snapshot, on: today, calendar: utc)
        let plan = LedgerAnalytics.upcoming(snapshot, on: today, calendar: utc, includingSettled: true)
        let report = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: utc)
        let phase = LedgerAnalytics.lifecycleState(for: weekly, in: snapshot, on: today, calendar: utc)
        try expect(pending.count == 1 && pending.first?.subscription.id == weekly.id && pending.first?.date == nextWeek &&
                   phase.nextChargeDate == nextWeek && plan.first(where: { $0.subscription.id == weekly.id })?.date == today,
                   "Paid one-time obligations leave upcoming and a prepaid recurring obligation advances without erasing the plan")
        try expect(report?.upcomingWeek.count == 1 && report?.upcomingWeek.first?.kind == .trialEnd &&
                   report?.currentMonthActual["USD"]?.paid == 30 && report?.currentMonth.totals["USD"] == 110,
                   "A payment removes only its pending charge, keeping a same-day trial and the planned and actual month totals")
        try expect(report?.remainingMonth == ["USD": 80] && report?.upcomingBalances.isEmpty == true,
                   "The four later weekly charges remain in December and a trial has no outstanding amount")
    }

    private static func remainingMonthAndWeeklyBalances() throws {
        let local = calendar("Asia/Shanghai")
        let january = day(2024, 1, 31, in: local)
        let today = day(2024, 2, 27, in: local)
        let tomorrow = day(2024, 2, 28, in: local)
        let last = day(2024, 2, 29, in: local)
        let march = day(2024, 3, 1, in: local)
        func bill(_ name: String, _ amount: Decimal, _ date: Date, trial: Date? = nil) -> Subscription {
            Subscription(name: name, amount: amount, currencyCode: "USD", cycle: .once, renewalDate: date,
                         trialEndDate: trial, calendar: local)
        }
        let earlier = bill("Earlier", 9, day(2024, 2, 26, in: local))
        let due = bill("Today", 20, today)
        let settled = bill("Prepaid", 12, tomorrow, trial: tomorrow)
        let quoted = bill("Quoted", 49, last)
        let rollover = bill("Next month", 33, march)
        func paid(_ subscription: Subscription, _ amount: Decimal, _ currency: String, _ date: Date, _ linked: Date?) -> LedgerPayment {
            LedgerPayment(subscriptionID: subscription.id, subscriptionName: subscription.name, date: date,
                          amount: amount, currencyCode: currency, billingDate: linked, calendar: local)
        }
        let half = Decimal(1) / 2
        var snapshot = LedgerSnapshot(subscriptions: [earlier, due, settled, quoted, rollover], payments: [
            paid(quoted, 3 + half, "CNY", january, last), paid(quoted, 4, "CNY", today, last),
            paid(quoted, 22 + half, "CNY", tomorrow, last), paid(quoted, 30, "CNY", today, nil),
            paid(quoted, 49, "USD", today, last), paid(settled, 12, "USD", today, tomorrow),
            paid(rollover, 1, "USD", today, march)
        ], billingReviews: [
            LedgerBillingReview(subscriptionID: quoted.id, date: last, amount: 30, currencyCode: "CNY", calendar: local),
            LedgerBillingReview(subscriptionID: settled.id, date: tomorrow, amount: 12, currencyCode: "USD",
                                state: .refundPending, calendar: local)
        ])

        guard let report = LedgerAnalytics.financeOverview(snapshot, on: today.addingTimeInterval(82_800), calendar: local),
              let item = report.upcomingWeek.first(where: { $0.subscription.id == quoted.id }),
              let rolloverItem = report.upcomingWeek.first(where: { $0.subscription.id == rollover.id }) else {
            throw Failure(message: "The seven-day agenda should span the leap-month boundary")
        }
        try expect(report.remainingMonth == ["USD": 20, "CNY": 22 + half],
                   "Include today through local month end, subtracting only matching confirmed payments against the dated quote")
        try expect(report.upcomingWeek.map(\.date) == [today, tomorrow, last, march] && report.upcomingWeek[1].kind == .trialEnd &&
                   report.upcomingBalances.count == 3 && report.upcomingBalances[item.id]?.currencyCode == "CNY" &&
                   report.upcomingBalances[item.id]?.amount == 22 + half && report.upcomingBalances[rolloverItem.id]?.amount == 32,
                   "Weekly balances match outstanding quotes even across months and do not reopen prepaid charges awaiting refunds")
        try expect(report.currentMonth.totals == ["USD": 90] && report.nextTwelveMonths == ["USD": 114] &&
                   report.currentMonthActual["CNY"]?.net == 34 && report.currentMonthActual["USD"]?.net == 62,
                   "Outstanding balances leave scheduled prices, transaction dates and original currencies intact")
        let week = LedgerAnalytics.renewalWeek(snapshot, on: today.addingTimeInterval(82_800), calendar: local)
        let rows = week.days.flatMap(\.items)
        try expect(rows.map { $0.event.id } == report.upcomingWeek.map(\.id) && week.chargeCount == 3 && week.trialCount == 1 &&
                   week.totals == ["USD": 52, "CNY": 22 + half],
                   "The renewal map matches Overview across leap day, including only outstanding amounts in the quoted currencies")
        try expect(rows[1].balance == nil && rows[2].balance?.currencyCode == "CNY" && rows[2].balance?.amount == 22 + half &&
                   week.days[1].totals.isEmpty && week.days[3].totals == ["USD": 32],
                   "A prepaid bill leaves its trial visible and partial prepayments reduce the matching day")
        let following = LedgerAnalytics.financeOverview(snapshot, on: tomorrow, calendar: local)
        try expect(following?.remainingMonth.isEmpty == true && following?.upcomingBalances.count == 1,
                   "A later prepayment takes effect on its transaction date without pulling March into February")
        for state in [LedgerBillingReview.State.skipped, .voided] {
            snapshot.billingReviews[0].state = state
            let excluded = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: local)
            try expect(excluded?.remainingMonth == ["USD": 20] && excluded?.upcomingBalances[item.id] == nil,
                       "Skipped and voided occurrences never contribute a pending balance")
        }
    }

    private static func renewalWeekLocalDates() throws {
        let local = calendar("America/Los_Angeles")
        let dates = [day(2026, 10, 30, in: local), day(2026, 10, 31, in: local)] +
            (1...5).map { day(2026, 11, $0, in: local) }
        let empty = LedgerAnalytics.renewalWeek(LedgerSnapshot(), on: dates[0], calendar: local)
        try expect(empty.days.map(\.date) == dates && empty.days.allSatisfy { $0.items.isEmpty } &&
                   empty.totals.isEmpty && empty.chargeCount == 0 && empty.trialCount == 0,
                   "The seven selectable local dates survive the 25-hour day even in an empty ledger")

        let snapshot = LedgerSnapshot(subscriptions: [
            Subscription(name: "Past", amount: 5, cycle: .once, renewalDate: day(2026, 10, 29, in: local), calendar: local),
            Subscription(name: "Free", amount: 0, cycle: .once, renewalDate: dates[2], calendar: local),
            Subscription(name: "Archived", amount: 7, currencyCode: "EUR", cycle: .once,
                         renewalDate: dates[6], trialEndDate: dates[6], archived: true, calendar: local),
            Subscription(name: "Later", amount: 9, cycle: .once, renewalDate: day(2026, 11, 6, in: local), calendar: local)
        ])
        let week = LedgerAnalytics.renewalWeek(snapshot, on: dates[0], calendar: local)
        try expect(week.days.map(\.date) == dates && week.days.prefix(6).allSatisfy { $0.items.isEmpty } &&
                   week.chargeCount == 1 && week.trialCount == 1 && week.totals == ["EUR": 7],
                   "The map includes active archived bills on day seven but omits free and out-of-range charges")
        let last = week.days[6]
        try expect(last.items.map { $0.event.kind } == [.trialEnd, .charge] && last.chargeCount == 1 &&
                   last.trialCount == 1 && last.totals == ["EUR": 7],
                   "A trial ending on the billing date is a separate event, never a second charge")
    }

    private static func renewalYearForecast() throws {
        let local = calendar("America/Los_Angeles")
        let today = day(2024, 1, 31, in: local)
        let leapDay = day(2024, 2, 29, in: local)
        let last = day(2024, 12, 31, in: local)
        let monthly = Subscription(name: "Archived", amount: 10, currencyCode: "USD", renewalDate: today,
                                   trialEndDate: today, archived: true, calendar: local)
        let annual = Subscription(name: "Annual", amount: 2, currencyCode: "USD", cycle: .yearly,
                                  renewalDate: day(2024, 11, 3, in: local), calendar: local)
        let single = Subscription(name: "Once", amount: 5, currencyCode: "USD", cycle: .once, renewalDate: today, calendar: local)
        let final = Subscription(name: "Last", amount: 5, currencyCode: "USD", renewalDate: last, autoRenew: false, calendar: local)
        let snapshot = LedgerSnapshot(subscriptions: [
            monthly, annual, single, final,
            Subscription(name: "Past", amount: 9, cycle: .once, renewalDate: day(2024, 1, 30, in: local), calendar: local),
            Subscription(name: "Too late", amount: 9, renewalDate: day(2025, 1, 1, in: local), calendar: local),
            Subscription(name: "Free", amount: 0, renewalDate: today, calendar: local)
        ], payments: [
            LedgerPayment(subscriptionID: monthly.id, subscriptionName: monthly.name, date: today,
                          amount: 2, currencyCode: "EUR", billingDate: leapDay, calendar: local),
            LedgerPayment(subscriptionID: monthly.id, subscriptionName: monthly.name, date: today,
                          amount: 10, currencyCode: "USD", billingDate: day(2024, 4, 30, in: local), calendar: local)
        ], billingReviews: [
            LedgerBillingReview(subscriptionID: monthly.id, date: leapDay, amount: 7, currencyCode: "EUR", calendar: local),
            LedgerBillingReview(subscriptionID: monthly.id, date: day(2024, 3, 31, in: local), amount: 10,
                                currencyCode: "USD", state: .skipped, calendar: local)
        ])
        let year = LedgerAnalytics.renewalYear(snapshot, on: today.addingTimeInterval(82_800), calendar: local)
        try expect(year.months.map(\.date) == (1...12).map { day(2024, $0, 1, in: local) } &&
                   year.months[0].days.map(\.date) == [today] && year.months[11].days.map(\.date) == [last],
                   "Include the rest of today and eleven local calendar months, not a rolling anniversary")
        try expect(year.months[1].days.map(\.date) == [leapDay] && year.months[1].totals == ["EUR": 5] &&
                   year.months[2].days.isEmpty && year.months[3].days.isEmpty &&
                   year.months[10].days.map(\.date) == [day(2024, 11, 3, in: local), day(2024, 11, 30, in: local)],
                   "Keep a partial reviewed balance, omit skipped and settled dates and preserve local days across DST")
        try expect(year.totals == ["USD": 102, "EUR": 5] && year.chargeCount == 13 && year.trialCount == 1 &&
                   year.candidates.count == 2 && Set(year.candidates.map(\.id)) == [monthly.id, annual.id],
                   "An archived recurring plan with multiple currencies is one candidate, and a trial adds no charge")
        let rates = LedgerExchangeRates(date: "2024-01-31", unitsPerUSD: ["EUR": 0.25, "USD": 1])
        try expect(year.peakIndex(convert: { rates.total($0, in: "USD") }) == 1 &&
                   year.peakIndex(convert: { $0.values.reduce(0, +) }) == 0 &&
                   year.peakIndex(convert: { $0["USD"] }) == nil,
                   "Find the largest converted month, prefer the earliest tie and suppress incomplete comparisons")
        let options = year.options
        try expect(options.count == 2 && options.allSatisfy { $0.id == $0.subscription.id } &&
                   options.first(where: { $0.id == monthly.id })?.totals == ["USD": 90, "EUR": 5] &&
                   options.first(where: { $0.id == annual.id })?.totals == ["USD": 2],
                   "Each recurring plan groups its outstanding balances under one identity in the original currencies")
        let excluded: Set<UUID> = [monthly.id, single.id, final.id]
        let preview = year.preview(excluding: excluded)
        let savings = year.savings(excluding: excluded)
        try expect(savings == ["USD": 90, "EUR": 5] && preview.totals.merging(savings, uniquingKeysWith: +) == year.totals &&
                   year.savings(excluding: [monthly.id, annual.id]) == ["USD": 92, "EUR": 5] &&
                   year.savings(excluding: [single.id, final.id]).isEmpty,
                   "Savings and remaining balances reconcile before conversion, without one-time or final payments")
        try expect(preview.totals == ["USD": 12] && preview.chargeCount == 3 && preview.trialCount == 1 &&
                   preview.months[0].chargeCount == 1 && preview.months[0].trialCount == 1 && preview.months[1].days.isEmpty,
                   "Preview removes only selected recurring charges, preserving trials, one-time and final bills")
        try expect(preview.months.map(\.date) == year.months.map(\.date) &&
                   year.preview(excluding: []).totals == ["USD": 102, "EUR": 5],
                   "Empty months stay selectable and reset restores the original projection")
        let rollover = LedgerAnalytics.renewalYear(snapshot, on: leapDay, calendar: local)
        try expect(rollover.months.first?.date == day(2024, 2, 1, in: local) &&
                   rollover.months.last?.days.map(\.date) == [day(2025, 1, 1, in: local), day(2025, 1, 31, in: local)],
                   "Advancing one month includes the whole of next January, including the new plan")
        let empty = LedgerAnalytics.renewalYear(LedgerSnapshot(), on: today, calendar: local)
        try expect(empty.months.count == 12 && empty.totals.isEmpty && empty.peakIndex(convert: { _ in 0 }) == nil,
                   "An empty year has no peak month")
    }

    private static func recurringSavingsPreview() throws {
        let local = calendar("America/Los_Angeles")
        let today = day(2024, 1, 31, in: local)
        let february = day(2024, 2, 29, in: local)
        let april = day(2024, 4, 30, in: local)
        let june = day(2024, 6, 30, in: local)
        let july = day(2024, 7, 31, in: local)
        let monthly = Subscription(name: "Monthly", amount: 10, currencyCode: "USD", renewalDate: today, calendar: local)
        let yearly = Subscription(name: "Yearly", amount: 50, currencyCode: "USD", cycle: .yearly, renewalDate: today, calendar: local)
        let once = Subscription(name: "One time", amount: 9, cycle: .once, renewalDate: today, calendar: local)
        let disabled = Subscription(name: "Nonrenewing", amount: 10, renewalDate: today, autoRenew: false, calendar: local)
        let zero = Subscription(name: "Free", amount: 0, renewalDate: today, calendar: local)
        let inactive = Subscription(name: "Closed", amount: 20, renewalDate: today, status: .cancelled, calendar: local)
        let later = Subscription(name: "Beyond horizon", amount: 40, renewalDate: day(2025, 1, 31, in: local), calendar: local)
        func payment(_ amount: Decimal, _ code: String, _ due: Date?, on date: Date) -> LedgerPayment {
            LedgerPayment(subscriptionID: monthly.id, subscriptionName: monthly.name, date: date,
                          amount: amount, currencyCode: code, billingDate: due, calendar: local)
        }
        let snapshot = LedgerSnapshot(subscriptions: [monthly, yearly, once, disabled, zero, inactive, later], payments: [
            payment(3, "EUR", today, on: today), payment(16, "EUR", nil, on: today),
            payment(16, "USD", today, on: today), payment(11, "USD", april, on: today),
            payment(2, "USD", july, on: today), payment(6, "EUR", june, on: february)
        ], billingReviews: [
            LedgerBillingReview(subscriptionID: monthly.id, date: today, amount: 16, currencyCode: "EUR", calendar: local),
            LedgerBillingReview(subscriptionID: monthly.id, date: february, amount: 10, currencyCode: "USD", state: .skipped, calendar: local),
            LedgerBillingReview(subscriptionID: monthly.id, date: day(2024, 3, 31, in: local), amount: 10,
                                currencyCode: "USD", state: .voided, calendar: local),
            LedgerBillingReview(subscriptionID: monthly.id, date: june, amount: 6, currencyCode: "EUR", calendar: local)
        ])
        let items = LedgerAnalytics.savingsOptions(snapshot, on: today.addingTimeInterval(43_200), calendar: local)
        guard let euros = items.first(where: { $0.currencyCode == "EUR" }),
              let dollars = items.first(where: { $0.subscription.id == monthly.id && $0.currencyCode == "USD" }),
              let annual = items.first(where: { $0.subscription.id == yearly.id }) else {
            throw Failure(message: "Missing recurring savings option or reviewed currency")
        }
        try expect(items.count == 3 && Set(items.map(\.id)).count == 3 && annual.nextTwelveMonths == 50 && annual.chargeCount == 1,
                   "Only recurring positive balances in the half-open year are options, with distinct identities on the same due day")
        try expect(euros.remainingMonth == 13 && euros.nextTwelveMonths == 19 && euros.chargeCount == 2 &&
                   euros.monthlyAmounts[day(2024, 6, 1, in: local)] == 6,
                   "Use each dated quote and only confirmed, linked payments in its currency")
        try expect(dollars.firstChargeDate == day(2024, 5, 31, in: local) && dollars.remainingMonth == 0 &&
                   dollars.nextTwelveMonths == 68 && dollars.chargeCount == 7 && dollars.monthlyAmounts[day(2024, 7, 1, in: local)] == 8,
                   "Skip suppressed and fully prepaid bills while retaining only the unpaid part of a later renewal")
        let report = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: local)
        try expect(report?.remainingMonth == ["USD": annual.remainingMonth, "EUR": euros.remainingMonth, "CNY": 19],
                   "The budget baseline also includes nonrecurring obligations that remain after the preview")
        try expect(report?.monthlyPlan(in: "USD", excluding: []) == 60 &&
                   report?.monthlyPlan(in: "USD", excluding: items) == 10 &&
                   report?.monthlyPlan(in: "EUR", excluding: items) == 0,
                   "Removing one currency's reviewed bills never subtracts from a different currency's budget")
        var refunded = LedgerSnapshot(subscriptions: [monthly, yearly], payments: [
            payment(3, "USD", today, on: today),
            LedgerPayment(subscriptionID: yearly.id, subscriptionName: yearly.name, date: today,
                          amount: 4, currencyCode: "USD", kind: .refund, calendar: local)
        ])
        let partial = LedgerAnalytics.savingsOptions(refunded, on: today, calendar: local).filter { $0.subscription.id == monthly.id }
        let budget = LedgerAnalytics.financeOverview(refunded, on: today, calendar: local)
        try expect(budget?.monthlyPlan(in: "USD", excluding: []) == 60 &&
                   budget?.monthlyPlan(in: "USD", excluding: partial) == 53,
                   "Reset uses the Overview plan despite refunds, and only the unpaid balance reduces the plan")
        refunded.billingReviews = [
            LedgerBillingReview(subscriptionID: monthly.id, date: today, amount: 90, currencyCode: "USD", calendar: local)
        ]
        let higher = LedgerAnalytics.savingsOptions(refunded, on: today, calendar: local).filter { $0.subscription.id == monthly.id }
        let revised = LedgerAnalytics.financeOverview(refunded, on: today, calendar: local)
        try expect(higher.first?.remainingMonth == 87 && revised?.monthlyPlan(in: "USD", excluding: higher) == 50,
                   "A higher quote cannot consume another subscription's share of the monthly plan")

        let weekly = Subscription(name: "Weekly", amount: 2, cycle: .weekly, renewalDate: today, calendar: local)
        var trial = weekly
        trial.trialEndDate = day(2024, 2, 14, in: LedgerCalendar.current)
        trial.lifecycle = SubscriptionLifecycle(terminatedOn: day(2024, 3, 1, in: local), calendar: local)
        let full = LedgerAnalytics.savingsOptions(LedgerSnapshot(subscriptions: [weekly]), on: today, calendar: local).first
        let limited = LedgerAnalytics.savingsOptions(LedgerSnapshot(subscriptions: [trial]), on: today, calendar: local).first
        try expect(full?.chargeCount == 53 && full?.nextTwelveMonths == 106 && full?.monthlyAmounts.count == 13 &&
                   full?.remainingMonth == 2 && full?.monthlyAmounts[day(2025, 1, 1, in: local)] == 10,
                   "Weekly charges use actual civil occurrences across daylight saving and two partial January periods")
        try expect(limited?.chargeCount == 3 && limited?.firstChargeDate == day(2024, 2, 14, in: local) &&
                   limited?.nextTwelveMonths == 6 && limited?.remainingMonth == 0,
                   "Only eligible charges from the end of the trial until termination count")
    }

    private static func lifecycleProjections() throws {
        let utc = calendar("UTC")
        let jan3 = day(2025, 1, 3, in: utc)
        let jan10 = day(2025, 1, 10, in: utc)
        let jan17 = day(2025, 1, 17, in: utc)
        let jan24 = day(2025, 1, 24, in: utc)
        var record = Subscription(name: "每周服务", amount: 10, cycle: .weekly, renewalDate: jan3,
                                  trialEndDate: jan10, lifecycle: SubscriptionLifecycle(renewalMode: .pendingCancellation,
                                                                                     endsOn: jan10, calendar: utc), calendar: utc)
        try expect(record.renewalDates(from: jan3, through: jan24, calendar: utc) == [jan10, jan17, jan24],
                   "A pending cancellation is not known to stop billing after the current rights period")
        record.lifecycle?.renewalMode = .disabled
        let disabled = LedgerSnapshot(subscriptions: [record])
        let events = LedgerAnalytics.scheduledEvents(disabled, from: jan3, through: jan24, calendar: utc)
        try expect(events.map(\.kind) == [.trialEnd] && events.map(\.date) == [jan10],
                   "Disabling repeats removes an ineligible charge but preserves the trial reminder on the rights end")
        let expired = record.lifecycleState(on: jan10, calendar: utc)
        try expect(expired.primary == .expired && expired.primaryTitle == LedgerLocalization.text("预计已到期") &&
                   expired.verification == .dateEstimate,
                   "Passing a rights estimate cannot silently confirm provider termination")

        record.trialEndDate = nil
        record.lifecycle = SubscriptionLifecycle(renewalMode: .enabled, pausedOn: jan10, resumesOn: jan24,
                                                 trackingPaused: true, pauseBilling: true, calendar: utc)
        try expect(record.renewalDates(from: jan3, through: jan24, calendar: utc) == [jan3, jan24],
                   "A service pause with blocked billing filters [pause, resume) while preserving the calendar anchor")
        let paused = record.lifecycleState(on: jan10, calendar: utc)
        try expect(paused.phase == .paused && !paused.isActive && paused.trackingPaused && paused.nextChargeDate == jan24,
                   "Phase, tracking preference and resumption forecast remain independent")
        record.lifecycle?.pauseBilling = false
        try expect(record.renewalDates(from: jan3, through: jan24, calendar: utc) == [jan3, jan10, jan17, jan24],
                   "An explicit still-billed pause does not alter expected charges")
        record.lifecycle = SubscriptionLifecycle(renewalMode: .enabled, terminatedOn: jan17, calendar: utc)
        try expect(record.renewalDates(from: jan3, through: jan24, calendar: utc) == [jan3, jan10] &&
                   record.lifecycleState(on: jan17, calendar: utc).primary == .terminated,
                   "Termination stops charges on and beyond the recorded terminal day")
        let terminated = Subscription(name: "试用终止", amount: 10, cycle: .weekly, renewalDate: jan3, trialEndDate: jan10,
                                      lifecycle: SubscriptionLifecycle(renewalMode: .enabled, terminatedOn: jan10, calendar: utc), calendar: utc)
        let terminalTrial = LedgerAnalytics.scheduledEvents(LedgerSnapshot(subscriptions: [terminated]), from: jan3, through: jan24, calendar: utc)
        try expect(terminalTrial.isEmpty,
                   "An explicit termination supersedes a trial on the terminal day")
        record.status = .paused
        record.lifecycle = SubscriptionLifecycle(resumesOn: jan10, calendar: utc)
        try LedgerValidation.validate(record)
        try expect(record.renewalDates(from: jan3, through: jan17, calendar: utc) == [jan10, jan17],
                   "Legacy paused entries can schedule resumption without inventing a pause start")
        record.lifecycle = SubscriptionLifecycle(pausedOn: jan10, resumesOn: jan10, calendar: utc)
        try rejects { try LedgerValidation.validate(record) }

        let old = Data(#"{"version":2,"subscriptions":[],"budgets":{}}"#.utf8)
        let restored = try LedgerStorage.decodeBackup(old)
        try expect(restored.version == LedgerSnapshot.formatVersion && restored.billingReviews.isEmpty && restored.lifecycleEvents.isEmpty,
                   "V2 inputs normalize without inventing reviews or events")
    }

    private static func billingEligibility() throws {
        let utc = calendar("UTC")
        let anchor = day(2024, 1, 31, in: utc)
        let trial = day(2024, 2, 29, in: utc)
        let march = day(2024, 3, 31, in: utc)
        let start = day(2024, 2, 15, in: utc)
        let monthly = Subscription(name: "试用月付", amount: 10, renewalDate: anchor, trialEndDate: trial, startsOn: start, calendar: utc)
        try expect(monthly.renewalDates(from: anchor, through: march, calendar: utc) == [trial, march],
                   "A free trial excludes earlier charges, allows its last day, and preserves the month-end anchor")

        var lateStart = monthly
        lateStart.startsOn = day(2024, 3, 10, in: LedgerCalendar.current)
        try expect(lateStart.nextRenewal(on: anchor, calendar: utc) == march, "The later service start also bounds the forecast")

        var oneTime = monthly
        oneTime.cycle = .once
        try expect(oneTime.nextRenewal(on: march, calendar: utc) == nil && !oneTime.isOverdue(on: march, calendar: utc),
                   "An ineligible one-time anchor is never relocated or marked overdue")
        var nonrenewing = monthly
        nonrenewing.autoRenew = false
        try expect(nonrenewing.nextRenewal(on: anchor, calendar: utc) == nil,
                   "An ineligible anchor does not create a later charge when renewal is disabled")
        let eligibleOnce = Subscription(name: "单次", amount: 10, cycle: .once, renewalDate: trial, trialEndDate: trial, startsOn: start, calendar: utc)
        try expect(eligibleOnce.isOverdue(on: march, calendar: utc), "An eligible one-time anchor keeps overdue behavior")

        let review = LedgerBillingReview(subscriptionID: monthly.id, date: anchor, amount: 10, currencyCode: "CNY", calendar: utc)
        let payment = LedgerPayment(subscriptionID: monthly.id, subscriptionName: monthly.name, date: anchor,
                                    amount: 10, currencyCode: "CNY", billingDate: anchor, calendar: utc)
        let ledger = LedgerSnapshot(subscriptions: [monthly], payments: [payment], billingReviews: [review])
        let reviewed = LedgerAnalytics.expectedBills(ledger, from: anchor, through: trial, asOf: trial, calendar: utc)
        try expect(reviewed.map(\.date) == [anchor, trial] && reviewed.first?.isScheduled == false && reviewed.first?.summary.state == .paid,
                   "Removing an ineligible forecast leaves manually reviewed amounts and linked actual payments available")
    }

    private static func outstandingBalanceFocus() throws {
        let utc = calendar("UTC")
        let due = day(2025, 2, 7, in: utc)
        let second = day(2025, 2, 14, in: utc)
        let retry = day(2025, 2, 15, in: utc)
        let third = day(2025, 2, 21, in: utc)
        let record = Subscription(name: "Weekly", amount: 20, currencyCode: "USD", cycle: .weekly,
                                  renewalDate: due, calendar: utc)
        func payment(_ amount: Decimal, for date: Date) -> LedgerPayment {
            LedgerPayment(subscriptionID: record.id, subscriptionName: record.name, date: date, amount: amount,
                          currencyCode: "USD", billingDate: date, calendar: utc)
        }
        var snapshot = LedgerSnapshot(subscriptions: [record], payments: [payment(8, for: due)])
        func state(_ date: Date) -> SubscriptionLifecycleState {
            LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: date, calendar: utc)
        }
        let partial = state(day(2025, 2, 8, in: utc))
        try expect(partial.primary == .renewalUnconfirmed && partial.primaryTitle == LedgerBillingSummary.State.partiallyPaid.title &&
                   partial.focusDate == due && partial.nextChargeDate == second,
                   "The card keeps an outstanding partial bill in focus without shifting next week's charge")
        snapshot.payments.append(payment(20, for: second))
        snapshot.billingReviews = [LedgerBillingReview(subscriptionID: record.id, date: due, amount: 20, currencyCode: "USD",
                                                       state: .retrying, retryOn: retry, calendar: utc)]
        let pending = state(retry)
        try expect(pending.billing?.state == .partiallyPaid && pending.billing?.dueDate == due &&
                   pending.focusKind == .retry && pending.focusDate == retry && pending.retryDate == retry &&
                   pending.daysRemaining == 0 && pending.nextChargeDate == third,
                   "Paying a later weekly bill cannot hide today's retry for an earlier balance")
        var overlap = snapshot
        overlap.payments.removeLast()
        let secondRetry = day(2025, 2, 17, in: utc)
        overlap.billingReviews.append(LedgerBillingReview(subscriptionID: record.id, date: second, amount: 20,
                                                          currencyCode: "USD", state: .failed, retryOn: secondRetry, calendar: utc))
        let firstAttempt = LedgerAnalytics.lifecycleState(for: record, in: overlap, on: retry, calendar: utc)
        let nextAttempt = LedgerAnalytics.lifecycleState(for: record, in: overlap, on: secondRetry, calendar: utc)
        try expect(firstAttempt.focusDate == retry && firstAttempt.billing?.dueDate == due &&
                   nextAttempt.focusDate == secondRetry && nextAttempt.billing?.dueDate == second,
                   "Overlapping retries follow the nearest live attempt and its original bill, independent of review order")
        snapshot.payments.append(payment(12, for: due))
        let settled = state(retry)
        try expect(settled.focusDate == third && settled.retryDate == nil && settled.billing?.state == .paid,
                   "Only paying the remaining balance clears its retry and restores the next charge")
        snapshot.payments.append(payment(5, for: third))
        try expect(state(retry).primary == .active && state(retry).focusDate == third,
                   "A partial prepayment is not an overdue balance")
    }

    private static func historicalActionsAndCivilDays() throws {
        let zone = calendar("America/Sao_Paulo")
        let gap = zone.startOfDay(for: day(2018, 11, 4, in: zone))
        let next = day(2018, 11, 5, in: zone)
        try expect(LedgerCalendar.civilDays(from: gap, to: next, calendar: zone) == 1 &&
                   LedgerCalendar.civilDays(from: next, to: gap, calendar: zone) == -1 &&
                   LedgerCalendar.civilDays(from: gap.addingTimeInterval(3600), to: gap, calendar: zone) == 0,
                   "Countdowns use local days in both directions across a skipped midnight")

        let due = day(2025, 10, 1, in: zone)
        let today = day(2025, 12, 20, in: zone)
        let plan = Subscription(name: "Annual", amount: 120, currencyCode: "USD", cycle: .yearly,
                                renewalDate: due, calendar: zone)
        let partial = LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: due,
                                    amount: 50, currencyCode: "USD", billingDate: due, calendar: zone)
        var snapshot = LedgerSnapshot(subscriptions: [plan], payments: [partial])
        func actions() -> [LedgerActionTask] {
            LedgerActions.overview(snapshot, settings: LedgerActionSettings(), on: today, calendar: zone).bills
        }
        let open = actions()
        try expect(open.count == 1 && open.first?.date == due &&
                   LedgerAnalytics.expectedBills(snapshot, from: today, through: today, asOf: today, calendar: zone).isEmpty,
                   "A partial installment survives the task lookback without leaking into a selected calendar range")
        let fullQuote = LedgerFormatting.amount(120, currencyCode: "USD")
        try expect(open.first?.detail == LedgerLocalization.format("%@ · 账单金额 %@", LedgerBillingSummary.State.partiallyPaid.title, fullQuote),
                   "Action rows use the localized bill amount without a second currency prefix")
        snapshot.billingReviews = [LedgerBillingReview(subscriptionID: plan.id, date: due, amount: 120,
                                                        currencyCode: "USD", calendar: zone)]
        try expect(actions().map(\.id) == open.map(\.id), "A pinned price does not add a second task")
        snapshot.billingReviews = []
        snapshot.payments.append(LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: today,
                                                amount: 70, currencyCode: "USD", billingDate: due, calendar: zone))
        try expect(actions().isEmpty, "The last installment settles an older task")
        var other = partial
        other.currencyCode = "EUR"
        let second = snapshot.payments[1]
        snapshot.payments = [other, second]
        try expect(actions().count == 1, "An unrelated currency before the partial payment cannot hide it")
        snapshot.payments = [other]
        try expect(actions().isEmpty, "A different currency alone cannot infer an old balance")
        other.kind = .refund
        other.currencyCode = "USD"
        snapshot.payments = [second, other]
        try expect(actions().isEmpty, "A recorded refund keeps the old bill out of inferred partial tasks")
        snapshot.payments = [partial]
        snapshot.subscriptions[0].status = .cancelled
        try expect(actions().isEmpty, "A stale payment link cannot create an inferred bill for a cancelled plan")
    }

    private static func historicalBalanceFocus() throws {
        let utc = calendar("UTC")
        let due = day(2025, 10, 1, in: utc)
        let next = day(2026, 10, 1, in: utc)
        let later = day(2025, 12, 20, in: utc)
        let plan = Subscription(name: "Annual", amount: 120, currencyCode: "USD", cycle: .yearly, renewalDate: due, calendar: utc)
        func linked(_ amount: Decimal, _ kind: LedgerPayment.Kind = .paid) -> LedgerPayment {
            LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: due, amount: amount,
                          currencyCode: "USD", kind: kind, billingDate: due, calendar: utc)
        }
        let partial = linked(50)
        func state(_ record: Subscription, payments: [LedgerPayment]) -> SubscriptionLifecycleState {
            let ledger = LedgerSnapshot(subscriptions: [record], payments: payments)
            return LedgerAnalytics.lifecycleState(for: record, in: ledger, on: later, calendar: utc)
        }
        let open = state(plan, payments: [partial])
        try expect(open.billing?.state == .partiallyPaid && open.focusDate == due &&
                   open.billing?.paid == 50 && open.nextChargeDate == next,
                   "A linked annual balance survives the 30-day forecast window without changing the next renewal")
        try expect(state(plan, payments: [partial, linked(70)]).focusDate == next && state(plan, payments: []).focusDate == next,
                   "A settled bill or an old forecast alone never creates a balance")
        try expect(state(plan, payments: [partial, linked(50, .refund)]).focusDate == next,
                   "A recorded refund cannot reopen an old paid bill")
        var moved = plan
        moved.cycle = .once
        moved.renewalDate = day(2026, 10, 1, in: LedgerCalendar.current)
        try expect(state(moved, payments: [partial]).focusDate == next, "A stale payment link cannot revive an obsolete schedule")
        for status in [SubscriptionStatus.paused, .cancelled, .completed] {
            var stopped = plan
            stopped.status = status
            try expect(state(stopped, payments: [partial]).focusDate != due, "No inferred past charge for an inactive plan")
        }
    }

    private static func linkedQuotePreservation() throws {
        let local = calendar("America/Los_Angeles")
        let dates = (1...9).map { day(2026, $0, 1, in: local) }
        let today = day(2026, 2, 15, in: local)
        let plan = Subscription(name: "Studio", amount: 50, currencyCode: "USD", renewalDate: dates[0], calendar: local)
        func payment(_ amount: Decimal, _ due: Date?, _ currency: String = "USD",
                     _ kind: LedgerPayment.Kind = .paid, on date: Date? = nil) -> LedgerPayment {
            LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: date ?? today, amount: amount,
                          currencyCode: currency, kind: kind, billingDate: due, calendar: local)
        }
        let reviewed = LedgerBillingReview(subscriptionID: plan.id, date: dates[3], amount: 33, currencyCode: "CAD",
                                           state: .disputed, calendar: local)
        let base = LedgerSnapshot(subscriptions: [plan], payments: [
            payment(20, dates[0]), payment(30, dates[0]), payment(15, dates[1]), payment(50, dates[2]),
            payment(33, dates[3], "USD"), payment(50, dates[4], "EUR"), payment(50, dates[5], "USD", .refund),
            payment(50, dates[6], on: dates[6]), payment(50, nil), payment(50, today),
            payment(50, dates[7]), payment(50, dates[7], "USD", .refund)
        ], billingReviews: [reviewed])
        var edited = base
        edited.preserveLinkedQuotes(from: plan, on: today, calendar: local)
        try expect(edited == base, "Ordinary edits leave the ledger untouched")
        edited.subscriptions[0].amount = 120
        edited.appendLifecycleEvents(from: base, on: today)
        edited.preserveLinkedQuotes(from: plan, on: today, calendar: local)
        let raised = edited
        edited.subscriptions[0].currencyCode = "EUR"
        edited.appendLifecycleEvents(from: raised, on: today)
        edited.preserveLinkedQuotes(from: raised.subscriptions[0], on: today, calendar: local)
        let updated = edited.subscriptions[0]
        func bill(_ i: Int) -> LedgerBillingSummary {
            LedgerAnalytics.billingSummary(for: updated, dueOn: dates[i], in: edited, on: today, calendar: local)
        }
        try expect(edited.billingReviews.count == 5 && edited.billingReviews.first == reviewed &&
                   edited.payments == base.payments && edited.lifecycleEvents.map(\.kind) == [.priceChanged, .priceChanged],
                   "Pin one quote per paid occurrence without overwriting explicit reviews or fabricating review events")
        try expect(bill(0).state == .paid && bill(0).quotedAmount == 50 && bill(1).state == .partiallyPaid &&
                   bill(1).currencyCode == "USD" && bill(1).quotedAmount - bill(1).paid == 35 &&
                   bill(2).state == .paid && bill(7).state == .refunded,
                   "Preserve the original currency on split payments, partial balances, prepayments and paid refunds")
        try expect(bill(4).review == nil && bill(5).review == nil && bill(6).review == nil &&
                   bill(8).currencyCode == "EUR" && bill(8).quotedAmount == 120,
                   "Mismatched currencies, standalone refunds and future entries do not create quotes for the old plan")
        let march = LedgerAnalytics.financeOverview(edited, on: dates[2], calendar: local)
        try expect(march?.currentMonth.totals == ["EUR": 120] && march?.remainingMonth.isEmpty == true,
                   "The forecast follows the new plan while a prepaid bill stays settled")
        let restored = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(edited))
        try expect(restored == edited && restored.version == LedgerSnapshot.formatVersion,
                   "Preserved quotes use the current portable backup format")
    }

    private static func priceProjection() throws {
        let zone = calendar("America/Los_Angeles")
        let start = day(2024, 1, 31, in: zone)
        let today = day(2024, 1, 17, in: zone)
        let offer = LedgerPriceChange(date: start, amount: 5, calendar: zone)
        let regular = LedgerPriceChange(date: day(2024, 4, 1, in: zone), amount: 14, calendar: zone)
        let steps = [offer, regular]
        var plan = Subscription(name: "Offer", amount: 10, currencyCode: "USD", renewalDate: start,
                                priceChanges: steps, calendar: zone)
        let chart = LedgerPriceProjection(plan: plan, on: today, calendar: zone)
        try expect(chart.months.count == 12 && chart.months.allSatisfy { $0.count == 1 && $0.baseline == 10 }
                   && chart.total == 141 && chart.difference == 21 && chart.months[2].amount == 5
                   && chart.months[3].amount == 14, "Price chart keeps month-end renewal days across DST")
        try expect(LedgerPriceProjection.suggestedDate(in: plan, on: today, calendar: zone) == day(2024, 2, 29, in: zone)
                   && LedgerPriceProjection.firstCharge(for: regular, in: plan, calendar: zone) == day(2024, 4, 30, in: zone),
                   "Draft suggests the next open charge date and distinguishes effective from billing day")
        let moved = LedgerPriceChange(date: day(2024, 4, 10, in: zone), amount: 0, calendar: zone)
        plan.priceChanges = LedgerPriceProjection.applying(moved, replacing: offer, to: steps)
        try expect(plan.priceChanges == [regular, moved]
                   && LedgerPriceProjection.firstCharge(for: regular, in: plan, calendar: zone) == nil
                   && LedgerPriceProjection.applying(regular, replacing: offer, to: steps) == nil
                   && LedgerPriceProjection.applying(offer, replacing: nil, to: steps) == nil,
                   "Moved changes are sorted, superseded prices have no bill and duplicates are rejected")
        let partial = LedgerPriceProjection(plan: plan, on: day(2024, 2, 1, in: zone), calendar: zone)
        try expect(partial.total == 20 && partial.difference == -100 && partial.months.last?.amount == 0,
                   "Free scheduled months count towards the baseline")
        let midMonth = LedgerPriceProjection(plan: plan, on: day(2024, 2, 29, in: zone), calendar: zone)
        try expect(midMonth.months.first?.amount == 10 && midMonth.months.last?.start == day(2025, 1, 1, in: zone),
                   "Today is included and the chart stops after twelve local calendar months")
    }

    private static func datedPrices() throws {
        let local = calendar("Pacific/Kiritimati")
        let january = day(2024, 1, 31, in: local)
        let leap = day(2024, 2, 29, in: local)
        let april = day(2024, 4, 30, in: local)
        let plan = Subscription(name: "Orbit", amount: 10, currencyCode: "USD", renewalDate: january,
                                priceChanges: [
                                    LedgerPriceChange(date: leap, amount: 15, calendar: local),
                                    LedgerPriceChange(date: day(2024, 3, 1, in: local), amount: 0, calendar: local),
                                    LedgerPriceChange(date: april, amount: 13.125, calendar: local)
                                ], calendar: local)
        let ledger = LedgerSnapshot(subscriptions: [plan])
        let renewals = LedgerAnalytics.renewals(ledger, from: january, through: april, calendar: local)
        try expect(plan.price(on: leap.addingTimeInterval(-1), calendar: local) == 10 &&
                   plan.price(on: leap, calendar: local) == 15 &&
                   renewals.map(\.planAmount) == [10, 15, 0, 13.125] &&
                   LedgerAnalytics.expenses(for: renewals) == ["USD": 38.125],
                   "Price changes apply on the local effective day without moving the month-end renewal")
        let year = LedgerAnalytics.renewalYear(ledger, on: january, calendar: local)
        try expect(year.totals == ["USD": 143.125] && year.savings(excluding: [plan.id]) == year.totals &&
                   LedgerAnalytics.financeOverview(ledger, on: january, calendar: local)?.nextTwelveMonths == year.totals &&
                   LedgerAnalytics.savingsOptions(ledger, on: january, calendar: local).first?.nextTwelveMonths == 143.125,
                   "The next twelve months include a free period and the price after the promotion")
        try expect(LedgerAnalytics.totals(ledger, on: january, calendar: local).first?.yearly == 120 &&
                   LedgerAnalytics.totals(ledger, on: leap, calendar: local).first?.yearly == 180,
                   "Annualized cost uses the reference day's rate independently of the dated forecast")
        let forecast = String(decoding: LedgerAnalytics.forecastCSV(ledger, startingOn: january, calendar: local), as: UTF8.self)
        try expect(forecast.contains("\"2024-02-29\",\"预计扣费\",\"Orbit\",\"USD\",\"15\"") &&
                   forecast.contains("\"2024-03-31\",\"预计扣费\",\"Orbit\",\"USD\",\"0\""),
                   "Forecast CSV uses the amount for each charge rather than the starting price")
        let beforeTrialEnd = day(2024, 2, 25, in: local)
        let trial = Subscription(name: "Trial", amount: 10, currencyCode: "USD", renewalDate: leap,
                                 trialEndDate: leap, priceChanges: plan.priceChanges, calendar: local)
        let trialLedger = LedgerSnapshot(subscriptions: [trial])
        let state = LedgerAnalytics.lifecycleState(for: trial, in: trialLedger, on: beforeTrialEnd, calendar: local)
        let week = LedgerAnalytics.renewalWeek(trialLedger, on: beforeTrialEnd, calendar: local)
        try expect(state.trialBalancePreview?.amount == 15 && week.totals == ["USD": 15] && week.trialCount == 1 &&
                   LedgerAnalytics.month(trialLedger, containing: leap, calendar: local)?.events.map(\.planAmount) == [0, 15],
                   "A trial and charge on the same day show the upcoming price exactly once")

        let may = day(2024, 5, 1, in: local)
        let weekly = Subscription(name: "Music", amount: 5, currencyCode: "USD", cycle: .weekly, renewalDate: may,
                                  priceChanges: [
                                      LedgerPriceChange(date: day(2024, 5, 3, in: local), amount: 10, calendar: local),
                                      LedgerPriceChange(date: day(2024, 5, 22, in: local), amount: 2, calendar: local)
                                  ], calendar: local)
        let mixed = LedgerSnapshot(subscriptions: [weekly], budgets: ["USD": 30])
        guard let overview = LedgerAnalytics.financeOverview(mixed, on: may, calendar: local) else {
            throw Failure(message: "Missing weekly forecast")
        }
        let rates = LedgerExchangeRates(date: "2024-05-01", unitsPerUSD: ["USD": 1, "CNY": 2])
        let totals = LedgerCombinedOverview(report: overview, snapshot: mixed, on: may, calendar: local,
                                            rates: rates, currency: "CNY")
        let options = LedgerAnalytics.savingsOptions(mixed, on: may, calendar: local)
        try expect(totals.forecast == 58 && totals.remaining == 58 && totals.budget == 60 &&
                   overview.monthlyPlan(in: "USD", excluding: options) == 0,
                   "Two price boundaries in one month reconcile with the budget and savings deduction")
        for remaining in [false, true] {
            let mix = LedgerSpendMix(snapshot: mixed, on: may, calendar: local, rates: rates, currency: "CNY", remaining: remaining)
            try expect(mix.total == 58 && mix.entries.map(\.amount) == [5, 10, 10, 2, 2],
                       "Spend orbit and remaining bills use the same local-day prices with and without a review index")
        }
    }

    private static func datedPriceCorrections() throws {
        let local = LedgerCalendar.current
        let dates = (1...5).map { day(2026, $0, 1, in: local) }
        let today = day(2026, 1, 15, in: local)
        let plan = Subscription(name: "Studio", amount: 10, currencyCode: "USD", renewalDate: dates[0],
                                priceChanges: [LedgerPriceChange(date: dates[1], amount: 20)], calendar: local)
        func payment(_ due: Date, _ amount: Decimal) -> LedgerPayment {
            LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: today, amount: amount,
                          currencyCode: "USD", billingDate: due)
        }
        let paid = payment(dates[0], 10)
        let credit = LedgerPayment(subscriptionID: plan.id, subscriptionName: plan.name, date: today, amount: 2,
                                   currencyCode: "USD", kind: .refund, billingDate: dates[0], refundOf: paid.id)
        let quote = LedgerBillingReview(subscriptionID: plan.id, date: dates[3], amount: 18, currencyCode: "EUR")
        let before = LedgerSnapshot(subscriptions: [plan], payments: [paid, credit, payment(dates[1], 7), payment(dates[2], 20)],
                                    billingReviews: [quote])
        var edited = before
        edited.subscriptions[0].priceChanges = [LedgerPriceChange(date: dates[1], amount: 30)]
        edited.appendLifecycleEvents(from: before, on: today)
        edited.preserveLinkedQuotes(from: plan, on: today)
        func bill(_ i: Int) -> LedgerBillingSummary {
            LedgerAnalytics.billingSummary(for: edited.subscriptions[0], dueOn: dates[i], in: edited, on: today)
        }
        try expect(edited.billingReviews.count == 3 && bill(0).review == nil && bill(0).state == .partiallyRefunded &&
                   bill(1).quotedAmount == 20 && bill(1).quotedAmount - bill(1).paid == 13 &&
                   bill(2).state == .paid && bill(3).review == quote && bill(4).quotedAmount == 30,
                   "Correcting a scheduled rate pins the previous dated quote only for affected linked bills")
        try expect(edited.lifecycleEvents.map(\.kind) == [.priceChanged] && edited.lifecycleEvents.first?.effectiveOn == dates[1] &&
                   edited.payments == before.payments && LedgerStorage.exportPaymentCSV(before) == LedgerStorage.exportPaymentCSV(edited),
                   "A single dated change is auditable and cannot rewrite a historical payment or its refund")
        let january = LedgerAnalytics.lifecycleState(for: edited.subscriptions[0], in: edited, on: today, calendar: local)
        let march = LedgerAnalytics.lifecycleState(for: edited.subscriptions[0], in: edited, on: dates[2], calendar: local)
        try expect(january.nextChargeDate == dates[1] && january.nextBillQuote?.amount == 20 &&
                   march.nextChargeDate == dates[3] && march.nextBillQuote?.amount == 18 && march.nextBillQuote?.currencyCode == "EUR",
                   "Next quotes respect pinned and manually reviewed prices even while an earlier bill has focus")
        let feb = LedgerAnalytics.financeOverview(edited, on: dates[1], calendar: local)
        try expect(feb?.currentMonth.totals == ["USD": 30] && feb?.remainingMonth == ["USD": 13] &&
                   LedgerAnalytics.actualExpenses(edited, from: today, through: today)["USD"]?.net == 35,
                   "The plan, the pinned balance and the recorded net remain independent")
        try expect(try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(edited)) == edited,
                   "Quotes and linked refunds survive a dated-plan backup")
    }

    private static func datedPriceBackups() throws {
        let local = calendar("America/Los_Angeles")
        let first = day(2024, 1, 1, in: local)
        let start = day(2024, 2, 29, in: local)
        let rate = Decimal(140_123) / 10_000
        let change = LedgerPriceChange(date: start, amount: rate, calendar: local)
        let pause = LedgerPriceChange(date: day(2024, 3, 10, in: local), amount: 0, calendar: local)
        let plain = Subscription(name: "Original", amount: 7, renewalDate: first, calendar: local)
        var plan = plain
        plan.priceChanges = [change, pause]
        let ledger = LedgerSnapshot(subscriptions: [plan])
        let restored = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(ledger))
        let remote = calendar("Pacific/Kiritimati")
        try expect(restored == ledger && restored.version == LedgerSnapshot.formatVersion &&
                   restored.subscriptions[0].price(on: day(2024, 2, 29, in: remote), calendar: remote) == rate,
                   "Dated prices preserve exact decimals and civil dates across devices")
        let csv = String(decoding: LedgerStorage.exportCSV(ledger), as: UTF8.self)
        let old = LedgerSnapshot(subscriptions: [plain])
        try expect(csv.contains("\"Original\",\"7\",\"CNY\"") && csv.contains("\"2024-02-29 = 14.0123 | 2024-03-10 = 0\"") &&
                   !String(decoding: LedgerStorage.exportCSV(old), as: UTF8.self).contains("调价记录"),
                   "Subscription CSV preserves the base and adds a schedule column only when necessary")
        func reject(_ changes: [LedgerPriceChange], cycle: BillingCycle = .monthly) throws {
            var record = plain
            record.priceChanges = changes
            record.cycle = cycle
            let invalid = LedgerSnapshot(subscriptions: [record])
            try rejects { try LedgerValidation.validate(record) }
            try rejects { _ = try LedgerStorage.decodeBackup(JSONEncoder().encode(invalid)) }
            try rejects { _ = try LedgerStorage.encodeBackup(invalid) }
        }
        try reject([change], cycle: .once)
        try reject([pause, change])
        try reject([change, LedgerPriceChange(date: start.addingTimeInterval(3600), amount: 14, calendar: local)])
        for value in [Decimal(-1), Decimal(1_000_000_000), Decimal(1) / 100_000] {
            try reject([LedgerPriceChange(date: start, amount: value, calendar: local)])
        }
        let many = (0...LedgerPriceChange.limit).map {
            LedgerPriceChange(date: local.date(byAdding: .day, value: $0, to: first)!, amount: Decimal($0), calendar: local)
        }
        try reject(many)
        plan.priceChanges = Array(many.dropLast())
        try LedgerValidation.validate(plan)
        let malformed = Data(#"[{"effectiveOn":{"year":2024,"month":2,"day":30},"amount":30}]"#.utf8)
        try reject(JSONDecoder().decode([LedgerPriceChange].self, from: malformed))
        let legacy = try LedgerStorage.encodeBackup(old)
        var object = try JSONSerialization.jsonObject(with: legacy) as! [String: Any]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("ledger.json")
        let store = LedgerStorage(fileURL: file)
        for version in 1...6 {
            object["version"] = version
            let data = try JSONSerialization.data(withJSONObject: object)
            try expect(try LedgerStorage.decodeBackup(data) == old, "An older ledger has a flat price until edited")
            if version == 6 { try data.write(to: file) }
        }
        try store.save(ledger, replacing: old)
        let updates = try store.checkpoints().filter { $0.kind == .update }
        try expect(try updates.count == 1 && store.checkpointSnapshot(updates[0]) == old && store.load() == ledger,
                   "The first write on v6 retains a recoverable copy of the original ledger")
    }

    private static func occurrenceReviewsAndTimeline() throws {
        let utc = calendar("UTC")
        let due = day(2025, 2, 7, in: utc)
        let retry = day(2025, 2, 8, in: utc)
        let next = day(2025, 2, 14, in: utc)
        let record = Subscription(name: "周订阅", amount: 20, currencyCode: "USD", cycle: .weekly, renewalDate: due, calendar: utc)
        let grace = day(2025, 2, 10, in: utc)
        let review = LedgerBillingReview(subscriptionID: record.id, date: due, amount: 20, currencyCode: "USD", state: .failed,
                                        retryOn: retry, graceEndsOn: grace, note: "测试失败原因", calendar: utc)
        let partial = LedgerPayment(subscriptionID: record.id, subscriptionName: record.name, date: retry, amount: 10,
                                    currencyCode: "USD", billingDate: due, calendar: utc)
        let refund = LedgerPayment(subscriptionID: record.id, subscriptionName: record.name, date: retry, amount: 10,
                                   currencyCode: "USD", kind: .refund, billingDate: due, calendar: utc)
        let unlinked = LedgerPayment(subscriptionID: record.id, subscriptionName: record.name, date: due, amount: 20,
                                     currencyCode: "USD", calendar: utc)
        let foreign = LedgerPayment(subscriptionID: record.id, subscriptionName: record.name, date: due, amount: 20,
                                    currencyCode: "CNY", billingDate: due, calendar: utc)
        var snapshot = LedgerSnapshot(subscriptions: [record], payments: [partial, unlinked, foreign], billingReviews: [review])
        func summary(on day: Date) -> LedgerBillingSummary {
            LedgerAnalytics.billingSummary(for: record, dueOn: due, in: snapshot, on: day, calendar: utc)
        }
        try expect(summary(on: due).state == .failed && summary(on: due).paid == 0, "Only matching dated, same-currency linked actuals settle an occurrence")
        let issue = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: due, calendar: utc)
        try expect(issue.primary == .paymentIssue && issue.focusKind == .retry && issue.focusDate == retry && issue.entitlement == .unknown,
                   "A confirmed billing issue takes focus without assuming service rights")
        var disputed = snapshot
        disputed.billingReviews[0].state = .disputed
        let dispute = LedgerAnalytics.lifecycleState(for: record, in: disputed, on: due, calendar: utc)
        try expect(dispute.focusDate == due && dispute.retryDate == nil && dispute.graceEndDate == nil,
                   "Switching an unpaid bill to a dispute supersedes its retry schedule")
        let outstanding = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: retry, calendar: utc)
        try expect(outstanding.retryDate == retry && outstanding.graceEndDate == grace,
                   "The unpaid part of a failed charge can still be retried today")
        let elapsed = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: day(2025, 2, 11, in: utc), calendar: utc)
        try expect(elapsed.retryDate == nil && elapsed.graceEndDate == nil, "Past dates do not appear as upcoming retries")
        try expect(summary(on: retry).state == .partiallyPaid, "A linked confirmed partial payment supersedes a stale failed review")
        snapshot.billingReviews[0].state = .refundPending
        try expect(summary(on: retry).state == .refundPending, "A requested refund does not count as a confirmed refund")
        var fullyPaid = snapshot
        fullyPaid.payments.append(LedgerPayment(
            subscriptionID: record.id, subscriptionName: record.name, date: retry, amount: 10,
            currencyCode: "USD", billingDate: due, calendar: utc
        ))
        try expect(LedgerAnalytics.isOccurrenceSettled(fullyPaid, subscription: record, date: due, asOf: retry, calendar: utc),
                   "A pending refund does not reopen the charge reminder for a fully paid bill")
        let pending = LedgerAnalytics.lifecycleState(for: record, in: fullyPaid, on: retry, calendar: utc)
        try expect(pending.primary == .paymentIssue && pending.focusKind == .charge && pending.focusDate == due &&
                   pending.retryDate == nil && pending.graceEndDate == nil, "Refunds point to the bill, not a stale retry")
        fullyPaid.billingReviews[0].state = .retrying
        let resolved = LedgerAnalytics.lifecycleState(for: record, in: fullyPaid, on: retry, calendar: utc)
        try expect(resolved.billing?.state == .paid && resolved.retryDate == nil && resolved.graceEndDate == nil &&
                   resolved.billing?.review?.dateText == review.dateText && resolved.billing?.review?.retryOn != nil,
                   "Settlement hides retry dates while keeping the original review intact")
        var service = record
        service.lifecycle = SubscriptionLifecycle(graceEndsOn: next, entitlement: .grace, calendar: utc)
        let independent = LedgerAnalytics.lifecycleState(for: service, in: fullyPaid, on: retry, calendar: utc)
        try expect(independent.graceEndDate == next, "Settling a bill preserves a separate subscription grace period")
        snapshot.payments.append(refund)
        try expect(summary(on: retry).state == .refunded && summary(on: retry).refunded == 10,
                   "Full refund compares to actual paid, not the larger quoted amount")
        snapshot.payments.removeAll { $0.id == partial.id }
        try expect(summary(on: retry).state == .refundRecorded && summary(on: retry).paid == 0,
                   "A refund with no linked confirmed payment cannot assert a full refund")
        snapshot.billingReviews[0].state = .skipped
        try expect(LedgerAnalytics.upcoming(snapshot, on: due, calendar: utc).first?.date == next &&
                   LedgerAnalytics.renewals(snapshot, from: due, through: next, calendar: utc).map(\.date) == [next] &&
                   LedgerAnalytics.isOccurrenceSettled(snapshot, subscription: record, date: due, asOf: due, calendar: utc),
                   "A skipped exact occurrence leaves future charges intact and is settled for reminders")

        snapshot.appendLifecycleEvents(from: LedgerSnapshot(), on: due, reason: "原始记录")
        let before = snapshot
        snapshot.subscriptions[0].isArchived = true
        snapshot.subscriptions[0].lifecycle = SubscriptionLifecycle(trackingPaused: true)
        snapshot.appendLifecycleEvents(from: before, on: retry)
        try expect(snapshot.lifecycleEvents.dropFirst(before.lifecycleEvents.count).map(\.kind) == [.archived, .tracking],
                   "Presentation and tracking changes each append their own event")
        let beforeTheme = snapshot
        snapshot.subscriptions[0].cardTheme = .productivity
        snapshot.appendLifecycleEvents(from: beforeTheme, on: retry)
        try expect(snapshot.lifecycleEvents == beforeTheme.lifecycleEvents &&
                   snapshot.subscriptions[0].category == record.category &&
                   LedgerAnalytics.upcoming(snapshot, on: due, calendar: utc).first?.date == next,
                   "Card theme is independent from the category, financial rules and audit timeline")
        let themedBackup = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(snapshot))
        try expect(themedBackup == snapshot, "V3 retains a card theme when selected")
        let beforeRemoval = snapshot
        snapshot.subscriptions.removeAll()
        snapshot.appendLifecycleEvents(from: beforeRemoval, on: next)
        let restored = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(snapshot))
        try expect(restored == snapshot && restored.lifecycleEvents.last?.kind == .removed &&
                   restored.lifecycleEvents.contains { $0.linkedPaymentID == refund.id && $0.kind == .refund } &&
                   restored.payments.count == 3 && restored.billingReviews.count == 1,
                   "V3 preserves audit, exact billing linkage and detached payment/review history after deleting the subscription")
        try rejects { _ = try LedgerStorage.encodeBackup(LedgerSnapshot(billingReviews: [review, review])) }
        var invalidReview = review
        invalidReview.retryOn = day(2025, 2, 6, in: utc)
        try rejects { try LedgerValidation.validate(invalidReview) }
    }

    private static func expectedBillBackfill() throws {
        let utc = calendar("UTC")
        let jan31 = day(2024, 1, 31, in: utc)
        let feb29 = day(2024, 2, 29, in: utc)
        let mar31 = day(2024, 3, 31, in: utc)
        let apr30 = day(2024, 4, 30, in: utc)
        let oldDay = day(2023, 11, 30, in: utc)
        let subscription = Subscription(name: "月末计划", amount: 20, currencyCode: "USD", renewalDate: jan31, calendar: utc)
        let skipped = LedgerBillingReview(subscriptionID: subscription.id, date: feb29, amount: 15, currencyCode: "USD", state: .skipped, calendar: utc)
        let oldReview = LedgerBillingReview(subscriptionID: subscription.id, date: oldDay, amount: 14, currencyCode: "USD", state: .failed, calendar: utc)
        let payment = LedgerPayment(subscriptionID: subscription.id, subscriptionName: subscription.name, date: apr30,
                                    amount: 20, currencyCode: "USD", billingDate: mar31, calendar: utc)
        let snapshot = LedgerSnapshot(subscriptions: [subscription], payments: [payment], billingReviews: [skipped, oldReview])
        let bills = LedgerAnalytics.expectedBills(snapshot, from: feb29, through: apr30, asOf: mar31, calendar: utc)
        try expect(bills.map(\.date) == [feb29, mar31, apr30] && Set(bills.map(\.id)).count == bills.count,
                   "Each anchored civil occurrence has one stable identity")
        try expect(bills[0].id == skipped.id && bills[0].isExcludedFromForecast && bills[0].amount == 15 && bills[0].summary.state == .skipped,
                   "A reviewed occurrence uses the historic quote and remains visible outside the forecast")
        try expect(bills[1].summary.state == .unconfirmed && bills[1].summary.paid == 0 && bills[2].summary.state == .notDue,
                   "Rebuilding historical bills never assumes that time alone or a future transaction settles them")
        try expect(LedgerAnalytics.renewals(snapshot, from: feb29, through: apr30, calendar: utc).map(\.date) == [mar31, apr30],
                   "Ordinary forecast continues to exclude skipped bills")

        let backfilled = LedgerAnalytics.backfilledBills(snapshot, asOf: apr30, lookbackDays: 8, calendar: utc)
        try expect(backfilled.map(\.date) == [oldDay, apr30] && !backfilled[0].isScheduled && backfilled[0].summary.state == .failed,
                   "Backfill includes an unresolved explicit review outside the scheduling horizon")
        let california = calendar("America/Los_Angeles")
        let repeated = LedgerAnalytics.backfilledBills(snapshot, asOf: day(2024, 4, 30, in: california), lookbackDays: 8, calendar: california)
        try expect(repeated.map(\.id) == backfilled.map(\.id) && snapshot.payments == [payment],
                   "Repeated reconstruction and time-zone changes do not duplicate rows or add actual payments")

        var settled = snapshot
        settled.payments.append(LedgerPayment(subscriptionID: subscription.id, subscriptionName: subscription.name, date: oldDay,
                                             amount: 14, currencyCode: "USD", billingDate: oldDay, calendar: utc))
        let settledIDs = LedgerAnalytics.backfilledBills(settled, asOf: apr30, lookbackDays: 8, calendar: utc).map(\.id)
        try expect(!settledIDs.contains(oldReview.id), "A stale old failure with a linked full payment leaves the unresolved backfill")
    }

    private static func versionFourRecycleAndTimeline() throws {
        let utc = calendar("UTC")
        let date = day(2024, 2, 29, in: utc)
        let original = Subscription(name: "电影订阅", amount: 10, renewalDate: date, planName: "个人", paymentMethod: "已存卡 A", calendar: utc)
        let payment = LedgerPayment(subscriptionID: original.id, subscriptionName: original.name, date: date, amount: 10, currencyCode: "CNY", calendar: utc)
        let old = LedgerSnapshot(subscriptions: [original], payments: [payment])
        var edited = old
        edited.subscriptions[0].amount = 12
        edited.subscriptions[0].planName = "家庭"
        edited.subscriptions[0].paymentMethod = "已存卡 B"
        edited.subscriptions[0].reminderDays = 5
        edited.subscriptions[0].status = .paused
        edited.appendLifecycleEvents(from: old, on: date, reason: "确认现有套餐变更")
        try expect(edited.lifecycleEvents.map(\.kind) == [.priceChanged, .planChanged, .paymentMethodChanged, .renewalChanged, .lifecycleChanged],
                   "Distinct edits produce distinguishable timeline events with independent provenance")
        try expect(edited.lifecycleEvents.allSatisfy { $0.before != $0.after && $0.note == "确认现有套餐变更" },
                   "Timeline retains prior and revised values with the actual editing reason")

        let deletion = LedgerDeletedSubscription(subscription: edited.subscriptions[0], deletedOn: date, calendar: utc)
        let shanghai = calendar("Asia/Shanghai")
        try expect(deletion.id == original.id && deletion.deletedOn == "2024-02-29" && deletion.date(in: shanghai) == day(2024, 2, 29, in: shanghai),
                   "Recently deleted entries use the same UUID and civil date across time zones")
        try expect(!LedgerDeletedSubscription(subscription: original, deletedOn: "2023-02-29").hasValidDate &&
                   !LedgerDeletedSubscription(subscription: original, deletedOn: "2024-2-9").hasValidDate,
                   "Recycle dates reject impossible and noncanonical ISO days")

        var deleted = edited
        deleted.subscriptions.removeAll()
        deleted.recentlyDeleted = [deletion]
        deleted.actionCenter = LedgerActionSettings(disabledKinds: ["missingDetails"])
        deleted.appendLifecycleEvents(from: edited, on: date)
        let backup = try LedgerStorage.encodeBackup(deleted)
        let reopened = try LedgerStorage.decodeBackup(backup)
        try expect(reopened == deleted && reopened.version == LedgerSnapshot.formatVersion && reopened.lifecycleEvents.last?.kind == .removed,
                   "Version four retains recyclable subscription fields, action preferences and financial history")
        var restored = reopened
        restored.subscriptions = [deletion.subscription]
        restored.recentlyDeleted.removeAll()
        restored.appendLifecycleEvents(from: reopened, on: date)
        try expect(restored.lifecycleEvents.last?.kind == .restored && restored.payments == [payment],
                   "Undoing deletion restores the same subscription and writes truthful restore history")
        let prior = Data(#"{"version":3,"subscriptions":[],"budgets":{}}"#.utf8)
        let migrated = try LedgerStorage.decodeBackup(prior)
        try expect(migrated.version == LedgerSnapshot.formatVersion && migrated.recentlyDeleted.isEmpty && migrated.actionCenter == nil,
                   "V3 remains readable with no invented preferences or deletions")
    }

    private static func portableCardCover() throws {
        let encoded = try String(contentsOfFile: "tests/fixtures/card-background.b64", encoding: .utf8)
        guard let photo = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw Failure(message: "Expected the portable JPEG fixture")
        }
        let record = Subscription(name: "自定义卡片", amount: 8.5)
        let previous = LedgerSnapshot(subscriptions: [record])
        var edited = record
        edited.appearance = CardAppearance(preset: "paper-oat", imageData: photo, zoom: 1.5,
                                           overlay: "dark", textTone: "auto")
        var styled = LedgerSnapshot(subscriptions: [edited])
        styled.appendLifecycleEvents(from: previous)
        try expect(styled.lifecycleEvents.isEmpty, "Changing visuals does not mutate financial or service history")
        let removed = LedgerSnapshot(recentlyDeleted: [LedgerDeletedSubscription(subscription: edited, deletedOn: "2026-12-02")])
        let restored = try LedgerStorage.decodeBackup(LedgerStorage.encodeBackup(removed))
        try expect(restored.recentlyDeleted.first?.subscription.appearance == edited.appearance &&
                   restored.version == LedgerSnapshot.formatVersion, "The cover travels as bytes with the recoverable subscription")
        edited.appearance?.imageData = photo.dropLast(2)
        try rejects { try LedgerValidation.validate(edited) }
        edited.appearance = CardAppearance(preset: "https://example.com/image")
        try rejects { try LedgerValidation.validate(edited) }
        edited.appearance = CardAppearance(preset: "paper-oat", zoom: 20)
        try rejects { try LedgerValidation.validate(edited) }
    }

    private static func inputValidation() throws {
        let us = Locale(identifier: "en_US")
        let de = Locale(identifier: "de_DE")
        let ar = Locale(identifier: "ar_SA")
        let expected = Decimal(1_234) / 100
        try expect(LedgerValidation.parseAmount("12.34", locale: us) == expected, "A decimal point parses in English")
        try expect(LedgerValidation.parseAmount("12,34", locale: de) == expected, "A decimal comma parses in German")
        try expect(LedgerValidation.parseAmount("١٢٫٣٤", locale: ar) == expected, "Localized Unicode digits parse")
        for invalid in ["1x", "NaN", "-1", "1.99999", "1,000", "1e3", "1000000000", "..", ".", ""] {
            try expect(LedgerValidation.parseAmount(invalid, locale: us) == nil, "Invalid amount is rejected: \(invalid)")
        }
        try expect(LedgerValidation.parseManagementURL("https://example.com/account?tab=plans") != nil,
                   "Valid web links are accepted")
        try expect(LedgerValidation.parseManagementURL("javascript:alert(1)") == nil,
                   "Unrelated URL schemes are rejected")
        try expect(LedgerValidation.parseManagementURL("https://billing@other.example") == nil,
                   "Management links with embedded credentials are rejected")
    }

    private static func storageAndExport() throws {
        let utc = calendar("UTC")
        let first = day(2026, 2, 28, in: utc)
        let record = Subscription(name: " \t=1+1", amount: Decimal(1_005) / 100, renewalDate: first,
                                  trialEndDate: first, notes: "第一行\n\"第二行\"", calendar: utc)
        let snapshot = LedgerSnapshot(subscriptions: [record], budgets: ["CNY": 90])
        let backup = try LedgerStorage.encodeBackup(snapshot)
        try expect(try LedgerStorage.decodeBackup(backup) == snapshot, "Backup round trip preserves civil dates and exact amounts")
        var newerCurrencyRecord = record
        newerCurrencyRecord.currencyCode = "XCG"
        let portableSnapshot = LedgerSnapshot(subscriptions: [newerCurrencyRecord], budgets: ["XCG": 20])
        let portableBackup = try LedgerStorage.encodeBackup(portableSnapshot)
        try expect(try LedgerStorage.decodeBackup(portableBackup) == portableSnapshot,
                   "A portable backup retains currency codes absent from older system catalogs")
        try rejects { _ = try LedgerStorage.decodeBackup(Data("{".utf8)) }
        try rejects { _ = try LedgerStorage.encodeBackup(LedgerSnapshot(subscriptions: [record, record])) }
        try rejects { _ = try LedgerStorage.encodeBackup(LedgerSnapshot(budgets: ["CNY": -1])) }

        guard var object = try JSONSerialization.jsonObject(with: backup) as? [String: Any] else {
            throw Failure(message: "Backup did not encode a JSON object")
        }
        object["version"] = LedgerSnapshot.formatVersion + 1
        let newVersion = try JSONSerialization.data(withJSONObject: object)
        try rejects { _ = try LedgerStorage.decodeBackup(newVersion) }

        let csv = String(decoding: LedgerStorage.exportCSV(snapshot), as: UTF8.self)
        try expect(csv.hasPrefix("\u{FEFF}"), "CSV includes a UTF-8 marker for Chinese spreadsheet text")
        try expect(csv.contains("\"' \t=1+1\""), "CSV defuses formula prefixes even after whitespace")
        try expect(csv.contains("\"10.05\""), "CSV amounts use dot decimals independent of device locale")
        try expect(csv.contains("\"第一行\n\"\"第二行\"\"\""), "CSV quotes multiline notes and doubles embedded quotes")
        let combinedFormula = Subscription(name: "＋\u{0301}1", amount: 1)
        let combinedCSV = LedgerStorage.exportCSV(LedgerSnapshot(subscriptions: [combinedFormula]))
        try expect(String(decoding: combinedCSV, as: UTF8.self).contains("\"'＋\u{0301}1\""),
                   "Subscription CSV protects leading formula markers with combining characters")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("ledger.json")
        let store = LedgerStorage(fileURL: file)
        try expect(try store.load() == LedgerSnapshot(), "A fresh installation has an empty ledger")
        try store.save(snapshot)
        try expect(try LedgerStorage.decodeBackup(from: file) == snapshot, "A file-backed backup round trips")
        try rejects { _ = try LedgerStorage.decodeBackup(from: directory) }
        try rejects { try store.save(LedgerSnapshot(budgets: ["CNY": -1])) }
        try expect(try store.load() == snapshot, "An invalid save leaves a previously persisted snapshot intact")
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.truncate(atOffset: 32 * 1_024 * 1_024 + 1)
        do {
            _ = try LedgerStorage.decodeBackup(from: file)
            throw Failure(message: "An oversized backup was accepted")
        } catch {
            try expect(error.localizedDescription.contains("32 MB"), "An oversized backup is rejected before decoding")
        }
        try Data("not JSON".utf8).write(to: file, options: .atomic)
        try rejects { _ = try store.load() }
    }

    private static func importRecoveryLifecycle() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        let file = directory.appendingPathComponent("ledger.json")
        let original = LedgerSnapshot(budgets: ["CNY": 90])
        let payment = LedgerPayment(subscriptionID: UUID(), subscriptionName: "已不存在的订阅", amount: 5, currencyCode: "USD")
        let imported = LedgerSnapshot(budgets: ["USD": 50], payments: [payment])
        let replacement = LedgerSnapshot(budgets: ["EUR": 40])
        let storage = LedgerStorage(fileURL: file)
        func undoFiles() throws -> [String] {
            try manager.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("ledger.json-before-import-") }
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = Data([0xEF, 0xBB, 0xBF]) + Data(#"{"version":1,"subscriptions":[],"budgets":{"CNY":90}}"#.utf8)
        try expect(try LedgerStorage.decodeBackup(legacy) == original, "A UTF-8 BOM does not prevent portable restore")
        try legacy.write(to: file, options: .atomic)
        try expect(try storage.load() == original, "A legacy local ledger opens with a canonical current-format snapshot")

        guard let first = try storage.restoreBackup(imported, replacing: original) else {
            throw Failure(message: "Import did not capture the previous valid ledger")
        }
        let reopened = LedgerStorage(fileURL: file)
        let state = try reopened.loadWithRecovery()
        try expect(state.snapshot == imported && state.recovery?.id == first.id && state.recovery?.snapshot == original,
                   "The previous ledger remains available after reopening")
        let migrationCheckpoints = try reopened.checkpoints().filter { $0.kind == .update }
        guard migrationCheckpoints.count == 1, let migration = migrationCheckpoints.first else {
            throw Failure(message: "The first import of a legacy local ledger retains a single migration checkpoint")
        }
        try expect(try reopened.checkpointSnapshot(migration) == original, "The migration checkpoint preserves the original ledger")
        let history = directory.appendingPathComponent("ledger.json-checkpoints", isDirectory: true)
        let checkpointFiles = try manager.contentsOfDirectory(at: history, includingPropertiesForKeys: nil)
        try expect(checkpointFiles.count == 1 && Data(contentsOf: checkpointFiles[0]) == legacy,
                   "The pre-migration checkpoint preserves the exact original BOM and bytes")
        try rejects { _ = try storage.restoreBackup(replacement, replacing: original) }
        try rejects { try storage.save(LedgerSnapshot(budgets: ["CNY": -1]), discardingRecovery: first.id) }
        try expect(try reopened.loadWithRecovery().recovery?.id == first.id,
                   "A stale import or failed edit preserves the available undo")

        guard let latest = try storage.restoreBackup(replacement, replacing: imported) else {
            throw Failure(message: "A subsequent import did not capture the prior ledger")
        }
        try expect(try undoFiles().count == 1,
                   "A successful import removes the superseded recovery file")
        try expect(try reopened.undoImport(latest.id, replacing: replacement) == imported,
                   "Undo restores the ledger and actual payments immediately before the latest import")
        try expect(try reopened.loadWithRecovery().recovery == nil, "Undo is consumed across restarts")
        try expect(try undoFiles().isEmpty, "Undo removes its temporary recovery file")
        try expect(try reopened.checkpoints().filter { $0.kind == .update } == [migration], "Undo retains the independent migration checkpoint")
        try rejects { _ = try reopened.undoImport(latest.id, replacing: imported) }

        let pending = try storage.restoreBackup(replacement, replacing: imported)
        try storage.save(replacement, discardingRecovery: pending?.id)
        try expect(try reopened.loadWithRecovery().recovery == nil, "Even an unchanged ordinary save expires undo")
        try expect(try undoFiles().isEmpty,
                   "Ordinary saves remove the discarded recovery file")
        try expect(try reopened.checkpoints().filter { $0.kind == .update } == [migration] && reopened.checkpointSnapshot(migration) == original,
                   "Ordinary saves leave the original migration checkpoint intact")

        let corrupt = Data("{ unreadable original".utf8)
        try corrupt.write(to: file, options: .atomic)
        try expect(try storage.restoreBackup(original, replacing: nil) == nil,
                   "A recovery import cannot offer undo into unreadable data")
        let retained = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("ledger.json-unreadable-") }
        try expect(retained.count == 1 && Data(contentsOf: retained[0]) == corrupt,
                   "A recovery import retains the original unreadable bytes")
        try expect(try reopened.load() == original, "The recovered ledger remains usable")
    }

    private static func ordinarySavePreservesExternalLedgerChanges() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        let file = directory.appendingPathComponent("ledger.json")
        let storage = LedgerStorage(fileURL: file)
        let opened = LedgerSnapshot(budgets: ["CNY": 23])
        let external = LedgerSnapshot(budgets: ["EUR": 31])
        let edited = LedgerSnapshot(budgets: ["USD": 19])
        try storage.save(opened)

        let replacement = try LedgerStorage.encodeBackup(external)
        try replacement.write(to: file, options: .atomic)
        try rejects { try storage.save(edited, replacing: opened) }
        try expect(try Data(contentsOf: file) == replacement, "A stale save leaves the newer readable ledger untouched")

        let damaged = Data(#"{"version":5,"subscriptions":{},"budgets":{}}"#.utf8)
        try damaged.write(to: file, options: .atomic)
        try rejects { try storage.save(edited, replacing: opened) }
        try expect(try Data(contentsOf: file) == damaged, "A stale save preserves corrupt bytes for explicit recovery")

        try manager.removeItem(at: file)
        try rejects { try storage.save(edited, replacing: opened) }
        try expect(!manager.fileExists(atPath: file.path), "A stale save cannot recreate an externally removed ledger")

        try storage.save(edited, replacing: LedgerSnapshot())
        try expect(try storage.load() == edited, "A new empty ledger remains writable")
    }

    private static func checkpointRetentionPreservesHealthyFallback() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        let storage = LedgerStorage(fileURL: directory.appendingPathComponent("ledger.json"))
        let original = LedgerSnapshot(budgets: ["CNY": 90])
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try storage.save(original)
        let healthy = try storage.createCheckpoint(retaining: .fifteen, at: start)
        for offset in 1...7 {
            _ = try storage.createCheckpoint(retaining: .fifteen, at: start.addingTimeInterval(Double(offset)))
        }

        let history = directory.appendingPathComponent("ledger.json-checkpoints", isDirectory: true)
        let files = try manager.contentsOfDirectory(at: history, includingPropertiesForKeys: nil)
        for file in files where !file.lastPathComponent.contains(healthy.id.uuidString) {
            var bytes = try Data(contentsOf: file)
            bytes.append(0x0A) // Valid JSON with a mismatched checksum.
            try bytes.write(to: file)
        }

        try rejects { try storage.pruneCheckpoints(retaining: .seven) }
        try expect(try storage.checkpoints().count == 8 && storage.checkpointSnapshot(healthy) == original,
                   "Retention preserves the only verified checkpoint when newer backups fail their checksums")

        let replacement = try storage.createCheckpoint(retaining: .seven, at: start.addingTimeInterval(-1))
        try expect(try storage.checkpoints().count == 7 && storage.checkpointSnapshot(replacement) == original,
                   "A verified new backup permits pruning even when the clock moved backwards")
    }

    private static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private static func day(_ year: Int, _ month: Int, _ day: Int, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw Failure(message: message) }
    }

    private static func rejects(_ operation: () throws -> Void) throws {
        do { try operation() } catch { return }
        throw Failure(message: "Invalid input was accepted")
    }
}
