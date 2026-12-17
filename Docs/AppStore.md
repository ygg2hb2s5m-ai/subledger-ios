# Orbidue App Store handoff

Orbidue 1.30.1 (build 51) targets iPhone. The project sets the minimum OS to iOS 14.0. The publishing team handles distribution signing, TestFlight, and App Store submission.

## English store listing

| Field | Copy |
| --- | --- |
| Name | Orbidue |
| Platform | iPhone |
| Subtitle | Renewals, budgets & reminders |
| Category | Finance |
| Keywords | renewal,reminders,expenses,budget,trial,billing,calendar,membership,payment,recurring,ledger |
| Version | 1.30.1 |

See which subscriptions renew next, how much you still owe and what you could save by changing a plan. Start with one card, a service from the directory or a receipt you select. Orbidue reads images and PDF bills on your iPhone and lets you check the details before saving.

- **Review renewals.** Check trials, possible price increases and overlapping plans together. Record how often you use a service and compare potential savings over 12 months.
- **Follow up on a cancellation.** Find the provider’s management page and set a date to verify that billing stopped.
- **Handle unusual schedules.** Enter a day or month interval, pick specific dates or switch to a different billing cycle later. Schedule a discount and the price that follows it.
- **See what’s due.** Explore the next seven days, find your peak month and see how your forecast compares with your budget. Choose your main currency independently of your language. Each charge keeps its original currency.
- **Keep the amount you actually paid.** Enter the converted amount from your statement or save a dated estimate. Link prepayments and refunds to the right bills, compare months and export a PDF statement.
- **Split shared subscriptions.** Divide a bill evenly or give each person a different share. Record the amounts you receive and see who still owes you money.
- **Compare your options.** Look back at a year of payments, refunds and discounts. Try changing several plans together and compare projected costs over one, three and five years.
- **Use Siri and Shortcuts.** On iOS 16 or later, ask about upcoming charges or this month’s spending. Start a subscription or payment draft and review it in Orbidue before saving. On earlier systems, add a shortcut to open the corresponding screen.
- **Make reminders yours.** Pick up to four alert days and customize the time for each. Check upcoming renewals on a Home Screen widget if you choose to share a summary.
- **Organize your cards.** Choose an animated cover, search the deck or update several cards together. Explore 13 languages and light and dark appearances.
- **Protect your records.** Lock the app with iPhone authentication. Keep a local ledger, export a password-protected backup or enable iCloud sync. Preview a backup and test restoring it before replacing anything.

Orbidue works offline for local tracking. You select the receipts or enter your subscription details. Apple and your service providers handle billing, changes and cancellations.

## What's new in 1.30.1

- See every quick-fill suggestion without scrolling sideways. Card prices keep their contrast as the card opens.
- Choose a language, a currency for totals and a default currency for new subscriptions separately.
- See the original price and an optional conversion on each foreign-currency card. Check trial end dates separately from scheduled charges.
- See refunds reflected in expected net spending across Overview and Calendar. You can still review the original plan.
- Compare all currencies together in Analytics or filter by the original currency.
- Read card details and family split controls more easily.

## App Review notes

No Orbidue account or purchase is required. Optional iCloud features use the Apple Account signed in on the test device. Use sample data throughout. Choose **Settings → Replay launch animation** to review the opening sequence. Test with Reduce Motion on and off.

### Import and review

