<div align="center">
  <img src="SubLedger/Assets.xcassets/AppIcon.appiconset/Icon-180.png" width="84" height="84" alt="SubLedger icon">
  <h1>SubLedger for iPhone</h1>
  <p><strong>Know what renews next and what you could save.</strong></p>
  <p>An offline subscription tracker with a card stack, a billing calendar and a private savings preview.</p>
  <p><a href="#run-on-iphone">Build the app</a> · <a href="Docs/support.html">User guide</a> · <a href="Docs/privacy.html">Privacy</a> · <a href="Docs/AppStore.md">Release handoff</a></p>
</div>

## Make a renewal decision

- **See what's coming.** Tap a date in Overview to open its calendar entries. Check your monthly forecast against your budget and see how much remains due after linked prepayments.
- **Preview the savings.** In Analytics, select recurring plans and compare the next twelve months in each currency. The preview leaves your ledger and real subscriptions untouched.
- **Act on a reminder.** Choose your preferred local time. Open the relevant subscription directly from its notification or defer the reminder for an hour.
- **Close out a bill.** Start with a due charge in Calendar. Check the prefilled amount, currency and date, then save the payment. SubLedger checks the outstanding balance again before recording it.

## Keep your ledger personal

Choose from seven illustrated category designs, select a theme or use a photo. Reorder, search and archive cards. Motion adapts automatically to the display, up to 120 Hz on supported iPhones. The interface supports light and dark appearances, Dynamic Type, Reduce Motion and 13 languages including Arabic.

No account or server is required. Back up to JSON or a password-protected file, restore a local snapshot, or export your payment history to CSV. Import older v1–v5 ledgers in **Settings → Data and backups → Import backup from file**.

Subscriptions are entered manually or imported from a backup. Apple and each provider handle billing and cancellation. [Manage Apple subscriptions](https://support.apple.com/en-us/118428)

## Run on iPhone

1. Open `SubLedger.xcodeproj` in Xcode and choose the `SubLedger` scheme.
2. Select an iPhone simulator and press **⌘R**. For a physical iPhone, select your development team in Signing & Capabilities.
3. Add a subscription, open **Calendar** and select its renewal date.

The app targets iOS 14.0 and uses iPhone device family 1. See the [release handoff](Docs/AppStore.md) for SDK and hardware verification notes.

## Builds and checks

The [iPhone workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/ios.yml) runs ledger and encrypted backup tests, builds a simulator app, verifies the unsigned release archive and captures simulator screenshots. Download `SubLedger-unsigned-archive` from a successful run for signing and distribution.

Run the core ledger tests locally with Swift.

```sh
swiftc -swift-version 5 SubLedger/LedgerLocalization.swift SubLedger/Models.swift \
  SubLedger/LedgerActions.swift SubLedger/LedgerData.swift tests/CoreTests.swift \
  -o /tmp/subledger-core-tests
/tmp/subledger-core-tests
```

[Roadmap](Docs/Roadmap.md) · [Privacy policy](Docs/privacy.html) · [Support](Docs/support.html)
