# Orbidue roadmap

Orbidue 1.17.0 (build 36) targets iPhone with a configured deployment target of iOS 14.0. See the [release handoff](AppStore.md) for device verification and App Store requirements.

## In this version

The new launch animation follows the renewal star into the focused subscription card and briefly lights its date when the date column is visible. Choose **Settings → Replay launch animation** to see it again. Reduce Motion replaces the animation with a short crossfade.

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
- Add payment accounts, category budgets, tags, and filters for historical transactions.
- Explore widgets and Shortcuts for reviewing upcoming renewals.

Orbidue records the dates and prices the user supplies. Apple or the service provider handles real plan changes and cancellations.