1. In **Subscriptions**, open the add menu and choose **Scan or find a service**. Find a service in the directory, verify the billing link and enter a sample price. Cancel before saving and confirm the card count stays the same.
2. Select a clear screenshot with a service name, currency, price, renewal date and cycle. Check the proposed values, correct one and save a single card. Try a second image with an ambiguous currency or missing date. Check all proposed fields before saving, including the default cycle and date. The system picker grants access to selected items only.
3. Repeat with a PDF invoice, a scanned image in a PDF, a locked PDF, a file over 20 MB and a PDF longer than eight pages. Check errors and cancellation without creating records. Test on an older phone with airplane mode enabled and a locally available file.
4. From **My subscriptions ▾ → Subscription review**, open **Trials**. Check the first unpaid amount and suggested review day against a sample trial, including a prepayment. Confirm the deadline with the provider. Mark an active service as rarely used, revisit the review and check the savings estimate. Use two similarly named plans and a possible bundle overlap. Verify that neither is removed automatically.
5. On a $10 monthly plan without future price changes, record a single $12 payment against today’s bill. Review the potential increase, verify the impact and discard the proposed price change. Repeat with installments, a linked refund and a different currency. Check that those transactions do not generate the same proposal.
6. Check Apple and direct-provider cancellation guidance. Save a follow-up date, then choose to keep the plan. In a separate test, record a confirmed end date. These actions update the ledger. No test requires canceling an actual subscription.

### Flexible schedules and batch edits

- In **Custom schedule**, compare a 28-day cycle with a monthly plan starting January 31. Check leap day, March 31, selected months, a nonrepeating date list and a switch to annual billing. Check overlapping trial and pause periods, price changes on the switch date and the next three dates. Compare Calendar, Year Orbit and alerts.
- Choose **My subscriptions ▾ → Edit multiple**. Filter by name, select visible cards and check the selection count before applying. Try category, cover, archive, reminders and tracking changes on test cards. Confirm the warning when replacing a personal photo or custom reminder times. Cancel a batch and verify nothing changed. Tracking pauses affect alerts while charges remain in projections.

### First launch and subscription editor

On a fresh ledger, try **Scan a screenshot**, **Quick add** and **Restore from backup** separately. Cancel each path before saving and verify that the ledger is empty. Swipe through the Orbit covers, choose **Quick add**, pick a service, enter a price and check the currency, cycle and first date. Save and check the cover on the new card. Time how long new users need to add one card. Treat 30 seconds as a usability goal.

Open the full subscription editor. Set **Billing cycle** to **Yearly**, choose a service and check that the cycle stays yearly. Enter a price and set a 14-day trial. Check that the first charge falls on the trial end date and the next two charges are a year apart. Save the card.

Choose **My subscriptions ▾ → Cover gallery**, start a second card with the same name and check the duplicate warning. Discard the draft.

Edit an active recurring plan priced at $10 a month. Enter $96 and switch to yearly billing. Check the annualized costs of $120 and $96 and the $24 decrease. Change the new currency to EUR and check that the editor no longer shows a difference between the two currencies. Discard the draft.

### Scheduled prices

1. Create a monthly USD subscription with its first charge today, no trial and a $12 base price. Open **Price schedule**. With 12 charges in the preview, check the $144 total.
2. Tap **Add price change**. Set the effective date to the second charge, enter $7 and tap **Done**. Add a return to $12 on the fifth charge. Verify three discounted charges, a $129 total and a $15 reduction. Check that two changes cannot use the same date.
3. Return to the editor and tap **Save**. Check the next renewal in card details, the second and fifth charges in Calendar and the affected months in Year Orbit. Edit a change, then discard the subscription draft and confirm the saved prices remain.
4. Record $5 against today’s $12 bill. Add a price change to $14 effective today and save. Check that the original bill still shows $7 due and the statement still shows the $5 payment. The price preview shows plan amounts before prepayments.
5. Repeat with Simplified Chinese and Arabic. Check the order of dates, currency symbols and signed differences at large text sizes, with VoiceOver and Reduce Motion. Confirm the Arabic layout mirrors the controls and preserves which amounts belong to each date.

### Backup, sync and recovery

