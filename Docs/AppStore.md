# Orbidue App Store handoff

Orbidue 1.27.0 (build 47) targets iPhone. The project sets the minimum OS to iOS 14.0. The publishing team handles distribution signing, TestFlight, and App Store submission.

## English store listing

| Field | Copy |
| --- | --- |
| Name | Orbidue |
| Platform | iPhone |
| Subtitle | Renewals, budgets & reminders |
| Category | Finance |
| Keywords | renewal,reminders,expenses,budget,trial,billing,calendar,membership,payment,recurring,ledger |
| Version | 1.27.0 |

Track your subscriptions in one place, from App Store purchases to memberships billed directly by a provider. Add a card with the price, billing cycle, and next charge date. Orbidue works offline and keeps your ledger on your iPhone.

- **Plan a trial.** Choose 7, 14 or 30 days and check when your first payment is due. Preview up to three scheduled charges before saving.
- **Schedule price changes.** Enter a price increase or a temporary discount and see how much it changes your planned spending.
- **Compare plans.** For a plan with a fixed price, compare monthly and yearly billing before you save.
- **Explore your spending.** See how much each category contributes to this month’s forecast. Tap a category to review its bills or see what’s left to pay.
- **Plan the week.** See the amount still due over the next seven days in the Renewal map. Slide across the dates to review each day’s bills and trial endings.
- **Find your peak month.** Explore this month and the next eleven in Year Orbit. See which renewals account for the largest monthly balance.
- **Check your budget.** See one monthly forecast across currencies and compare it with your combined budget. Link prepayments to the correct bill to see the balance still due.
- **Preview savings.** Select recurring subscriptions in Analytics to estimate how much you could save over the next 12 months and see the effect on this month's budget.
- **Record payments.** Start from a card or Calendar. Review the balance, record a full or partial payment and keep the history even after deleting a card.
- **Track refunds.** Match each refund to the original payment. See how much you’ve received back and how much remains.
- **Compare months.** Slide across a chart to compare spending through the same day last month. Tap a subscription to see which payments or refunds explain the change.
- **Save monthly statements.** Search your payment history, filter for refunds and export a PDF of the matching transactions.
- **Set reminders.** Pick a local reminder time. Open a reminder to review the subscription or ask for another alert in an hour.
- **Organize your cards.** Swipe through 12 animated Orbit covers or use a photo. Search, reorder and archive cards. Choose from 13 languages and light or dark appearance.
- **Keep your preview private.** Cover your ledger with the Orbidue icon in the App Switcher. Control notification details separately.
- **Keep a copy.** Export a password-protected backup, save payment history as CSV, or export the next 90 days of events to a calendar file.

You enter or import your subscriptions. To change or cancel a subscription, use Apple's subscription settings or contact the provider. Orbidue never initiates payments or cancels a service.

## What's new in 1.27.0

- Enter the date your new price takes effect. For a promotion, add a second date when the regular price returns.
- Check your next renewals and see how much you’ll pay compared with keeping the base price.
- Forecasts and savings estimates now follow each renewal’s price. Recorded payments and refunds keep their original amounts.
- Backups and subscription CSV exports include your scheduled prices and dates.

## App Review notes

No account or purchase is required. Choose **Settings → Replay launch animation** to review the opening sequence. Test with Reduce Motion on and off.

### First launch and subscription editor

On a fresh install, check that **Restore from backup** is available. Swipe through the Orbit covers, choose **Add with this cover** and check the artwork in the editor. Set **Billing cycle** to **Yearly**, choose a service and check that the cycle stays yearly. Enter a price and set a 14-day trial. Check that the first charge falls on the trial end date and the next two charges are a year apart. Save the card.

Choose **My subscriptions ▾ → Cover gallery**, start a second card with the same name and check the duplicate warning. Discard the draft.

Edit an active recurring plan priced at $10 a month. Enter $96 and switch to yearly billing. Check the annualized costs of $120 and $96 and the $24 decrease. Change the new currency to EUR and check that the editor no longer shows a difference between the two currencies. Discard the draft.

### Scheduled prices

1. Create a monthly USD subscription with its first charge today, no trial and a $12 base price. Open **Price schedule**. With 12 charges in the preview, check the $144 total.
2. Tap **Add price change**. Set the effective date to the second charge, enter $7 and tap **Done**. Add a return to $12 on the fifth charge. Verify three discounted charges, a $129 total and a $15 reduction. Check that two changes cannot use the same date.
3. Return to the editor and tap **Save**. Check the next renewal in card details, the second and fifth charges in Calendar and the affected months in Year Orbit. Edit a change, then discard the subscription draft and confirm the saved prices remain.
4. Record $5 against today’s $12 bill. Add a price change to $14 effective today and save. Check that the original bill still shows $7 due and the statement still shows the $5 payment. The price preview shows plan amounts before prepayments.
5. Repeat with Simplified Chinese and Arabic. Check the order of dates, currency symbols and signed differences at large text sizes, with VoiceOver and Reduce Motion. Confirm the Arabic layout mirrors the controls and preserves which amounts belong to each date.

