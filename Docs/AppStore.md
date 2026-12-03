# SubLedger App Store handoff

The repository provides source, build validation, and an unsigned iOS and iPadOS archive. The publishing team handles distribution signing, TestFlight, and App Store submission.

## English store listing

| Field | Copy |
| --- | --- |
| Name | SubLedger |
| Platforms | iPhone, iPad, and Mac |
| Subtitle | Renewals, budgets & reminders |
| Category | Finance |
| Keywords | renewal,reminders,expenses,budget,trial,billing,calendar,membership,payment,recurring,ledger |
| Version | 1.10.6 |

Keep App Store, website, and other subscriptions in one ledger. See recorded spending and expected charges by currency. Open a subscription card to check its price, plan, and renewal date.

- Record payments and refunds on the date they happened. View the history in its original currencies, even after deleting a subscription card.
- Add, search, edit, reorder, and archive cards. Archived subscriptions continue to appear in budgets, calendars, and reminders according to their status.
- Track the subscription stage, renewal method, bill status, and service access. The app labels estimates separately from confirmed dates. Pause tracking to stop reminders for an individual subscription.
- Check a bill by its expected charge date. Record failures, retries, skipped charges, or voided bills. Review changes to status, price, and plan in the lifecycle history.
- Start from a service template or an existing record. Set the plan, payment method label, start date, currency, and renewal preferences. Find subscriptions by category or status.
- Browse the renewal calendar by month and filter by currency, expected charges, or trial expirations.
- Set reminders for upcoming renewals and expiring trials.
- Review this month's category spending and remaining budgets by currency. See expected charges over the next 7, 14, 30, or 90 days.
- Open Apple or the provider's subscription settings to make changes to your subscription.
- Export the next 90 days of expected charges and trial expirations to a calendar file or spreadsheet. Review a JSON backup before restoring it. You can undo the restore until you make another ledger change.

SubLedger stores your ledger on your device and works offline.

## App Review notes

> SubLedger is an offline ledger for user-entered subscriptions. The overview shows recorded spending and estimated charges by currency. Open Subscription cards, choose Add subscription, enter a name and price, and select a billing date. From Calendar, choose a date to record a payment or refund. To review the subscription stage, renewal method, access, and bills, open a card and choose View and manage in its lifecycle section. Payment totals come from user-entered transactions. Status and access estimates rely on ledger dates and user entries. Apple or the service provider handles purchases and cancellations. Archive lets you restore archived cards. Settings includes local notification controls, budgets by currency, JSON backup and restore, and a link to Apple subscription management. The native Mac app provides these workflows in an interface designed for desktop windows.

## Build targets and compatibility

| Target | Project deployment target | Devices |
| --- | --- | --- |
| `SubLedger` | iOS and iPadOS 14.0 | iPhone and iPad |
| `SubLedgerMac` | macOS 13.0 | Apple silicon and Intel Macs |

The project deployment target is a build setting. Confirm support on actual iOS and iPadOS 14.0 hardware with the build intended for distribution.

App Store Connect currently requires Xcode 26 or later and the iOS and iPadOS 26 SDK or later for new iOS and iPadOS uploads. Apple's current upload floor is iOS 13. The published deployment support range for Xcode 26 and 27 starts at iOS and iPadOS 15. Apple has announced an iOS and iPadOS 27 SDK minimum and an iOS and iPadOS 15 deployment minimum for new uploads starting in April 2027. [SDK requirements](https://developer.apple.com/news/upcoming-requirements/?id=04282026a) · [Deployment requirements](https://developer.apple.com/news/upcoming-requirements/?id=0992026a) · [Xcode support](https://developer.apple.com/xcode/system-requirements/) · [App Store submission](https://developer.apple.com/app-store/submitting/)

## Repository deliverables

- The iOS and iPadOS workflow builds and uploads the unsigned archive under `SubLedger-unsigned-archive`. It checks the minimum OS and iPhone and iPad device families and runs simulator checks. The archive is for verification and publisher handoff. [iOS and iPadOS workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/ios.yml)
- The Mac workflow checks native builds, architectures, deployment metadata, and launch. It applies a temporary ad hoc signature for the launch test. [Native macOS workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/macos.yml)

To create an unsigned Mac archive for handoff, run this from the repository root on a Mac with Xcode installed.

```sh
xcodebuild archive \
  -project SubLedger.xcodeproj \
  -scheme SubLedgerMac \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$PWD/build/SubLedgerMac.xcarchive" \
  CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64'
```

## Publisher release checklist

1. Use the publishing team's Apple Developer account and registered bundle identifier for both targets. Create the iOS app record in App Store Connect and add the macOS platform to the same record. [Create an app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app) · [Add a platform](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-platforms/)
2. Validate first launch, card creation and editing, reordering, archiving, pausing tracking, access after turning off renewal, bill review, calendar payments and refunds, budgets, and older backup imports on iPhone and iPad. Check that payment history survives card deletion and that iPad layouts work in both orientations and Split View. Xcode 15.4 can be used for development verification on iOS and iPadOS 14 devices. To test the exact 14.0 simulator runtime, use Xcode 14.3.1 on macOS Ventura with the matching runtime installed. [Xcode support](https://developer.apple.com/xcode/system-requirements/)
3. Validate the Mac app on macOS 13 and newer versions, ideally on both Apple silicon and Intel. Check narrow and wide windows, keyboard navigation, notification permissions, calendar entries, and JSON import and export.
4. Build and sign the iOS and macOS release archives using Xcode and the SDKs required for submission. Upload the resulting builds in Organizer, verify minimum OS versions and supported devices after processing, and distribute to internal TestFlight testers. [Upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds) · [View build metadata](https://developer.apple.com/help/app-store-connect/manage-builds/view-builds-and-metadata)
5. Complete the App Privacy details, age rating, export compliance, and review contact information. SubLedger processes ledger data on the device without telemetry. Verify the behavior of the final build before selecting the Data Not Collected privacy label. [App Privacy details](https://developer.apple.com/app-store/app-privacy-details/)
6. Publish `privacy.html`, `support.html`, and `support.css` together on a public HTTPS site. Add the publisher's real support email or contact form to the support page. Enter the public Privacy Policy URL and Support URL in App Store Connect. [Review guidelines](https://developer.apple.com/app-store/review/guidelines/) · [App Store platform fields](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)
7. Capture real app screenshots on iPhone, iPad, and Mac with sample subscriptions. Show the spending overview, subscription cards, lifecycle details, and renewal calendar. Use the required iPhone and 13-inch iPad sizes listed by Apple. Mac screenshots use a 16:10 aspect ratio, such as 2560 × 1600 pixels. [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
8. Select the verified build for each platform and submit it for App Review. Use the release option chosen for that version once review is complete. [Submit for review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/)
