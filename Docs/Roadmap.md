# Orbidue roadmap

Orbidue 1.25.0 (build 45) targets iPhone with a configured deployment target of iOS 14.0. See the [release handoff](AppStore.md) for device verification and App Store requirements.

## In this version

- Record a full or partial refund against its original payment. Check how much remains before saving. Previously recorded refunds stay independent until you choose a matching payment.
- Keep linked refunds with their payments in backups. Orbidue blocks changes that would leave a refund without a valid payment or exceed the amount paid.
- Filter **Expected bills** to see which charges need review. Use **Log payment** when the remaining amount for a due bill is clear.
- Open a current bill reminder to review the original charge date. This also works for retry and grace period reminders tied to a specific bill.

## Also available

- **Monthly statements.** Open a month from Overview or Calendar to review payments and refunds and compare net spending with the previous month. Open a card’s payment history to see just that subscription across all months.
- **Transaction search.** Find a service, currency code or payment method and narrow the results to payments or refunds. Tap an entry to correct it.
- **PDF export.** Save or share the matching transactions from your iPhone. Each line keeps the original amount and currency. Payment method labels, notes and subscription IDs stay out of the PDF.
- **Plan comparison.** Preview the annualized cost as you change an active recurring plan’s price or cycle. The editor calculates the difference only when the currencies match.
- **First card.** Swipe through 12 animated Orbit covers or choose **Restore from backup** on first launch. Revisit **My subscriptions ▾ → Cover gallery** to add a new card.
- **Calendar.** Swipe between months in either reading direction. Calendar remembers the day you chose across shorter months. Find a reviewed bill by its currency or the subscription’s plan currency.
- **Payments.** Open an eligible card and choose **Log payment**. Review the remaining balance before saving. A partial payment stays linked to its original bill when the month ends or the plan price changes.
- **App Switcher privacy.** Opt in to cover the ledger preview with the Orbidue icon. The app stays unlocked and reminder details remain a separate preference.
- **Subscription editor.** Choose a service, set a trial length and review up to three upcoming charge dates before saving. A matching name prompts a duplicate check.
- **Spending orbit.** Tap the forecast or the amount still due in Overview to see this month’s bills by category. Compare the plan with last month or review unpaid balances through month-end. Choose a category on the ring or in the list, then open a subscription or a date in Calendar.
- **Living covers.** Tap a compact card to play its cover, then tap the artwork in details to replay it. Each of the 12 Orbit scenes follows the artwork, from light tracing a planet’s rings to sparks falling back into lava. Other built-in covers respond with a brief light effect. Personal photos stay still.
- **Year Orbit.** See what remains due this month and over the next eleven calendar months. Jump to the peak month or choose **Try savings** to see how the totals change if you drop selected recurring plans. The preview leaves your ledger and subscriptions unchanged.
- **Renewal map.** Switch between the next seven days and Year Orbit. Filter the list to trial endings, open a subscription or jump to a day in Calendar.
- **Overview.** Compare the monthly forecast across currencies with your combined budget. The display currency follows the app language or iPhone region. The same offline rates apply to past and future months. You can refresh rates on demand. Original billing amounts stay intact.
- **Orbit timeline.** Expand a subscription in place, slide along dates to switch cards and tap a date to open Calendar.
- **Cover effects.** Each of the 12 Orbit covers has a distinct dissolve. Preview it in the card editor without saving changes or deleting a card. The default deletion setting follows the cover and respects existing animation preferences.
- **Savings preview.** Compare the unpaid portions of recurring bills over the next 12 months, one currency at a time. See how the selected subscriptions affect this month's projected spending and budget. The preview leaves subscriptions and billing unchanged.
- **Calendar payments.** Start a payment from an eligible bill due today or earlier. Check the linked bill date, currency, and unpaid balance before saving a full or partial payment.
- **Local reminders.** Check the next scheduled alert on each card. Set a local reminder time or send a test notification in Settings. The default is 9 a.m. local time. One-hour snoozes follow the original event.

## Next priorities

- Improve compact layouts, VoiceOver navigation, large text, right-to-left reading order, and reduced-motion transitions.
- Test the complete payment flow across currencies, trial periods, prepayments, refunds, and month-end renewals.
- Check notification delivery across time-zone and daylight saving changes. Verify backup recovery and imports from ledger formats v1 through v5.

## Under consideration

- Support promotional prices, scheduled plan changes, custom billing cycles, and separate subscription periods.
- Add payment accounts, category budgets and transaction tags.
- Explore widgets and Shortcuts for reviewing upcoming renewals.

Orbidue records the dates and prices the user supplies. Apple or the service provider handles real plan changes and cancellations.