Import a sample v5 ledger. Add two price changes and restore both a JSON and a password-protected v6 backup in turn. Check the dates, prices and any linked bill quotes. In the subscription CSV, check that the original price column holds the base price and the final column lists the changes. Keep the original v5 file for testing earlier releases.

### Calendar and privacy

Open the saved card and tap **View calendar** under **Billing and reminders**. Compare the selected day with the card. Select January 31, advance through February and check that March 31 is selected. Repeat in Arabic with the swipe direction reversed. For a USD plan with a bill reviewed in EUR, check that either filter finds the charge. Open **Expected bills** and choose **Back to calendar** to check that the day and filter are unchanged.

Turn on **Settings → Ledger → Hide ledger in the App Switcher**. With a card open, switch apps and inspect Orbidue’s preview for the icon. Repeat with a payment draft open. Return to the app and check that the draft is intact. The switch defaults to off and covers only the preview. It leaves the app unlocked and notification settings unchanged.

### Spending orbit and payments

In **Subscriptions**, add two monthly subscriptions due today in different categories, one in USD and one in EUR. Check that the Orbit forecast matches the total in **Overview**. Switch **Settings → App language** from English to French to see the total change from USD to EUR. Check that both cards retain their original prices, then switch back to English.

In **Overview**, tap **Projected total this month**. Check the **Planned** total and comparison with last month in **Spending orbit**. Select a category on the ring, slide to the other category, then try the list. Tap the center to restore all bills. Tap a bill to open its subscription or its date to open **Calendar**.

Choose **Subscriptions → Next 7 days**. Check that both bills appear with their original currencies. Tap one subscription to open its card. Under **Billing and reminders**, choose **Log payment**. Check the linked date and currency, then save a partial payment. Reopen **Log payment** to check the balance and cancel. All transactions are manual ledger entries.

Tap **Overview → Due through month-end**. Verify that **Remaining** matches Overview after the partial payment and **Planned** still includes the full bill. Edit the payment in **Payment history**, change the amount and tap **Cancel**. Choose **Discard changes** and check that the original amount remains. Log the rest against the same bill in Calendar. It should disappear from Remaining and stay in Planned. Trial endings should appear in neither mode.

Conversion works offline. The optional **Update rates** button in Overview downloads a complete rate table over HTTPS from jsDelivr. The app sends no ledger data. If the update fails, the existing rates remain available. If a required rate is missing, check that the affected total and ring proportions are unavailable and each bill retains its original amount.

### Bills to review and linked refunds

Using sample data, open **Calendar → Expected bills**, choose **Upcoming** and tap **Bills to review**. Find an unconfirmed $12 bill due today. Tap **Log payment**, enter $5 and save. Reopen the draft to check the $7 balance. Record the remaining $7. The bill should leave the filtered list and remain in the full list.

Create a $120 yearly subscription with a charge due 60 days ago. Link a $50 payment to that bill and keep the default 30-day lookback for unconfirmed bills. Open **Tasks** from the bell in Overview and check that the bill still appears. Record the remaining $70 against the same date and check that the task clears.

For another subscription, record a $12 payment last month. Open it in **Payment history** and tap **Log refund**. Enter $3 with today's date. Check the $9 remaining balance and save. Try to log another $10 against the same payment. Verify that Orbidue blocks the excess and protects the original payment from deletion. Discard the draft.

From Calendar, record a separate $2 refund today for that service in the same currency. Leave **Choose original payment** set to **Don’t link**. Check that the original payment still has $9 left. Edit the $2 refund, select the original payment and save. Confirm the balance falls to $7 without duplicating either refund. Export and restore a test backup, then check that the links and balance survive. These actions never contact the provider.

### Monthly statements and PDF export

In **Overview**, tap **Net paid this month**. Search for the service above and confirm that both refunds appear this month and the $12 payment appears last month. Verify that this month’s net spending for the service is −$5 if it has no other transactions and Overview uses USD. Give both refunds the same payment method label.

Keep the service search active and choose **Compare months**. Choose **Same period** and check that the previous month’s cutoff is the same day number as today or its last day, whichever comes first. Select **All of last month**. With just those three entries, confirm that net spending changed by −$17, from $12 to −$5. Tap the subscription to verify the dates and original amounts. Tap a refund to open the editor, then cancel. Return to the statement and filter for refunds. Compare again and check that the overall difference disappears when the previous period has no matching entries.

Open a completed month with entries in both periods and check that the chart starts with two full months. Choose **Same period** and slide to an earlier day. Verify that later transactions drop out of the breakdown. Check **Show last day**, VoiceOver date adjustment and Arabic layout. Return to the statement and verify that its month, filters and PDF entries are unchanged.

Choose an earlier month in the six-month trend. Check that **Calendar → Payment history** opens the month selected in Calendar. Open a card and tap **View all** under **Payment history** to see only that subscription across all months.

Tap the Share icon (**Export PDF**) and save a copy to Files. Check that the single-subscription PDF says **Showing matching transactions only** even without additional filters. Search for the payment method label, filter for refunds and edit a refund amount. Confirm the totals update and the search and filter stay in place.