1. Import sample ledgers in formats v1 through v8. Exports use **v8**. Preserve the original files for older builds. Add two scheduled prices, a custom cycle, reminder times, linked refunds, a saved settlement, a family split with a partial reimbursement and a follow-up. Export both JSON and password-protected v8 backups. Verify that the split, payment history and member balances survive both round trips. Verify the base price and the scheduled changes in the subscription CSV.
2. Open both backups in turn from **Settings → Data and backups**. Compare the local and incoming record counts, changed cards and order. Choose **Test restore** to load, replace and undo in a temporary directory. Verify the live ledger remains unchanged. Try an incorrect password, a damaged file, an unsupported version and insufficient storage. Confirm a valid replacement, then undo before another edit. File restore and undo turn off automatic cloud sync.
3. Use two signed iPhones with the same test iCloud account and the same CloudKit environment. In **Data and backups → iCloud & recovery**, enable sync with a sample ledger on one phone and an empty ledger on the other. Reopen the app and compare records. Make an offline edit, reconnect and check convergence. Exercise account changes, missing entitlements, a full quota and loss of network connectivity.
4. Make independent edits offline on both phones from a common synced copy. After reconnecting, review the conflict before choosing a version or combining independent changes. Repeat with competing changes to the same subscription and verify that combining is unavailable. Change the server copy after previewing and confirm that a stale decision cannot overwrite it. Try a missing server record after a successful sync.
5. Save a separate iCloud recovery point, edit a card and sync. Check that **Review recovery point** still shows the prior version and **Review synced ledger** shows the current one. Test and restore the separate point. Confirm automatic sync is off and the synchronized copy is intact. Verify that disabling sync alone leaves iCloud data in place.

### Overview, Calendar and privacy

On a quiet month, check the three main Overview numbers and expand **Cost breakdown** to see comparisons, budget controls, rates when available and the six-month trend when transactions exist. Add a failed charge and an upcoming renewal. Check that the urgent item opens **Tasks**, the renewal opens the correct calendar day and an action you snooze leaves the urgent list.

In **Calendar**, switch between **Month view** and **Timeline**. Check the symbols and counts on a day with more than one charge. Record a partial payment, then the balance. Verify the indicator on the bill date changes from partial to paid. Repeat with an advance payment in a different month and a separate unlinked payment. Only linked payments count toward the bill. Tap the date in Timeline to return to that day. Check that both views preserve filters. With all filters clear, compare the converted forecast and combined budget with Overview. Test a missing exchange rate and an over-budget month.

Open the saved card and tap **View calendar** under **Billing and reminders**. Compare the selected day with the card. Select January 31, advance through February and check that March 31 is selected. Repeat in Arabic with the swipe direction reversed. For a USD plan with a bill reviewed in EUR, check that either filter finds the charge. Open **Expected bills** and choose **Back to calendar** to check that the day and filter are unchanged.

Turn on **Settings → Ledger → Hide ledger in the App Switcher**. With a card open, switch apps and inspect Orbidue’s preview for the icon. Repeat with a payment draft open. Return to the app and check that the draft is intact. With app lock disabled, this switch protects only the preview. Notification privacy remains a separate choice.

### Independent language and currency settings

1. Open **Settings → App language**. Choose Simplified Chinese. Under **Currencies & exchange rates**, set **Main currency** to CNY and **Default for new subscriptions** to USD. Create a USD subscription and a EUR subscription due today. Confirm the new entry starts in USD and changing the second draft leaves the first card untouched.
2. Verify that both cards show their original prices and approximate CNY conversions. Turn **Show conversions on cards** off and back on. Check that the original prices and the combined total stay unchanged.
3. Switch to English, then Traditional Chinese. Confirm both currency choices persist. Set the main currency to TWD and check for NT$ in Overview, the Renewal map, Year in review and Future spending with suitable sample data. In Analytics compare the converted total with the separate original-currency filters. Verify that a new draft still starts in USD. Choose **Use main currency** and check that the next draft starts in TWD.
4. Verify that the main currency, new subscription and budget pickers offer the same currencies. Check the distinct symbols for TWD, HKD, CAD, AUD and USD. Set a trial end date before the first charge and verify the dates on the card. Open details and scroll through the bottom actions. Check for obscured text in both appearances.

