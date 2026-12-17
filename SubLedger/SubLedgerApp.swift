import Combine
import SwiftUI
import UIKit
import UserNotifications

private struct OverviewCurrencyKey: EnvironmentKey {
    static let defaultValue = LedgerExchangeRates.displayCurrency(preference: "", systemLocale: .current)
}

extension EnvironmentValues {
    var overviewCurrency: String {
        get { self[OverviewCurrencyKey.self] }
        set { self[OverviewCurrencyKey.self] = newValue }
    }
}

@main
@MainActor struct SubLedgerApp: App {
    @StateObject private var cloud = LedgerCloudSync()
    @StateObject private var access = LedgerAccess()
    @StateObject private var widgets = WidgetBridge()
    @AppStorage("overviewCurrencyOverride") private var overviewOverride = ""
    @AppStorage(WidgetBridge.optIn) private var shareWidget = false

    init() { RenewalNotifications.registerBackgroundRefresh() }

    private var currency: String {
        LedgerExchangeRates.selectedCurrency(override: overviewOverride, preference: preferredLanguage, systemLocale: systemLocale)
    }

    #if DEBUG
    @StateObject private var store = LedgerStore(storage: LedgerSimulatorSmoke.storage)
    #else
    @StateObject private var store = LedgerStore()
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(LedgerLocalization.preferenceKey) private var preferredLanguage = ""
    @AppStorage(LedgerAppearance.preferenceKey) private var appearance = LedgerAppearance.dark
    @State private var systemLocale = Locale.current
    @StateObject private var rateBook = LedgerRateBook()
    @State private var opening: LedgerLaunchTargets? = LedgerLaunchTargets()

    var body: some Scene {
        let localization = LedgerLocalization.resolve(preference: preferredLanguage, systemLocale: systemLocale)
        WindowGroup("订阅账本") {
            LedgerRootView(store: store, language: localization.language, opening: opening,
                           onReplayLaunch: { opening = LedgerLaunchTargets() })
                .opacity(access.locked ? 0 : 1)
                .allowsHitTesting(!access.locked)
                .accessibilityHidden(access.locked)
                .background(LedgerPrivacyShield(access: access))
                .overlay(Group {
                    if access.locked {
                        UnlockLedger(access: access)
                    } else if let targets = opening {
                        LedgerLaunchTransition(targets: targets) {
                            if opening === targets { opening = nil }
                        }
                        .id(ObjectIdentifier(targets))
                        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                    }
                })
                .environmentObject(store)
                .environmentObject(rateBook)
                .environmentObject(cloud)
                .environmentObject(access)
                .environment(\.overviewCurrency, currency)
                .environment(\.locale, localization.locale)
                .environment(\.calendar, localization.calendar)
                .environment(\.layoutDirection, localization.language.isRightToLeft ? .rightToLeft : .leftToRight)
                .preferredColorScheme(appearance.colorScheme)
                .onAppear {
                    if scenePhase == .active { access.activate() }
                    refreshLocalServices()
                }
                .onReceive(store.$snapshot.receive(on: RunLoop.main)) { _ in updateWidget() }
                .onReceive(store.$loadError.receive(on: RunLoop.main)) { _ in updateWidget() }
                .onReceive(rateBook.$rates.receive(on: RunLoop.main)) { _ in updateWidget() }
                .onChange(of: currency) { _ in updateWidget() }
                .onChange(of: shareWidget) { enabled in
                    if !enabled { WidgetBridge.erase() }
                    updateWidget()
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background { access.background() }
                    if phase == .active {
                        access.activate()
                        systemLocale = .current
                        refreshLocalServices()
                    }
                }
                .onChange(of: localization.language) { _ in
                    store.refreshNotifications()
                    updateWidget()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
                    systemLocale = .current
                }
                .onReceive(LedgerPlatform.dateChanges) { _ in
                    refreshLocalServices()
                }
        }
    }

    private func updateWidget() {
        widgets.update(store.readableSnapshot, rates: rateBook.rates, currency: currency)
    }

    private func refreshLocalServices() {
        rateBook.refreshIfNeeded()
        cloud.activate(store: store)
        updateWidget()
        store.refreshNotifications()
        store.refreshAutomaticBackups()
    }
}

