# Orbidue roadmap

Orbidue 1.28.0 (build 48) targets iPhone with a minimum deployment target of iOS 14.0. The [user guide](../README.md) explains the workflows. The [release handoff](AppStore.md) covers signing, capabilities and device verification.

## In 1.28

These 18 priorities describe the implementation. Device and service checks remain separate release tasks.

### Reliability and privacy

1. **Receipt recognition.** Extract draft entries from screenshots, images and PDFs on the iPhone. Review each field before saving. Manual entry remains available.
2. **Optional iCloud sync.** Sync through a private CloudKit database, retain offline edits and review conflicts across devices. Combine independent changes when possible.
3. **Reminder coverage.** Show the last scheduled alert and the first alert outside the queue. Request background refresh and refill the queue when the app opens. iOS controls delivery.
4. **App lock.** Authenticate with Face ID, Touch ID or the device passcode. Lock immediately or after a selected delay. Enabling app lock turns off widget sharing.
5. **Recovery.** Review differences and test a restore and undo on a temporary copy. Save one independent iCloud recovery point alongside local backups.
6. **Device performance.** Respect the screen’s refresh ceiling, Low Power Mode and thermal pressure. Measure actual motion and energy use on hardware before release.
7. **Currency controls.** Choose a fixed Overview currency, opt in to daily updates and retain up to 30 earlier exchange tables. Lock a dated quote or bank settlement in the selected currency.
8. **Billing checks.** Exercise recurring dates, trial boundaries, partial payments, price changes, refunds and conversion records through the [test suites](../tests/run_tests.sh).

### Subscription management

9. **Home Screen widgets.** Offer small, medium and large layouts using an opt-in summary of forecasts and upcoming bills through an App Group.
10. **Savings suggestions.** Combine the user’s own usage estimate with remaining charges over the next 12 months. Refresh usage answers after 90 days.
11. **Possible overlaps.** Surface similar services, family coverage, bundles and potential duplicates for review.
12. **Trial review.** Collect trial deadlines and the next balance where available. Suggest a review date up to two days early.
13. **Cancellation follow-up.** Link to Apple or the provider, schedule a check and record the provider’s decision. Changes to the ledger alone cannot cancel service.
14. **Possible price increases.** Compare eligible payments or quotes with the scheduled price and review the annual impact before adding a price change.
15. **Service directory.** Search over 100 local entries by service name or alias. Use the provider’s bill to confirm the price.
16. **Custom billing schedules.** Choose day or month intervals, selected months, up to 96 specific dates or a dated transition to a new standard cycle.
17. **Multiple reminders.** Select up to four distinct reminder days per event and set local times. Keep the default clock where appropriate.
18. **Batch editing.** Select several subscriptions to change archive status, categories, covers, reminders or tracking. Recheck the selection if any chosen subscription has changed.