### Spending orbit and payments

In **Overview**, tap **Expected net spending this month**. Check the **Planned** total and comparison with last month in **Spending orbit**. Select a category on the ring, slide to the other category, then try the list. Tap the center to restore all bills. Tap a bill to open its subscription or its date to open **Calendar**.

Choose **Subscriptions → Next 7 days**. Check that both bills appear with their original currencies. Tap one subscription to open its card. Under **Billing and reminders**, choose **Log payment**. Check the linked date and currency, then save a partial payment. Reopen **Log payment** to check the balance and cancel. All transactions are manual ledger entries.

Tap **Overview → Still due this month**. Verify that **Remaining** matches Overview after the partial payment and **Planned** still includes the full bill. Edit the payment in **Payment history**, change the amount and tap **Cancel**. Choose **Discard changes** and check that the original amount remains. Log the rest against the same bill in Calendar. It should disappear from Remaining and stay in Planned. Trial endings should appear in neither mode.

Conversion works offline. Manual rate updates and optional daily updates when active download the full USD table over HTTPS from jsDelivr. The request omits ledger data and the selected currency. If the update fails, the existing rates remain available. If a required rate is missing, check that the affected total and ring proportions are unavailable and each bill retains its original amount.

Compare a transaction using **Bank amount**, one using **Lock quote** and one using **No lock** after a rate update. A saved settlement applies to its target currency. Check the original amounts and statement totals after switching back. For an older payment, review the dated quotes and the warning when no earlier table exists. The rate history holds up to 30 earlier tables on this phone.

### Bills to review and linked refunds

Use an isolated USD ledger with a $10.99 charge paid today and $20 still due this month. Log a $5 refund today. Check for $5.99 net paid and $25.99 expected net spending in Overview. Compare the net total with Calendar and Analytics with all currencies selected. Confirm the original plan stays at $30.99. Repeat with a foreign main currency and verify the displayed net paid and remaining amounts add up to the displayed total. Check that editing and deleting the refund update all three views.

Using sample data, open **Calendar → Expected bills**, choose **Upcoming** and tap **Bills to review**. Find an unconfirmed $12 bill due today. Tap **Log payment**, enter $5 and save. Reopen the draft to check the $7 balance. Record the remaining $7. The bill should leave the filtered list and remain in the full list.

Create a $120 yearly subscription with a charge due 60 days ago. Link a $50 payment to that bill and keep the default 30-day lookback for unconfirmed bills. Open **Tasks** from the bell in Overview and check that the bill still appears. Record the remaining $70 against the same date and check that the task clears.

For another subscription, record a $12 payment last month. Open it in **Payment history** and tap **Log refund**. Enter $3 with today's date. Check the $9 remaining balance and save. Try to log another $10 against the same payment. Verify that Orbidue blocks the excess and protects the original payment from deletion. Discard the draft.

From Calendar, record a separate $2 refund today for that service in the same currency. Leave **Choose original payment** set to **Don’t link**. Check that the original payment still has $9 left. Edit the $2 refund, select the original payment and save. Confirm the balance falls to $7 without duplicating either refund. Export and restore a test backup, then check that the links and balance survive. These actions never contact the provider.

### Monthly statements and PDF export

In **Overview**, tap **Net paid this month**. Search for the service above and confirm that both refunds appear this month and the $12 payment appears last month. Verify that this month’s net spending for the service is −$5 if it has no other transactions and Overview uses USD. Give both refunds the same payment method label.

Keep the service search active and choose **Compare months**. Choose **Same period** and check that the previous month’s cutoff is the same day number as today or its last day, whichever comes first. Select **All of last month**. With just those three entries, confirm that net spending changed by −$17, from $12 to −$5. Tap the subscription to verify the dates and original amounts. Tap a refund to open the editor, then cancel. Return to the statement and filter for refunds. Compare again and check that the overall difference disappears when the previous period has no matching entries.

