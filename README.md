<div align="center">
  <img src="SubLedger/Assets.xcassets/AppIcon.appiconset/Icon-180.png" width="88" height="88" alt="SubLedger app icon">
  <h1>SubLedger</h1>
  <p><strong>An offline subscription tracker for iPhone, iPad, and Mac.</strong></p>
  <p>See when subscriptions renew, record what you paid, and plan for upcoming charges.</p>
  <p><a href="#run-from-source">Run from source</a> · <a href="Docs/support.html">User guide</a> · <a href="Docs/AppStore.md">Release handoff</a></p>
</div>

## What you can do

- **Organize subscriptions.** Stack, search, reorder, and archive cards for subscriptions from the App Store, websites, and other providers. Give each card its own artwork and open it to see payment history, renewal details, and service access. Animation adapts to the display automatically, up to 120 Hz on supported devices.
- **Plan renewals and track payments.** Browse upcoming charges and trial expirations in the calendar. Pick a date to record a payment or refund, then reconcile it with an expected bill. Payment history stays available after you delete a subscription.
- **Understand your spending.** Compare recorded spending, projected charges, and recurring costs in each original currency. Set per-currency budgets and get local notifications before renewals and trial expirations.
- **Keep your ledger on your device.** Back up to JSON or a password-protected file and restore from local snapshots. Export payment history as CSV and upcoming events as CSV or iCalendar.
- **Set up each device your way.** Choose light or dark mode, adjust card density, and switch among 13 languages, including right-to-left Arabic. The native Mac app uses a sidebar and a detail inspector in wider windows.

You enter subscriptions manually or import them from a ledger backup. Apple and each service provider handle billing, plan changes, and cancellations. SubLedger links to their management pages. [Manage Apple subscriptions](https://support.apple.com/en-us/118428)

<p align="center">
  <img src="Docs/images/calendar-payment.jpg" width="250" alt="The SubLedger payment form on iPhone, opened from the calendar with a transaction date already selected">
</p>

## Run from source

Open `SubLedger.xcodeproj` in Xcode, select a scheme and destination, then press **⌘R**.

| Device | Configured minimum OS | Xcode scheme | Run destination |
| --- | --- | --- | --- |
| iPhone | iOS 14.0 | `SubLedger` | iPhone Simulator |
| iPad | iPadOS 14.0 | `SubLedger` | iPad Simulator |
| Mac | macOS 13.0 | `SubLedgerMac` | My Mac (Apple silicon or Intel) |

These versions are the deployment targets configured in the project. See the release guide for the supported Xcode toolchains and older-device validation. [Release handoff](Docs/AppStore.md)

## Builds and checks

- **iOS and iPadOS.** GitHub Actions builds the simulator app, runs launch checks on both device types, and publishes the unsigned `SubLedger-unsigned-archive` artifact for release handoff. The release team handles signing and distribution. [iOS and iPadOS workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/ios.yml)
- **macOS.** GitHub Actions builds the native app for Apple silicon and Intel, checks its deployment target, and runs a launch check. [macOS workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/macos.yml)

Run the core ledger tests locally with Swift.

```sh
swiftc -swift-version 5 SubLedger/LedgerLocalization.swift SubLedger/Models.swift \
  SubLedger/LedgerActions.swift SubLedger/LedgerData.swift tests/CoreTests.swift \
  -o /tmp/subledger-core-tests
/tmp/subledger-core-tests
```

## Move an existing ledger

SubLedger imports ledger formats v1 through v5 and exports v5. To move an existing Windows 1.10.6 ledger, export its JSON backup and open **Settings → Data and backups → Import backup from file** on your iPhone, iPad, or Mac.

## Project resources

[User guide](Docs/support.html) · [Privacy policy](Docs/privacy.html) · [Roadmap](Docs/Roadmap.md) · [Release handoff](Docs/AppStore.md)