enum LedgerTab: String, CaseIterable, Identifiable {
    case home, subscriptions, calendar, overview, settings

    static let launchPreferenceKey = "ledgerLaunchPage"
    static let legacyLaunchPreferenceKey = "launchesOnCards"
    static let launchOptions: [Self] = [.home, .subscriptions, .calendar]

    var id: Self { self }

    static func launchPage(preference: String, legacyOpensCards: Bool) -> Self {
        if let tab = Self(rawValue: preference), launchOptions.contains(tab) { return tab }
        return legacyOpensCards ? .subscriptions : .home
    }

    var launchTitleKey: String {
        switch self {
        case .home: return "财务概览"
        case .subscriptions: return "订阅卡片"
        default: return titleKey
        }
    }

    var titleKey: String {
        switch self {
        case .home: return "概览"
        case .overview: return "分析"
        case .calendar: return "日历"
        case .subscriptions: return "订阅"
        case .settings: return "设置"
        }
    }

    func title(in language: LedgerLanguage) -> String {
        LedgerLocalization.text(titleKey, language: language)
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .overview: return "chart.bar"
        case .calendar: return "calendar"
        case .subscriptions: return "rectangle.stack.fill"
        case .settings: return "gearshape"
        }
    }
}

private struct LedgerRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.sizeCategory) private var sizeCategory
    @ObservedObject var store: LedgerStore
    let language: LedgerLanguage
    let opening: LedgerLaunchTargets?
    let onReplayLaunch: () -> Void
    @ObservedObject private var inbox = LedgerInbox.shared
    @EnvironmentObject private var access: LedgerAccess
    @Environment(\.scenePhase) private var phase
    @Environment(\.overviewCurrency) private var displayCurrency
    @State private var selectedTab: LedgerTab
    @State private var selectedCard: Subscription.ID?
    @State private var insertedCardID: Subscription.ID?
    @State private var sheet: LedgerSheet?
    @State private var chosenCover: String?
    @State private var showingFilters = false
    @State private var showingActions = false
    @State private var showingBills = false
    @State private var calendarFocusDate: Date?
    @State private var showingBackup = false
    @State private var actionError: LedgerActionError?
    #if DEBUG
    @State private var configuredLaunch = false
    @State private var launchedSheetSmoke = false

    private var verifiesSheet: Bool {
        !Set(LedgerSimulatorSmoke.arguments).isDisjoint(with: ["--annual-smoke", "--future-smoke", "--family-smoke", "--shortcuts-smoke", "--quick-smoke", "--service-smoke", "--advisor-smoke", "--batch-smoke", "--feature-smoke"])
            || verifiesMap || LedgerSimulatorSmoke.verifiesEditor || LedgerSimulatorSmoke.verifiesStatement
            || LedgerSimulatorSmoke.verifiesLifecycle || LedgerSimulatorSmoke.verifiesAppearance
    }

    private var verifiesMap: Bool {
        let arguments = LedgerSimulatorSmoke.arguments
        return arguments.contains("--verify-smoke")
            && (arguments.contains("--week-smoke") || arguments.contains("--year-smoke")
                || arguments.contains("--spend-smoke"))
    }

    private var verifiesSettings: Bool {
        let arguments = LedgerSimulatorSmoke.arguments
        return arguments.contains("--verify-smoke") && arguments.contains("--settings-smoke")
    }

    private var verifiesReminders: Bool {
        let arguments = LedgerSimulatorSmoke.arguments
        return arguments.contains("--verify-smoke") && arguments.contains("--reminders-smoke")
    }
    #endif

    init(store: LedgerStore, language: LedgerLanguage, opening: LedgerLaunchTargets?,
         onReplayLaunch: @escaping () -> Void) {
        self.store = store
        self.language = language
        self.opening = opening
        self.onReplayLaunch = onReplayLaunch
        let preferences = UserDefaults.standard
        _selectedTab = State(initialValue: LedgerTab.launchPage(
            preference: preferences.string(forKey: LedgerTab.launchPreferenceKey) ?? "",
            legacyOpensCards: preferences.object(forKey: LedgerTab.legacyLaunchPreferenceKey) as? Bool ?? true
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.loadError != nil {
                Button {
                    showingBackup = true
                    selectedTab = .settings
                } label: {
                    Label("账本无法读取，可查看恢复选项", systemImage: "exclamationmark.circle")
                        .font(.footnote.weight(.semibold))
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(LedgerPalette.panel)
                }
                .buttonStyle(PlainButtonStyle())
            }

            workspace.id(language)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .accentColor(LedgerPalette.accent)
        .onContinueUserActivity(LedgerCommand.Kind.upcoming.activity) { _ in inbox.enqueue(LedgerCommand(.upcoming)) }
        .onContinueUserActivity(LedgerCommand.Kind.month.activity) { _ in inbox.enqueue(LedgerCommand(.month)) }
        .onContinueUserActivity(LedgerCommand.Kind.add.activity) { _ in inbox.enqueue(LedgerCommand(.add)) }
        .onContinueUserActivity(LedgerCommand.Kind.payment.activity) { _ in inbox.enqueue(LedgerCommand(.payment)) }
        .onReceive(inbox.$commands.receive(on: RunLoop.main)) { _ in openShortcutIfReady() }
        .onChange(of: phase) { _ in openShortcutIfReady() }
        .onChange(of: access.locked) { _ in openShortcutIfReady() }
        .onChange(of: selectedTab) { tab in
            if tab != .calendar { calendarFocusDate = nil }
            if tab != .subscriptions { insertedCardID = nil }
        }
        .onReceive(store.$reminderSubscription.compactMap { $0 }.receive(on: RunLoop.main)) { _ in
            presentReminderIfPossible()
        }
        #if DEBUG
        .onAppear(perform: configureLaunch)
        #endif
        .sheet(item: $sheet, onDismiss: resumeAfterSheet) { route in
            Group {
                switch route {
                case .spendOrbit(let remaining):
                    SpendOrbitView(snapshot: store.snapshot, remaining: remaining,
                                   onCalendar: openMapDate, onSubscription: openMapCard)
                case .renewalMap(let annual):
                    RenewalMapView(snapshot: store.snapshot, annual: annual,
                                   onCalendar: openMapDate, onSubscription: openMapCard)
                #if DEBUG
                case .fixture(let feature, let sample):
                    FeatureFixture(store: store, feature: feature, sample: sample)
                #endif
                case .shortcuts:
                    LedgerShortcutGuide()
                case .quick(let request, let cover):
                    QuickCardView(snapshot: store.snapshot, cover: cover, request: request,
                                  currency: displayCurrency, save: saveSubscription)
                case .annual:
                    AnnualReviewView(snapshot: store.snapshot)
                case .future:
                    FutureSimulatorView(store: store)
                case .services:
                    ServiceImportView(store: store, onSave: saveSubscription)
                case .advisor:
                    AdvisorView(store: store)
                case .batch:
                    BatchView(store: store)
                        #if DEBUG
                        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--batch-smoke")) {
                            LedgerSimulatorSmoke.mark("batch")
                        }
                        #endif
                case .gallery:
                    gallery
                case .subscription(let subscription, let renewalDate, let copy):
                    SubscriptionEditorView(
                        subscription: subscription,
                        startsAsCopy: copy,
                        initialRenewalDate: renewalDate,
                        existingSubscriptions: store.snapshot.subscriptions,
                        notificationsDisabled: store.authorizationStatus == .denied,
                        onSave: saveSubscription,
                        onDelete: store.delete
                    )
                case .budget(let code):
                    BudgetEditorView(initialCode: code, store: store)
                case .payments(let selected, let month):
                    PaymentHistoryView(
                        snapshot: store.snapshot, selected: selected, month: month,
                        onSave: store.savePayment, onDelete: store.deletePayment
                    )
                case .paymentEntry(let payment, let date, let command):
                    LedgerSheetNavigation {
                        PaymentEntryView(
                            payment: payment, selected: command?.uniqueMatch(in: store.snapshot), subscriptions: store.snapshot.subscriptions,
                            initialDate: date, showsCancel: true, payments: store.snapshot.payments, proposedAmount: command?.amount,
                            onSave: store.savePayment, onDelete: store.deletePayment
                        )
                    }
                case .scheduledPayment(let draft):
                    LedgerSheetNavigation {
                        PaymentEntryView(
                            payment: nil, selected: draft.subscription, subscriptions: store.snapshot.subscriptions,
                            initialDate: draft.date, showsCancel: true, calendarDraft: draft, payments: store.snapshot.payments,
                            onSave: { entry in
                                try draft.validate(entry, in: store.snapshot)
                                try store.savePayment(entry)
                            }, onDelete: store.deletePayment
                        )
                    }
                case .lifecycle(let subscription, let billingDate):
                    LifecycleManagementView(
                        snapshot: store.snapshot, subscription: subscription,
                        onSave: store.saveLifecycle, onSaveReview: store.saveBillingReview,
                        onDeleteReview: store.deleteBillingReview, billingDate: billingDate,
                        onRecord: { draft, payment in
                            try draft.validate(payment, in: store.snapshot)
                            try store.savePayment(payment)
                        }
                    )
                    #if DEBUG
                    .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesLifecycle) {
                        LedgerSimulatorSmoke.mark("lifecycle", subscriptionID: subscription.id)
                    }
                    #endif
                case .theme(let subscription):
                    LedgerSheetNavigation {
                        CardAppearanceEditor(subscription: subscription, snapshot: store.snapshot) { appearance in
                            try store.setCardAppearance(subscription.id, appearance)
                        }
                    }
                    #if DEBUG
                    .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesAppearance) {
                        LedgerSimulatorSmoke.mark("appearance", subscriptionID: subscription.id)
                    }
                    #endif
                }
            }
            .accentColor(LedgerPalette.accent)
        }
        .alert(item: $actionError) { issue in
            Alert(title: Text("无法保存更改"), message: Text(issue.message), dismissButton: .default(Text("好")))
        }
    }

    private var workspace: some View {
        TabView(selection: $selectedTab) {
            ForEach(LedgerTab.allCases) { tab in
                screen(tab)
                    .tabItem { Label(tab.title(in: language), systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
    }

    @ViewBuilder
    private func screen(_ tab: LedgerTab) -> some View {
        switch tab {
        case .home:
            if showingActions {
                VStack(alignment: .leading, spacing: 0) {
                    returnButton("返回概览") { showingActions = false }
                    ActionCenterView(
                        snapshot: store.snapshot,
                        backupIssue: store.backupIssue,
                        onSave: store.setActionSettings,
                        onReview: { showLifecycle(for: $0, billingDate: $1) },
                        onEdit: edit,
                        onBudget: { sheet = .budget($0) },
                        onBackup: {
                            showingBackup = true
                            selectedTab = .settings
                        }
                    )
                    #if DEBUG
                    .onAppear { LedgerSimulatorSmoke.mark("actions") }
                    #endif
                }
            } else {
                FinanceOverviewView(
                    snapshot: store.snapshot,
                    onTimeline: openCalendar,
                    onAdd: add,
                    onAddCover: quickStart,
                    onRestoreBackup: openBackup,
                    onServices: { sheet = .services },
                    onBudget: { sheet = .budget($0) },
                    onPayments: { showPayments(month: $0) },
                    onActions: { showingActions = true },
                    onRenewalMap: { sheet = .renewalMap(annual: false) },
                    onSpendOrbit: { sheet = .spendOrbit(remaining: $0) },
                    actionBackupIssue: store.backupIssue
                )
                #if DEBUG
                .transformEnvironment(\.sizeCategory) { size in
                    if LedgerSimulatorSmoke.arguments.contains("--large-smoke") { size = .accessibilityLarge }
                }
                .onAppear {
                    if !LedgerSimulatorSmoke.arguments.contains("--large-smoke") { LedgerSimulatorSmoke.mark("finance") }
                }
                .ledgerSmokeVisibility(verifiesSheet,
                                       perform: launchSheetSmoke)
                #endif
            }
        case .overview:
            DashboardView(snapshot: store.snapshot, onAdd: add, onEdit: edit,
                          onYearOrbit: { sheet = .renewalMap(annual: true) },
                          onAnnual: { sheet = .annual }, onFuture: { sheet = .future }) {
                showingFilters = false
                selectedTab = .subscriptions
            }
            #if DEBUG
            .onAppear { LedgerSimulatorSmoke.mark("analytics") }
            #endif
        case .calendar:
            // Keep the selected day, scroll position and filters while reviewing bills.
            ZStack {
                BillingCalendarView(
                    snapshot: store.snapshot, onEdit: edit, onAdd: { add(renewingOn: $0) },
                    onRecordPayment: { openCalendarPayment(on: $0) },
                    onEditPayment: { openCalendarPayment($0, on: $0.date) },
                    onPaymentHistory: { showPayments(month: $0) },
                    onRecordCharge: reviewCharge,
                    onReview: { showLifecycle(for: $0, billingDate: $1) },
                    onBills: { showingBills = true },
                    focusDate: calendarFocusDate
                )
                .opacity(showingBills ? 0 : 1)
                .allowsHitTesting(!showingBills)
                .accessibilityHidden(showingBills)
                #if DEBUG
                .onAppear { if !showingBills && !LedgerSimulatorSmoke.arguments.contains("--calendar-timeline-smoke") { LedgerSimulatorSmoke.mark("calendar") } }
                #endif
                if showingBills {
                    ExpectedBillsView(
                        snapshot: store.snapshot,
                        onReview: { showLifecycle(for: $0, billingDate: $1) },
                        onClose: { showingBills = false },
                        onRecordCharge: reviewCharge
                    )
                    #if DEBUG
                    .onAppear { LedgerSimulatorSmoke.mark("bills") }
                    #endif
                }
            }
        case .subscriptions:
            if showingFilters {
                VStack(alignment: .leading, spacing: 0) {
                    returnButton("返回卡片") { showFilters(false) }
                    SubscriptionListView(snapshot: store.snapshot, onAdd: add, onEdit: edit)
                }
                .transition(.opacity)
            } else {
                SubscriptionDeckView(
                    snapshot: deckSnapshot,
                    onAdd: add,
                    onAddCover: quickStart,
                    onGallery: { openGallery(nil) },
                    onServices: { sheet = .services },
                    onAdvisor: { sheet = .advisor },
                    onBatch: { sheet = .batch },
                    onRestoreBackup: openBackup,
                    onEdit: edit,
                    onMove: { try store.moveCard($0, to: $1, startingOrder: $2) },
                    onArchive: store.setArchived,
                    onDelete: store.delete,
                    onSettings: {
                        showingBackup = false
                        selectedTab = .settings
                    },
                    onCalendar: { openCalendar(on: $0) },
                    onRecordCharge: reviewCharge,
                    onOverview: {
                        showingActions = false
                        selectedTab = .home
                    },
                    onRenewalMap: { sheet = .renewalMap(annual: false) },
                    onFilters: { showFilters(true) },
                    onPayments: { showPayments(for: $0) },
                    onLifecycle: { showLifecycle(for: $0) },
                    onCopy: { sheet = .subscription($0, renewalDate: nil, copy: true) },
                    onTheme: { sheet = .theme($0) },
                    onTracking: setTrackingPaused,
                    selection: $selectedCard,
                    onRestore: store.restoreDeletedSubscription,
                    insertedCardID: insertedCardID,
                    canReceiveReminders: store.authorizationStatus.map(RenewalNotifications.canDeliver),
                    notificationPlan: store.notificationPlan,
                    opening: selectedTab == .subscriptions && selectedCard == nil && sheet == nil ? opening : nil
                )
                .environment(\.deckMotionEnabled, selectedTab == .subscriptions && sheet == nil && opening == nil)
                .transition(.opacity)
            }
        case .settings:
            SettingsView(store: store, onEditBudget: { sheet = .budget($0) },
                         onReplayLaunch: onReplayLaunch, showBackup: $showingBackup)
            #if DEBUG
                .environment(\.sizeCategory, verifiesSettings ? .accessibilityExtraExtraExtraLarge : sizeCategory)
                .ledgerSmokeVisibility(verifiesSettings) { LedgerSimulatorSmoke.mark("settings") }
                .ledgerSmokeVisibility(verifiesReminders) { LedgerSimulatorSmoke.mark("reminders") }
            #endif
        }
    }

    private func returnButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(LocalizedStringKey(title), systemImage: layoutDirection.ledgerBackChevron)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .padding(.horizontal, 20)
        }
        .buttonStyle(PlainButtonStyle())
        .foregroundColor(LedgerPalette.accent)
        .keyboardShortcut(.cancelAction)
    }

    private var deckSnapshot: LedgerSnapshot {
        #if DEBUG && targetEnvironment(simulator)
        // Exercise empty and partially paid decks without ever rewriting the test ledger.
        let args = LedgerSimulatorSmoke.arguments
        if args.contains("--verify-smoke") {
            if args.contains("--first-card-smoke") { return LedgerSnapshot() }
            if args.contains("--detail-payment-smoke"), var record = store.snapshot.subscriptions.first {
                let today = LedgerCalendar.current.startOfDay(for: Date())
                record.renewalDate = today
                let payment = LedgerPayment(id: record.id, subscriptionID: record.id, subscriptionName: record.name,
                                            date: today, amount: 4, currencyCode: record.currencyCode, billingDate: today)
                return LedgerSnapshot(subscriptions: [record], payments: [payment])
            }
        }
        #endif
        return store.snapshot
    }

    private func reviewCharge(_ draft: CalendarPaymentDraft) {
        if store.loadError == nil && sheet == nil { sheet = .scheduledPayment(draft) }
    }

    private func openBackup() {
        showingBackup = true
        selectedTab = .settings
    }

    private func quickStart(_ cover: String) {
        guard store.loadError == nil else { openBackup(); return }
        sheet = .quick(LedgerCommand(.add), cover)
    }

    private func resumeAfterSheet() {
        presentReminderIfPossible()
        openShortcutIfReady()
    }

    private func openShortcutIfReady() {
        guard phase == .active, !access.locked, sheet == nil, !inbox.commands.isEmpty,
              let request = inbox.take() else { return }
        guard store.loadError == nil else { openBackup(); return }
        switch request.kind {
        case .upcoming: sheet = .renewalMap(annual: false)
        case .month:
            showingActions = false
            selectedTab = .home
        case .add: sheet = .quick(request, nil)
        case .payment: sheet = .paymentEntry(nil, date: Date(), command: request)
        }
    }

    private func openGallery(_ cover: String?) {
        guard store.loadError == nil else { openBackup(); return }
        chosenCover = cover
        sheet = .gallery
    }

    @ViewBuilder private var gallery: some View {
        if let cover = chosenCover {
            SubscriptionEditorView(
                initialCover: cover,
                existingSubscriptions: store.snapshot.subscriptions,
                notificationsDisabled: store.authorizationStatus == .denied,
                onSave: saveSubscription
            )
            .transition(.opacity)
        } else {
            LedgerSheetNavigation {
                ScrollView {
                    OrbitCoverGallery(onAdd: { preset in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { chosenCover = preset }
                    })
                    .padding(.horizontal, 20)
                    .padding(.vertical, 28)
                }
                .background(LedgerCanvas().ignoresSafeArea())
                .navigationTitle("封面画廊")
                .ledgerInlineTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { sheet = nil }
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private func add() {
        add(renewingOn: nil)
    }

    private func saveSubscription(_ record: Subscription) throws {
        let isNew = !store.snapshot.subscriptions.contains { $0.id == record.id }
        var current = record
        current.family = store.snapshot.subscriptions.first { $0.id == record.id }?.family
        try store.save(current)
        guard isNew, selectedTab == .subscriptions || (selectedTab == .home && store.snapshot.subscriptions.count == 1) else { return }
        showingFilters = false
        selectedCard = nil
        insertedCardID = record.id
        selectedTab = .subscriptions
    }

    private func add(renewingOn date: Date?) {
        if store.loadError == nil { sheet = .subscription(nil, renewalDate: date, copy: false) }
        else { selectedTab = .settings }
    }

    private func edit(_ subscription: Subscription) {
        sheet = .subscription(subscription, renewalDate: nil, copy: false)
    }

    private func showPayments(for subscription: Subscription? = nil, month: Date? = nil) {
        if store.loadError == nil { sheet = .payments(subscription, month: month) }
        else { selectedTab = .settings }
    }

    private func openMapDate(_ date: Date) {
        sheet = nil
        openCalendar(on: date)
    }

    private func openMapCard(_ record: Subscription) {
        sheet = nil
        showingFilters = false
        selectedCard = record.id
        selectedTab = .subscriptions
    }

    private func openCalendar(on date: Date?) {
        showingBills = false
        calendarFocusDate = date
        selectedTab = .calendar
    }

    private func openCalendarPayment(_ payment: LedgerPayment? = nil, on date: Date) {
        if store.loadError == nil { sheet = .paymentEntry(payment, date: date) }
        else { selectedTab = .settings }
    }

    private func showLifecycle(for subscription: Subscription, billingDate: Date? = nil) {
        if store.loadError == nil { sheet = .lifecycle(subscription, billingDate: billingDate) }
        else { selectedTab = .settings }
    }

    // Leave any unsaved editor intact. Open a queued reminder only after dismissal.
    private func presentReminderIfPossible() {
        guard sheet == nil, let target = store.reminderSubscription else { return }
        store.reminderSubscription = nil
        guard store.loadError == nil else { selectedTab = .settings; return }
        guard let record = store.snapshot.subscriptions.first(where: { $0.id == target.id }) else {
            showingActions = true
            selectedTab = .home
            return
        }
        showLifecycle(for: record, billingDate: target.billingDate(in: store.snapshot))
    }

    private func setTrackingPaused(for subscription: Subscription, paused: Bool) {
        do {
            try store.setTrackingPaused(subscription.id, paused)
        } catch {
            actionError = LedgerActionError(message: error.localizedDescription)
        }
    }

    #if DEBUG
    private func configureLaunch() {
        guard !configuredLaunch else { return }
        configuredLaunch = true
        let arguments = LedgerSimulatorSmoke.arguments
        if arguments.contains("--analytics-smoke") || arguments.contains("--savings-smoke") {
            selectedTab = .overview
            return
        }
        if verifiesSettings || verifiesReminders {
            selectedTab = .settings
            return
        }
        if arguments.contains("--actions-smoke") {
            selectedTab = .home
            showingActions = true
            return
        }
        if arguments.contains("--bills-smoke") {
            showingBills = true
            selectedTab = .calendar
            return
        }
        if LedgerSimulatorSmoke.verifiesCalendarPayment {
            selectedTab = .calendar
            return
        }
        if arguments.contains("--backup-smoke") {
            showingBackup = true
            selectedTab = .settings
            return
        }
        if verifiesSheet {
            selectedTab = .home
            return
        }
        if arguments.contains("--cards-smoke") || arguments.contains("--detail-smoke") || LedgerSimulatorSmoke.verifiesDeletion {
            selectedTab = .subscriptions
        }
    }

    private func launchSheetSmoke() {
        guard !launchedSheetSmoke,
              let sample = store.snapshot.subscriptions.first(where: { $0.lifecycle != nil }) else { return }
        launchedSheetSmoke = true
        DispatchQueue.main.async {
            let args = LedgerSimulatorSmoke.arguments
            if args.contains("--annual-smoke") { sheet = .annual }
            else if args.contains("--future-smoke") { sheet = .future }
            else if args.contains("--family-smoke") { sheet = .fixture("family", sample) }
            else if args.contains("--shortcuts-smoke") { sheet = .shortcuts }
            else if args.contains("--quick-smoke") { sheet = .quick(LedgerCommand(.add, service: "Spotify", amount: 12.50), nil) }
            else if let index = args.firstIndex(of: "--feature-smoke"), args.indices.contains(index + 1) {
                sheet = .fixture(args[index + 1], sample)
            } else if args.contains("--service-smoke") { sheet = .services }
            else if args.contains("--advisor-smoke") { sheet = .advisor }
            else if args.contains("--batch-smoke") { sheet = .batch }
            else if LedgerSimulatorSmoke.verifiesStatement {
                showPayments(month: Date())
            } else if LedgerSimulatorSmoke.verifiesEditor {
                if LedgerSimulatorSmoke.arguments.contains("--reprice-smoke") { edit(sample) }
                else { add() }
            } else if LedgerSimulatorSmoke.arguments.contains("--spend-smoke") {
                sheet = .spendOrbit(remaining: LedgerSimulatorSmoke.arguments.contains("--remaining-smoke"))
            } else if verifiesMap {
                sheet = .renewalMap(annual: LedgerSimulatorSmoke.arguments.contains("--year-smoke"))
            } else if LedgerSimulatorSmoke.verifiesAppearance { sheet = .theme(sample) }
            else {
                let focus = store.snapshot.billingReviews.first { $0.subscriptionID == sample.id }
                showLifecycle(for: sample, billingDate: focus?.date)
            }
        }
    }
    #endif

    private func showFilters(_ visible: Bool) {
        if visible { insertedCardID = nil }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            showingFilters = visible
        }
    }
}

private struct LedgerActionError: Identifiable {
    let id = UUID()
    let message: String
}


private enum LedgerSheet: Identifiable {
    #if DEBUG
    case fixture(String, Subscription)
    #endif
    case gallery, services, advisor, batch, annual, future, shortcuts
    case quick(LedgerCommand, String?)
    case renewalMap(annual: Bool)
    case spendOrbit(remaining: Bool)
    case subscription(Subscription?, renewalDate: Date?, copy: Bool)
    case budget(String?)
    case payments(Subscription?, month: Date?)
    case paymentEntry(LedgerPayment?, date: Date, command: LedgerCommand? = nil)
    case scheduledPayment(CalendarPaymentDraft)
    case lifecycle(Subscription, billingDate: Date?)
    case theme(Subscription)

    var id: String {
        switch self {
        #if DEBUG
        case .fixture(let feature, _): return "fixture-" + feature
        #endif
        case .annual: return "annual"
        case .future: return "future"
        case .shortcuts: return "shortcuts"
        case .quick(let request, _): return request.id.uuidString
        case .services: return "services"
        case .advisor: return "advisor"
        case .batch: return "batch"
        case .gallery: return "gallery"
        case .subscription(let subscription, _, let copy):
            return "\(copy ? "copy" : "subscription")-\(subscription?.id.uuidString ?? "new")"
        case .renewalMap(let annual): return annual ? "year-orbit" : "renewal-map"
        case .spendOrbit(let remaining): return remaining ? "spending-remaining" : "spending-plan"
        case .budget(let code): return "budget-\(code ?? "default")"
        case .payments(let subscription, _): return "payments-\(subscription?.id.uuidString ?? "all")"
        case .paymentEntry(let payment, _, _): return "payment-entry-\(payment?.id.uuidString ?? "new")"
        case .scheduledPayment(let draft): return "scheduled-payment-\(draft.id.uuidString)"
        case .lifecycle(let subscription, _): return "lifecycle-\(subscription.id.uuidString)"
        case .theme(let subscription): return "theme-\(subscription.id.uuidString)"
        }
    }
}

#if DEBUG
/// Open the production controls with deterministic drafts. Never request access
/// to the developer's iCloud, notification settings or photos during CI.
private struct FeatureFixture: View {
    @ObservedObject var store: LedgerStore
    let feature: String
    let sample: Subscription
    @State private var days: Int? = 7
    @State private var stages: [ReminderStage]? = [
        ReminderStage(days: 7, minutes: 540), ReminderStage(days: 3, minutes: 1080),
        ReminderStage(days: 1), ReminderStage(days: 0, minutes: 480)
    ]
    @State private var rule: LedgerCustomSchedule? = LedgerCustomSchedule(kind: .dayInterval, interval: 28)

    var body: some View {
        Group {
            if feature == "family" {
                FamilySplitView(subscription: FamilySplitView.demo(sample))
            } else if feature == "widgets" {
                OrbitWidgetPreview(store: store)
            } else if feature == "cloud" {
                CloudCenterView(store: store)
            } else {
                LedgerSheetNavigation {
                    Group {
                        if feature == "stages" {
                            ReminderStagesEditor(days: $days, stages: $stages)
                        } else if feature == "cycle" {
                            CustomScheduleView(plan: sample, customSchedule: $rule)
                        } else if feature == "rates" {
                            RateOptionsView(store: store)
                        }
                    }
                }
            }
        }
        .ledgerSmokeVisibility(feature != "widgets" && feature != "family") { LedgerSimulatorSmoke.mark(feature) }
    }
}
#endif