Open a completed month with entries in both periods and check that the chart starts with two full months. Choose **Same period** and slide to an earlier day. Verify that later transactions drop out of the breakdown. Check **Show last day**, VoiceOver date adjustment and Arabic layout. Return to the statement and verify that its month, filters and PDF entries are unchanged.

In **Overview → Cost breakdown**, choose an earlier month in the six-month trend. Check that **Calendar → Payment history** opens the month selected in Calendar. Open a card and tap **View all** under **Payment history** to see only that subscription across all months.

Tap the Share icon (**Export PDF**) and save a copy to Files. Check that the single-subscription PDF says **Showing matching transactions only** even without additional filters. Search for the payment method label, filter for refunds and edit a refund amount. Confirm the totals update and the search and filter stay in place.

Export again and check that only matching refunds appear with their original amounts and currencies. The PDF should omit the payment method label, search text, notes and subscription IDs. Cancel another export and check that the ledger stays unchanged.

For a month with foreign currency transactions, check that Orbidue rounds the converted payment and refund totals independently. If payments minus refunds differ from the rounded net amount, verify that the monthly statement and PDF show the same **FX rounding adjustment**.

### Renewal map and savings

Return via **Overview → Renewal map** and check the reduced seven-day balance.

Switch to **12 months** in the map. Check that the first month includes only balances due from today onward. Tap **Peak month** and review the bills. Select a recurring plan in **Try savings** and check the revised totals. Close the map, then open **Analytics → Year Orbit** to verify the original totals and recorded payments are intact.

Open **Analytics → Savings preview** to check the separate estimate by currency. It covers a full 12 months from today. Year Orbit ends on the last day of the eleventh month after the current one.

### Year in review and future spending

- In **Analytics → Year in review**, compare the selected calendar year with the statements for that year. Check the largest net expense, category totals, price changes, refunds in a later year, a month without entries and a month with a real zero balance. Verify that an unavailable exchange rate does not produce an incomplete ranking.
- For a $12 plan with a $7 scheduled promotional bill, link a full $7 payment. Check for $5 in **Savings on paid bills** for the bill year. Try a partial payment and a linked refund separately. Neither qualifies for that discount. The comparison uses the current base price and can change if the plan is edited.
- In **Analytics → Future spending**, preview cancellation, a downgrade, a price increase and an annual switch across four eligible plans. Compare the one-, three- and five-year projections in the same currency. Check that a scheduled price change, a prepayment and a reviewed bill affect the available scenarios. Cancellation assumes all outstanding renewals can be removed, including balances. Estimates use current rates and omit cancellation fees and hypothetical refunds. Dismiss the simulator and verify the original schedules and payments remain intact.

### Family split

Open a $10 subscription and choose **Family split → Members and shares**. Add two fictional members at one unit each and give yourself one unit. Confirm that the amounts total exactly $10 after rounding. Change to two units for yourself and one for each member before saving a new bill. Check the $5 personal share. Record a $1 reimbursement from one member and $2.50 from the other. The owner now bears $6.50, with $1.50 outstanding. Check that **Overview** still projects the full $10 merchant charge. Edit the default shares and verify that previously saved splits keep their own members, amounts and reimbursements.

Members and repayments are entered manually. Orbidue assumes the ledger owner pays the provider. It does not invite contacts, send funds, collect payments or change Apple Family Sharing.

### Siri and Shortcuts

