# SubLedger roadmap

Development, testing, and releases focus on iPhone, iPad, and native Mac.

## Core experience

SubLedger includes a spending overview, subscription cards, a renewal calendar, reminders, and JSON backups. Record payments and refunds by date in the calendar. Choose from three card stack densities, apply themes to individual cards, and preview the order while dragging. On wider windows, view details beside the cards. Payment history remains available after you delete a subscription card.

The ledger tracks the subscription stage, renewal method, individual bills, service access, upcoming milestones, and tracking settings. The lifecycle history records changes to the service and the ledger. The overview shows recorded spending, projected charges, and the average monthly subscription cost in the original currencies. Version 1.9.0 introduced v5 backups for imported card images, to-do items, rules, and recently deleted records, with support for importing v1 through v5 ledgers.

Version 1.8.0 added local integrity checks, daily and manual snapshots, password-protected backups, historical billing review, and local to-do entries. Next, add payment accounts that users can create, edit, deactivate, and link to subscriptions. Add account filters and make historical records easier to find. Continue improving compact iPhone layouts, iPad Split View, wide Mac windows, card density, and accessible interactions.

## Release preparation

- Model separate subscription periods, promotional pricing, and scheduled plan changes. Forecast distinct periods using effective dates, returns to regular pricing, custom billing cycles, and resumed subscriptions. Extend price and plan history, spending trends, category budgets, and expected charges by payment account.
- Add custom categories, tags, and multiple ledgers. Provide optional exchange rate sources and conversion dates while retaining the original currency on each bill.
- Improve offline migration, encrypted credentials, backup recovery, and device authentication.
- Expand native Mac support for multiple windows and keyboard controls. Improve sorting, filtering, display options, and the upcoming renewal timeline.

## Platform integration and analysis

- Add widgets, Siri and Shortcuts support, and a macOS menu bar entry.
- Extend the lifecycle timeline to cover separate subscription periods, promotional pricing, and planned changes.
- Help users spot upcoming renewals, model costs, review the subscriptions they keep, and forecast available funds across payment accounts.

At each stage, test older ledger imports, amount and currency calculations, offline saving, backup recovery, and layouts and accessibility across the supported devices.