Export again and check that only matching refunds appear with their original amounts and currencies. The PDF should omit the payment method label, search text, notes and subscription IDs. Cancel another export and check that the ledger stays unchanged.

For a month with foreign currency transactions, check that Orbidue rounds the converted payment and refund totals independently. If payments minus refunds differ from the rounded net amount, verify that the monthly statement and PDF show the same **FX rounding adjustment**.

### Renewal map and savings

Return via **Overview → Map** and check the reduced seven-day balance.

Switch to **12 months** in the map. Check that the first month includes only balances due from today onward. Tap **Peak month** and review the bills. Select a recurring plan in **Try savings** and check the revised totals. Close the map, then open **Analytics → Year Orbit** to verify the original totals and recorded payments are intact.

Open **Analytics → Savings preview** to check the separate estimate by currency. It covers a full 12 months from today. Year Orbit ends on the last day of the eleventh month after the current one.

### Covers and reminders

Open a card and choose **More actions → Change card theme**. Select **Rings** twice to replay the glint, then save with **Done**. In **Subscriptions**, switch between the cards. Check that only the focused card plays, its labels stay legible and swiping across the artwork in details still changes cards. Tap the detail artwork to replay. **Preview effect** previews the separate deletion effect.

Check that a personal photo stays still. Repeat the cover test with **Settings → Cards and animations → Animated background** off, then with it on and iOS Reduce Motion enabled. The artwork should stay still in both cases. Also check Low Power Mode with **Reduce motion in Low Power Mode** enabled.

For reminders, choose a future charge and set **Due date reminder** while editing the subscription. Allow notifications and set **Settings → Renewal reminders → Reminder time**. Open the subscription card and check **Next reminder**. In Settings, tap **Send test notification** for a generic local alert in about five seconds. Check notification permissions and Focus if the alert is quiet.

On a physical iPhone, tap a current charge reminder and check **Selected bill** in **Subscription settings**. For an unpaid bill due today, use **Log payment** to check the balance. Cancel without saving. For a bill retry or grace period alert, verify that the selected date is the original due date. A trial reminder should open the subscription without selecting a bill. Repeat while editing a draft and check that opening the reminder preserves your edits until you save or cancel.

## Build and device compatibility

The [iPhone workflow](https://github.com/ygg2hb2s5m-ai/subledger-ios/actions/workflows/ios.yml) runs ledger and encryption tests, builds the simulator app, and checks the unsigned archive. It verifies the version, deployment target, iPhone device family, and 13 localizations. Download `SubLedger-unsigned-archive` for release handoff and `SubLedger-iPhone-screenshot` for simulator captures. The workflow checks **Compare months** in Simplified Chinese and expands a subscription in Arabic. Automatic runs capture still images only.

- **Device family.** The `SubLedger` scheme sets `TARGETED_DEVICE_FAMILY = 1`. An iPhone app can still run on iPad in compatibility mode. Test that experience before submission. [App Review Guidelines §2.4.1](https://developer.apple.com/app-store/review/guidelines/#hardware-compatibility)
- **Existing listing.** Check the device families of the last published build in App Store Connect. If it supported iPad natively, Apple may reject an update that removes that family. Resolve this with the publisher before uploading. [Apple's archived QA1623](https://developer.apple.com/library/archive/qa/qa1623/_index.html) · [View build metadata](https://developer.apple.com/help/app-store-connect/manage-builds/view-builds-and-metadata/)
- **Deployment target.** Confirm iOS 14.0 on actual hardware. Apple's published Xcode 26 deployment range starts at iOS 15. An archive reporting 14.0 alone cannot establish runtime compatibility. [Xcode support](https://developer.apple.com/xcode/system-requirements/)
- **Upload requirements.** Apple currently requires Xcode 26 or later and the iOS 26 SDK or later. Apple says uploads starting in April 2027 will require the iOS 27 SDK or later and a deployment target of iOS 15 or later. Recheck before submission and resolve any minimum OS conflict with the publisher. [Current requirements](https://developer.apple.com/news/upcoming-requirements/?id=04282026a) · [App Store submission](https://developer.apple.com/app-store/submitting/)

## Publisher checklist

1. Confirm availability of the localized display names, the registered bundle identifier, app record, supported devices, and available build number. [Create an app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)
2. Verify the Home Screen icon, launch screen and display name in each language. Simplified and Traditional Chinese share the same localized name. Test an in-place update from Duefold on small and large iPhones. Check first launch, card editing and reordering, bill review, savings calculations, partial payments, refunds, notification actions, accessibility, and restoring older backups.
3. Build and sign the distribution archive with the required toolchain. Upload it, review the processed metadata, and distribute to internal TestFlight testers. [Upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)
4. Publish `privacy.html`, `support.html`, and `support.css` together on a public HTTPS site. Add the publisher's support and privacy contact details. Set the Privacy Policy and Support URLs in App Store Connect.
5. Complete the age rating, export compliance, privacy details, and review contact fields. Review the optional rate request and jsDelivr’s data practices when completing the [app privacy details](https://developer.apple.com/app-store/app-privacy-details/).
6. Capture iPhone screenshots with sample data. Select the verified build and submit it for review. [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) · [Submit for review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/)