1. On a signed iPhone with iOS 16 or later, open **Settings → Siri & Shortcuts**. Verify discovery of all four actions in Shortcuts and invoke each with Siri in a supported system language. Compare **Upcoming charges** with the next seven days in Renewal map and **Monthly spending** with Overview. Check an empty month, multiple currencies, no upcoming charges and a missing rate. Siri availability, recognition and playback depend on the device, OS, language and user settings.
2. Test **Add a subscription** and **Log a payment** with and without an amount. Review the service, currency, price and dates in the app. Check a unique match, duplicate names and a name absent from the ledger. Cancel the draft, then repeat and save once. Confirm that each saved action creates exactly one record.
3. Enable app lock. A read shortcut must reveal no totals, names or dates. Try a draft shortcut during a cold launch, while locked and with an existing editor open. Verify that it waits until the app is active, unlocked and ready. Cancel authentication and inspect the App Switcher preview.
4. On iOS 14 and 15, use **Settings → Siri & Shortcuts** to register each legacy `INShortcut`. Confirm that the saved phrase opens Renewal map, Overview, Quick add or the payment editor. These legacy actions open screens only. Test canceling the system sheet and deleting a registered shortcut.

### Covers and reminders

Open a card and choose **More actions → Change card theme**. Select **Rings** twice to replay the glint, then save with **Done**. In **Subscriptions**, switch between the cards. Check that only the focused card plays, its labels stay legible and swiping across the artwork in details still changes cards. Tap the detail artwork to replay. **Preview effect** previews the separate deletion effect.

Exercise all 12 covers on a signed iPhone. Check the entrance, focused movement, idle state, transitions and right-to-left dissolution. Reverse a flick while the next card is still moving. Check that your next touch takes over, all four corners stay rounded and the expanding detail uses the selected cover’s colors. Try a quick dismissal while the amount, date and actions appear. Repeat after changing the card order.

Check that a personal photo stays still. Repeat the cover test with **Settings → Cards and animations → Animated background** off, then with it on and iOS Reduce Motion enabled. The artwork should stay still in both cases. Also check Low Power Mode with **Reduce motion in Low Power Mode** enabled.

For reminders, choose a future charge and set **Due date reminder** while editing the subscription. Allow notifications and set **Settings → Renewal reminders → Reminder time**. Open the subscription card and check **Next reminder**. In Settings, tap **Send test notification** for a generic local alert in about five seconds. Check notification permissions and Focus if the alert is quiet.

On a physical iPhone, tap a current charge reminder and check **Selected bill** in **Subscription settings**. For an unpaid bill due today, use **Log payment** to check the balance. Cancel without saving. For a bill retry or grace period alert, verify that the selected date is the original due date. A trial reminder should open the subscription without selecting a bill. Repeat while editing a draft and check that opening the reminder preserves your edits until you save or cancel.

Edit a subscription with four reminders, seven days, three days, one day and the billing day. Give one alert a custom time. Repeat across daylight saving transitions and after changing time zones. Create more than 60 candidate alerts. In Settings, check the last scheduled alert and the first event waiting for capacity. Test a snooze and a generic notification with the queue full. Orbidue reserves space for these actions. Test with Background App Refresh disabled, then launch the app and check that it replenishes alerts. iOS decides when background refresh runs and when alerts appear.

### App lock and widgets

1. On separate Face ID and Touch ID iPhones, open **Settings → Privacy & widgets**. Enable app lock, test passcode fallback, cancel authentication and verify that the ledger stays hidden. Exercise **Lock now**, immediate lock and the timed grace periods with a modal editor open. Test cold launch, app switching and tapping a reminder while locked. Confirm that lock changes require authentication. Check notification privacy independently.
2. On a signed build with the shared App Group, disable app lock and opt in to **Show names, dates and amounts on widgets**. Add small, medium and large Orbidue widgets. Check names, dates, amounts, forecast and budget where applicable. Record a payment, cross a month boundary, change time zone, reopen the app and compare the refreshed summary. Test missing rates, empty data and stale data.
3. Turn off sharing and check that the shared summary is erased. Enable sharing again, then enable app lock. Check the shared file is removed and WidgetKit is asked to reload. Verify the rendered widget after iOS refreshes its cached timeline. Check that the widget has no access to the full ledger.

