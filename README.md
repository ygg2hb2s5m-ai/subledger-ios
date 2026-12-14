<div align="center">
  <img src="SubLedger/Assets.xcassets/AppIcon.appiconset/Icon-180.png" width="84" height="84" alt="Duefold icon">
  <h1>Duefold for iPhone</h1>
  <p><strong>Know what renews next and what you could save.</strong></p>
  <p>Track subscriptions offline with the Orbit timeline, a billing calendar and a private savings preview.</p>
  <p><a href="#run-on-iphone">Build the app</a> · <a href="Docs/support.html">User guide</a> · <a href="Docs/privacy.html">Privacy</a> · <a href="Docs/AppStore.md">Release handoff</a></p>
</div>

<p align="center">
  <img src="Docs/images/dark-cards.jpg" width="31%" alt="The Orbit timeline in dark mode with a date next to each subscription">
  <img src="Docs/images/detail.jpg" width="31%" alt="Subscription details showing a refund in progress and the next charge date">
  <img src="Docs/images/covers.jpg" width="31%" alt="Choosing a planet cover with a live preview of the card">
</p>

<p align="center">
  <a href="Docs/images/subscriptions.jpg">Light mode</a> · <a href="Docs/images/orbit-zh.jpg">Chinese</a> · <a href="Docs/images/cards-ar.jpg">Arabic</a> · <a href="Docs/images/overview.jpg">Overview</a> · <a href="Docs/images/calendar.jpg">Calendar</a> · <a href="Docs/images/calendar-payment.jpg">Payments</a> · <a href="Docs/images/analytics.jpg">Analytics</a> · <a href="Docs/images/savings.jpg">Savings</a>
</p>

## Browse the Orbit timeline

Open **Subscriptions** to see upcoming renewals and trial endings. Slide along the dates to switch cards, or tap a date to see that day in **Calendar**. Tap a compact card to expand it in place. Tap the expanded card to review the subscription.

**This month’s forecast** opens Overview with totals by currency.

## Try the 12 Orbit covers

Open a card and choose **More actions → Change card theme**. Pick an Orbit cover and tap **Preview effect** to try its dissolve without saving changes or deleting the card. Try **Comet** for a trailing plume or **Black hole** for a gravity well.

By default, **Cover effects** matches the deletion animation to the cover. To change it, go to **Settings → Cards and animations → Deletion animation**. Updating keeps your existing choice.

## Make a renewal decision

- **See what's coming.** Tap a date in Overview to open its calendar entries. Check your monthly forecast against your budget and see how much remains due after linked prepayments.
- **Preview the savings.** In Analytics, select recurring plans and compare the next twelve months in each currency. See how the unpaid portion would affect this month’s budget. The preview leaves your ledger and real subscriptions untouched.
- **Check your reminders.** See the next alert that iOS has scheduled for each card. Send a private test notification from Settings. Open a subscription from its reminder or snooze that event for an hour.
- **Close out a bill.** Start with a due charge in Calendar. Check the prefilled amount, currency and date, then save the payment. Duefold checks the outstanding balance again before recording it.

## Keep your ledger personal

New installations open to Subscriptions in dark mode. Change the start screen or appearance in **Settings**. You can also use a photo as a card background. Motion adapts to the display, up to 120 Hz on supported iPhones. Duefold supports Dynamic Type, Reduce Motion and 13 languages including Arabic.

No account or server is required. Back up to JSON or a password-protected file, restore a local snapshot, or export your payment history to CSV. Import older v1–v5 ledgers in **Settings → Data and backups → Import backup from file**.

Subscriptions are entered manually or imported from a backup. Apple and each provider handle billing and cancellation. [Manage Apple subscriptions](https://support.apple.com/en-us/118428)

## Run on iPhone

Duefold was previously named SubLedger. The project, scheme and app identifier stay the same so existing iPhone installations keep their ledger and backups.

1. Open `SubLedger.xcodeproj` in Xcode and choose the `SubLedger` scheme.
2. Select an iPhone simulator and press **⌘R**. For a physical iPhone, select your development team in Signing & Capabilities.
3. Add a subscription, open **Calendar** and select its renewal date.

The app targets iOS 14.0 and uses iPhone device family 1. See the [release handoff](Docs/AppStore.md) for SDK and hardware verification notes.

## Builds and checks

The [iPhone workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/ios.yml) runs ledger and encrypted backup tests, builds a simulator app, verifies the unsigned release archive and captures screenshots, including both launch appearances. Automatic runs never record video. Use **Run workflow** and select **Record launch and card deletion videos** for an optional recording of the simulator with sample data. Download `SubLedger-unsigned-archive` from a successful run for signing and distribution.

Run the core ledger tests locally with Swift.

```sh
swiftc -swift-version 5 SubLedger/LedgerLocalization.swift SubLedger/Models.swift \
  SubLedger/LedgerActions.swift SubLedger/LedgerData.swift SubLedger/OrbitDissolve.swift tests/CoreTests.swift \
  -o /tmp/subledger-core-tests
/tmp/subledger-core-tests
```

[Roadmap](Docs/Roadmap.md) · [Privacy policy](Docs/privacy.html) · [Support](Docs/support.html)