Version 1.28 writes v7 backups and accepts v1–v7 files. Keep an original export for any device still running an earlier version. App Groups and CloudKit require matching capabilities and provisioning. See [Run on iPhone](../README.md#run-on-iphone) for the project defaults.

## Also available

- **Price schedule.** Set up to 48 dated price changes on a recurring plan. Compare the remaining days of this month and the next eleven months with the base price, before prepayments. Linked payments and refunds stay intact.

- **Monthly statements.** Open a month from Overview or Calendar to review payments and refunds. Open a card’s payment history to see just that subscription across all months.
- **Compare months.** Slide across the chart to compare daily running totals with the same period or the whole previous month. Tap a subscription to review the payments and refunds behind its change.
- **Linked refunds.** Record a full or partial refund against its original payment and check the balance before saving. Older refunds stay independent until you choose a matching payment. Backups preserve these links.
- **Bill review.** Filter **Expected bills** to see which charges need attention. Tap a current bill reminder to see the original charge date, including reminders for a retry or grace period. Use **Log payment** when the remaining amount for a due bill is clear.
- **Transaction search.** Find a service, currency code or payment method and narrow the results to payments or refunds. Tap an entry to correct it.
- **PDF export.** Save or share the matching transactions from your iPhone. Each line keeps the original amount and currency. Payment method labels, notes and subscription IDs stay out of the PDF.
- **Plan comparison.** Edit a recurring plan with a fixed price to compare annual costs across billing cycles. The editor calculates the difference only when the currencies match.
- **First card.** Swipe through 12 animated Orbit covers or choose **Restore from backup** on first launch. Revisit **My subscriptions ▾ → Cover gallery** to add a new card.
- **Calendar.** Swipe between months in either reading direction. Calendar remembers the day you chose across shorter months. Find a reviewed bill by its currency or the subscription’s plan currency.
- **Payments.** Open an eligible card and choose **Log payment**. Review the remaining balance before saving. A partial payment stays linked to its original bill when the month ends or the plan price changes.
- **App Switcher privacy.** Opt in to cover the ledger preview with the Orbidue icon. App lock also protects the preview. Configure reminder privacy separately.
- **Subscription editor.** Choose a service, set a trial length and review up to three upcoming charge dates before saving. A matching name prompts a duplicate check.
- **Spending orbit.** Tap the forecast or the amount still due in Overview to see this month’s bills by category. Compare the plan with last month or review unpaid balances through month-end. Choose a category on the ring or in the list, then open a subscription or a date in Calendar.
- **Living covers.** Tap a compact card to play its cover, then tap the artwork in details to replay it. Each of the 12 Orbit scenes follows the artwork, from light tracing a planet’s rings to sparks falling back into lava. Other built-in covers respond with a brief light effect. Personal photos stay still.
- **Year Orbit.** See what remains due this month and over the next eleven calendar months. Jump to the peak month or choose **Try savings** to see how the totals change if you drop selected recurring plans. The preview leaves your ledger and subscriptions unchanged.
- **Renewal map.** Switch between the next seven days and Year Orbit. Filter the list to trial endings, open a subscription or jump to a day in Calendar.
- **Overview.** Compare the monthly forecast across currencies with your combined budget. The default display currency follows the app language or iPhone region. Planned costs use reference rates and recorded transactions can retain their own settlement values. Original amounts stay intact.
- **Orbit timeline.** Expand a subscription in place, slide along dates to switch cards and tap a date to open Calendar.
- **Cover effects.** Each of the 12 Orbit covers has a distinct dissolve. Preview it in the card editor without saving changes or deleting a card. The default deletion setting follows the cover and respects existing animation preferences.
- **Savings preview.** Compare the unpaid portions of recurring bills over the next 12 months, one currency at a time. See how the selected subscriptions affect this month's projected spending and budget. The preview leaves subscriptions and billing unchanged.
- **Calendar payments.** Start a payment from an eligible bill due today or earlier. Check the linked bill date, currency, and unpaid balance before saving a full or partial payment.
- **Local reminders.** Check the next scheduled alert on each card. Set a local reminder time or send a test notification in Settings. The default is 9 a.m. local time. One-hour snoozes follow the original event.

## Verify before distribution

- Use two signed iPhones with the same iCloud account. Make offline changes, review a conflict and restore an independent recovery point. Also verify account switching and a full iCloud quota.
- Check widget privacy, expiry, and time-zone changes. Test Face ID, Touch ID, passcode fallback and relocking while an editor is open.
- Schedule more alerts than fit in the queue. Check actual delivery, snoozes and queue recovery across daylight saving changes with background refresh both enabled and disabled.
- Measure startup, memory, frame pacing and heat on a small iPhone, an older iOS 14 device and a ProMotion iPhone. Verify large text, right-to-left layouts, VoiceOver and Reduce Motion.
- Exercise recognition with real, consented receipts in different languages. Confirm payment, refund and backup recovery workflows on devices with v1–v7 test ledgers.

## Under consideration

- Improve card gestures, cover materials and transitions into details.
- Refine Overview, the calendar and first-run guidance, including large text and accessibility.
- Explore annual recaps, shared expenses, Siri and Shortcuts, and multiyear comparisons.
- Consider payment accounts, category budgets and transaction tags.