## Signing and capability setup

The repository builds unsigned artifacts for inspection. The publisher must produce a fresh signed archive with matching profiles and verify its entitlements before TestFlight.

| Setting or capability | Publisher action |
| --- | --- |
| App identifier | Set the project-level `ORBIT_APP_IDENTIFIER` to the registered app ID in both configurations. Keep the existing identifier for an update. |
| Widget identifier | Register `$(ORBIT_APP_IDENTIFIER).widget` for the same team. Confirm `PlugIns/OrbitWidget.appex` is embedded, signed and uses the same release and build numbers. |
| App Groups | Register the group named by `ORBIT_GROUP`. The archive checks expect `group.$(ORBIT_APP_IDENTIFIER)`. Assign this group to the app and widget. Verify that both `OrbitGroup` plist entries and both signed `com.apple.security.application-groups` values resolve to it. |
| iCloud and CloudKit | Enable CloudKit on the app ID and attach `iCloud.$(ORBIT_APP_IDENTIFIER)`. The widget reads only the App Group summary. Keep its profile free of CloudKit access. |
| Background Modes | Enable background fetch for the app. Match the permitted BG task identifier `$(PRODUCT_BUNDLE_IDENTIFIER).reminders` to the registered task. Local alerts and foreground iCloud sync require no push service. |

In CloudKit Console, create the **OrbidueLedger** record type in development with fields **payload** (Asset) and **sha256** (String). Use the private database’s default zone. The app reads known record IDs `billing-ledger-v1` and `billing-recovery-v1` directly. These are stable storage names independent of the v8 ledger format. Test creation, updates, competing writes and restores, then deploy the schema to production. TestFlight uses production CloudKit. Verify using a separate test account before release. [CloudKit schema deployment](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema)

Before distribution, inspect the app's generated App Intents metadata and localized shortcut phrases. Verify that the legacy `NSUserActivityTypes` entries still match the activities handled by the app after configuring the publisher’s bundle ID. Install the signed product to validate discovery and routing. An unsigned archive or a screenshot of the guide alone cannot verify Siri integration.

### Privacy and purpose strings

- Confirm the localized `NSFaceIDUsageDescription` prompt on a physical iPhone in all supported languages. Authentication uses LocalAuthentication and the system passcode fallback. The app receives the authentication result.
- Verify that photo selection and Files imports use the system pickers, recognition runs locally, and the original invoice or screenshot is not added to a cloud record. A personal cover photo saved in a card does travel with the ledger. This build does not need broad photo library access, camera access or direct Calendar access to export a file.
- Use nicknames for test family members. Saved names, shares and recorded reimbursements are ledger data and travel with full backups, recovery points and optional iCloud sync. Verify that the widget summary omits this private detail. Family entry requires no Contacts access.
- Siri and Shortcuts are system services. On supported systems, read actions can return names, dates and amounts to Siri or a shortcut the user runs. Review Apple’s applicable privacy information and explain that recipients of shortcut outputs can see those values. App lock suppresses read results. Legacy activity registration contains the action route and display strings only. Test with sample data and review the publisher's disclosures before release.
- Review the app and extension privacy reports from the signed archive, including required-reason APIs, optional CloudKit storage, user-selected exports, shared widget data and the IP address visible to jsDelivr on rate updates. Compare the live privacy policy and App Store Connect disclosures with the distributed build. Never describe a CloudKit copy as a password-encrypted export.
- During review, check a generic notification with sensitive details hidden, launch into a locked ledger, inspect App Switcher previews and remove widget sharing. Use fictional financial data in all review screenshots.

## Build and device compatibility

The [iPhone workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/ios.yml) runs ledger and encryption tests, builds the simulator app, and checks the unsigned archive. It checks the version, deployment target, iPhone device family, embedded widget and 13 app localizations. Download `SubLedger-unsigned-archive` for release handoff and `SubLedger-iPhone-screenshot` for simulator captures. The workflow checks **Compare months** in Simplified Chinese and expands a subscription in Arabic. Automatic runs capture still images only. Keep the optional manual recording input off unless a recording is requested. Simulator tests cannot establish CloudKit provisioning, biometric behavior, notification delivery or real-device performance.

- **Device matrix.** Run the signed build on the oldest supported small-screen iPhone available, an iPhone SE, a current 60 Hz iPhone and a ProMotion iPhone. Check launch time, frame pacing, memory and thermal behavior with Instruments while scrolling hundreds of cards, switching covers, dissolving a card, scanning a PDF, syncing a photo-heavy ledger and restoring a large backup. Repeat with Low Power Mode, Reduce Motion, landscape, Dynamic Type, VoiceOver and Arabic layout. Record device, OS and measurements. The app requests up to 120 Hz where supported. Measure actual frame pacing under load.
- **Accessibility and languages.** Check all 13 app languages on a compact phone at standard and accessibility text sizes. Try the longest service names, dates and amounts. Check the Arabic reading order and mirrored navigation, VoiceOver labels and actions for each total and calendar date, Differentiate Without Color, increased contrast, reduced transparency and Reduce Motion. Confirm that payment states remain distinguishable by shape or text.
- **Device family.** The `SubLedger` scheme sets `TARGETED_DEVICE_FAMILY = 1`. An iPhone app can still run on iPad in compatibility mode. Test that experience before submission. [App Review Guidelines §2.4.1](https://developer.apple.com/app-store/review/guidelines/#hardware-compatibility)
- **Existing listing.** Check the device families of the last published build in App Store Connect. If it supported iPad natively, Apple may reject an update that removes that family. Resolve this with the publisher before uploading. [Apple's archived QA1623](https://developer.apple.com/library/archive/qa/qa1623/_index.html) · [View build metadata](https://developer.apple.com/help/app-store-connect/manage-builds/view-builds-and-metadata/)
- **Deployment target.** Confirm iOS 14.0 on actual hardware. Apple's published Xcode 26 deployment range starts at iOS 15. An archive reporting 14.0 alone cannot establish runtime compatibility. [Xcode support](https://developer.apple.com/xcode/system-requirements/)
- **Upload requirements.** The workflow builds with Xcode 26 or later and the iOS 26 SDK or later. Recheck Apple’s current SDK and deployment requirements on the submission date. Resolve any conflict with iOS 14 support before uploading. [Current requirements](https://developer.apple.com/news/upcoming-requirements/?id=04282026a) · [App Store submission](https://developer.apple.com/app-store/submitting/)

## Publisher checklist

1. Confirm availability of the localized display names, the registered bundle identifier, app record, supported devices, and available build number. [Create an app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)
2. Verify the Home Screen icon, launch screen and display name in each language. Simplified and Traditional Chinese share the same localized name. Test in-place updates from Duefold and Orbidue 1.28 and 1.29 on small and large iPhones. Verify that the previous display currency survives the upgrade, including when it previously followed the app language. Check first launch, card editing and reordering, bill review, savings calculations, partial payments, refunds, notification actions, accessibility, and restoring older backups.
3. Build and sign the distribution archive with the required toolchain. Upload it, review the processed metadata, and distribute to internal TestFlight testers. [Upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)
4. Publish `privacy.html`, `support.html`, and `support.css` together on a public HTTPS site. Add the publisher's support and privacy contact details. Set the Privacy Policy and Support URLs in App Store Connect.
5. Complete the age rating, export compliance, privacy details, and review contact fields. Review the optional rate request and jsDelivr’s data practices when completing the [app privacy details](https://developer.apple.com/app-store/app-privacy-details/).
6. Capture iPhone screenshots with sample data. Select the verified build and submit it for review. [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) · [Submit for review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/)
