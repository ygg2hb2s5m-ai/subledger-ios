import Combine
import SwiftUI
#if !os(macOS)
import UIKit
#endif

@main
struct SubLedgerApp: App {
    #if DEBUG
    @StateObject private var store = LedgerStore(storage: LedgerSimulatorSmoke.storage)
    #else
    @StateObject private var store = LedgerStore()
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(LedgerLocalization.preferenceKey) private var preferredLanguage = ""
    @AppStorage(LedgerAppearance.preferenceKey) private var appearance = LedgerAppearance.system
    @State private var systemLocale = Locale.current

    var body: some Scene {
        let localization = LedgerLocalization.resolve(preference: preferredLanguage, systemLocale: systemLocale)
        WindowGroup("订阅账本") {
            LedgerRootView(store: store, language: localization.language)
                .environment(\.locale, localization.locale)
                .environment(\.calendar, localization.calendar)
                .environment(\.layoutDirection, localization.language.isRightToLeft ? .rightToLeft : .leftToRight)
                .preferredColorScheme(appearance.colorScheme)
                .onAppear(perform: refreshLocalServices)
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        systemLocale = .current
                        refreshLocalServices()
                    }
                }
                .onChange(of: localization.language) { _ in
                    store.refreshNotifications()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
                    systemLocale = .current
                }
                .onReceive(LedgerPlatform.dateChanges) { _ in
                    refreshLocalServices()
                }
        }
        #if os(macOS)
        .defaultSize(width: 1_200, height: 800)
        .commands {
            SidebarCommands()
            LedgerCommands(language: localization.language)
        }
        #endif
    }

    private func refreshLocalServices() {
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
        case .overview: return "chart.pie"
        case .calendar: return "calendar"
        case .subscriptions: return "rectangle.stack"
        case .settings: return "gearshape"
        }
    }
}

private struct LedgerRootView: View {
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Namespace private var compactNavigationSelection
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.sizeCategory) private var sizeCategory
    @ObservedObject var store: LedgerStore
    let language: LedgerLanguage
    @State private var selectedTab: LedgerTab
    @State private var selectedCard: Subscription.ID?
    @State private var insertedCardID: Subscription.ID?
    @State private var sidebarOpen = true
    @State private var sheet: LedgerSheet?
    @State private var showingFilters = false
    @State private var showingActions = false
    @State private var showingBills = false
    @State private var calendarFocusDate: Date?
    @State private var showingBackup = false
    @State private var actionError: LedgerActionError?
    #if DEBUG
    @State private var configuredLaunch = false
    @State private var launchedSheetSmoke = false

    private var verifiesSettings: Bool {
        let arguments = LedgerSimulatorSmoke.arguments
        return arguments.contains("--verify-smoke") && arguments.contains("--settings-smoke")
    }
    #endif

    init(store: LedgerStore, language: LedgerLanguage) {
        self.store = store
        self.language = language
        let preferences = UserDefaults.standard
        _selectedTab = State(initialValue: LedgerTab.launchPage(
            preference: preferences.string(forKey: LedgerTab.launchPreferenceKey) ?? "",
            legacyOpensCards: preferences.bool(forKey: LedgerTab.legacyLaunchPreferenceKey)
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
        .onChange(of: selectedTab) { tab in
            if tab != .calendar { calendarFocusDate = nil }
        }
        #if DEBUG
        .onAppear(perform: configureLaunch)
        #endif
        .sheet(item: $sheet) { route in
            Group {
                switch route {
                case .subscription(let subscription, let renewalDate, let copy):
                    SubscriptionEditorView(
                        subscription: subscription,
                        startsAsCopy: copy,
                        initialRenewalDate: renewalDate,
                        existingSubscriptions: store.snapshot.subscriptions,
                        onSave: saveSubscription,
                        onDelete: store.delete
                    )
                case .budget(let code):
                    BudgetEditorView(initialCode: code, store: store)
                case .payments(let selected):
                    PaymentHistoryView(
                        snapshot: store.snapshot, selected: selected,
                        onSave: store.savePayment, onDelete: store.deletePayment
                    )
                case .paymentEntry(let payment, let date):
                    LedgerSheetNavigation {
                        PaymentEntryView(
                            payment: payment, selected: nil, subscriptions: store.snapshot.subscriptions,
                            initialDate: date, showsCancel: true,
                            onSave: store.savePayment, onDelete: store.deletePayment
                        )
                    }
                case .lifecycle(let subscription, let billingDate):
                    LifecycleManagementView(
                        snapshot: store.snapshot, subscription: subscription,
                        onSave: store.saveLifecycle, onSaveReview: store.saveBillingReview,
                        onDeleteReview: store.deleteBillingReview, billingDate: billingDate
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

    @ViewBuilder
    private var workspace: some View {
        #if os(macOS)
        NavigationSplitView {
            List(selection: Binding<LedgerTab?>(
                get: { selectedTab },
                set: { if let tab = $0 { selectedTab = tab } }
            )) {
                Label(LedgerTab.home.title(in: language), systemImage: LedgerTab.home.symbol).tag(LedgerTab.home)
                Section("订阅管理") {
                    Label(LedgerTab.subscriptions.title(in: language), systemImage: LedgerTab.subscriptions.symbol).tag(LedgerTab.subscriptions)
                }
                Section("财务") {
                    Label(LedgerTab.calendar.title(in: language), systemImage: LedgerTab.calendar.symbol).tag(LedgerTab.calendar)
                    Label(LedgerTab.overview.title(in: language), systemImage: LedgerTab.overview.symbol).tag(LedgerTab.overview)
                }
                Section("系统") {
                    Label(LedgerTab.settings.title(in: language), systemImage: LedgerTab.settings.symbol).tag(LedgerTab.settings)
                }
            }
            .listStyle(SidebarListStyle())
            .navigationSplitViewColumnWidth(min: 200, ideal: 218, max: 260)
        } detail: {
            screen(selectedTab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(selectedTab.title(in: language))
        }
        .focusedSceneValue(\.ledgerActions, LedgerCommandActions(open: { selectedTab = $0 }, add: add))
        #else
        if UIDevice.current.userInterfaceIdiom == .pad {
            GeometryReader { bounds in
                let canShowSidebar = horizontalSizeClass == .regular && bounds.size.width >= 930
                let showSidebar = canShowSidebar && sidebarOpen
                HStack(spacing: 0) {
                    if showSidebar {
                        sidebar
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Rectangle()
                            .fill(LedgerPalette.divider)
                            .frame(width: 1)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if canShowSidebar {
                            Button(action: toggleSidebar) {
                                Image(systemName: "sidebar.left")
                                    .font(.body.weight(.semibold))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(LedgerCapsulePressStyle())
                            .ledgerCapsuleSurface(interactive: true)
                            .foregroundColor(LedgerPalette.accent)
                            .accessibilityLabel(Text(LocalizedStringKey(sidebarOpen ? "隐藏侧边栏" : "显示侧边栏")))
                            .padding(.leading, 14)
                        }
                        screen(selectedTab)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !canShowSidebar { tabletTabBar }
                    }
                }
            }
        } else {
            TabView(selection: $selectedTab) {
                ForEach(LedgerTab.allCases) { tab in
                    screen(tab)
                        .tabItem { Label(tab.title(in: language), systemImage: tab.symbol) }
                        .tag(tab)
                }
            }
        }
        #endif
    }

    #if !os(macOS)
    private var tabletTabBar: some View {
        HStack(spacing: 2) {
            ForEach(LedgerTab.allCases) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.90)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol).font(.body)
                        if !sizeCategory.isAccessibilityCategory {
                            Text(tab.title(in: language))
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.horizontal, 2)
                    .background(Group {
                        if selectedTab == tab {
                            Capsule().fill(LedgerPalette.accentFill)
                                .matchedGeometryEffect(id: "selected-compact-tab", in: compactNavigationSelection)
                                .transition(.identity)
                        }
                    })
                    .contentShape(Rectangle())
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .foregroundColor(selectedTab == tab ? LedgerPalette.accent : LedgerPalette.muted)
                .accessibilityLabel(Text(tab.title(in: language)))
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(maxWidth: 540)
        .ledgerCapsuleSurface()
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("订阅账本", systemImage: "rectangle.stack.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(LedgerPalette.ink)
                    .padding(.horizontal, 12)
                    .accessibilityAddTraits(.isHeader)

                sidebarItem(.home)
                sidebarGroup("订阅管理") { sidebarItem(.subscriptions) }
                sidebarGroup("财务") {
                    sidebarItem(.calendar)
                    sidebarItem(.overview)
                }
                sidebarGroup("系统") { sidebarItem(.settings) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 24)
        }
        .frame(width: 208)
        .background(LedgerPalette.panel.ignoresSafeArea(edges: .leading))
    }

    private func sidebarGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title))
                .font(.caption.weight(.semibold))
                .foregroundColor(LedgerPalette.muted)
                .padding(.horizontal, 12)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func sidebarItem(_ tab: LedgerTab) -> some View {
        Button { selectedTab = tab } label: {
            sidebarLabel(tab.titleKey, symbol: tab.symbol, selected: tab == selectedTab)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
    }

    private func sidebarLabel(_ title: String, symbol: String, selected: Bool) -> some View {
        Label(LocalizedStringKey(title), systemImage: symbol)
            .font(.body.weight(selected ? .semibold : .regular))
            .foregroundColor(selected ? LedgerPalette.accent : LedgerPalette.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(
                selected ? LedgerPalette.accentFill : Color.clear
            ))
            .contentShape(Rectangle())
    }
    #endif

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
                    onBudget: { sheet = .budget($0) },
                    onPayments: showCalendarPaymentHistory,
                    onActions: { showingActions = true },
                    actionBackupIssue: store.backupIssue
                )
                #if DEBUG
                .onAppear { LedgerSimulatorSmoke.mark("finance") }
                .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesLifecycle || LedgerSimulatorSmoke.verifiesAppearance,
                                       perform: launchSheetSmoke)
                #endif
            }
        case .overview:
            DashboardView(snapshot: store.snapshot, onAdd: add, onEdit: edit) {
                showingFilters = false
                selectedTab = .subscriptions
            }
            #if DEBUG
            .onAppear { LedgerSimulatorSmoke.mark("analytics") }
            #endif
        case .calendar:
            if showingBills {
                ExpectedBillsView(
                    snapshot: store.snapshot,
                    onReview: { showLifecycle(for: $0, billingDate: $1) },
                    onClose: { showingBills = false }
                )
                #if DEBUG
                .onAppear { LedgerSimulatorSmoke.mark("bills") }
                #endif
            } else {
                BillingCalendarView(
                    snapshot: store.snapshot, onEdit: edit, onAdd: { add(renewingOn: $0) },
                    onRecordPayment: { openCalendarPayment(on: $0) },
                    onEditPayment: { openCalendarPayment($0, on: $0.date) },
                    onPaymentHistory: { showPayments() },
                    onReview: { showLifecycle(for: $0, billingDate: $1) },
                    onBills: { showingBills = true },
                    focusDate: calendarFocusDate
                )
                #if DEBUG
                .onAppear { LedgerSimulatorSmoke.mark("calendar") }
                #endif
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
                    snapshot: store.snapshot,
                    onAdd: add,
                    onEdit: edit,
                    onMove: store.moveCard,
                    onArchive: store.setArchived,
                    onDelete: store.delete,
                    onSettings: {
                        showingBackup = false
                        selectedTab = .settings
                    },
                    onFilters: { showFilters(true) },
                    onPayments: { showPayments(for: $0) },
                    onLifecycle: { showLifecycle(for: $0) },
                    onCopy: { sheet = .subscription($0, renewalDate: nil, copy: true) },
                    onTheme: { sheet = .theme($0) },
                    onTracking: setTrackingPaused,
                    selection: $selectedCard,
                    onRestore: store.restoreDeletedSubscription,
                    insertedCardID: insertedCardID
                )
                .transition(.opacity)
            }
        case .settings:
            SettingsView(store: store, onEditBudget: { sheet = .budget($0) }, showBackup: $showingBackup)
            #if DEBUG
                .environment(\.sizeCategory, verifiesSettings ? .accessibilityExtraExtraExtraLarge : sizeCategory)
                .ledgerSmokeVisibility(verifiesSettings) { LedgerSimulatorSmoke.mark("settings") }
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

    private func add() {
        add(renewingOn: nil)
    }

    private func saveSubscription(_ record: Subscription) throws {
        let isNew = !store.snapshot.subscriptions.contains { $0.id == record.id }
        try store.save(record)
        if isNew && selectedTab == .subscriptions { insertedCardID = record.id }
    }

    private func add(renewingOn date: Date?) {
        if store.loadError == nil { sheet = .subscription(nil, renewalDate: date, copy: false) }
        else { selectedTab = .settings }
    }

    private func edit(_ subscription: Subscription) {
        sheet = .subscription(subscription, renewalDate: nil, copy: false)
    }

    private func showPayments(for subscription: Subscription? = nil) {
        if store.loadError == nil { sheet = .payments(subscription) }
        else { selectedTab = .settings }
    }

    private func openCalendar(on date: Date?) {
        showingBills = false
        calendarFocusDate = date
        selectedTab = .calendar
    }

    private func showCalendarPaymentHistory() {
        openCalendar(on: nil)
        showPayments()
    }

    private func openCalendarPayment(_ payment: LedgerPayment? = nil, on date: Date) {
        if store.loadError == nil { sheet = .paymentEntry(payment, date: date) }
        else { selectedTab = .settings }
    }

    private func showLifecycle(for subscription: Subscription, billingDate: Date? = nil) {
        if store.loadError == nil { sheet = .lifecycle(subscription, billingDate: billingDate) }
        else { selectedTab = .settings }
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
        if arguments.contains("--analytics-smoke") {
            selectedTab = .overview
            return
        }
        if verifiesSettings {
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
        if LedgerSimulatorSmoke.verifiesLifecycle || LedgerSimulatorSmoke.verifiesAppearance {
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
            if LedgerSimulatorSmoke.verifiesAppearance { sheet = .theme(sample) }
            else { showLifecycle(for: sample) }
        }
    }
    #endif

    private func toggleSidebar() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { sidebarOpen.toggle() }
    }

    private func showFilters(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            showingFilters = visible
        }
    }
}

private struct LedgerActionError: Identifiable {
    let id = UUID()
    let message: String
}

#if os(macOS)
private struct LedgerCommandActions {
    let open: (LedgerTab) -> Void
    let add: () -> Void
}

private struct LedgerCommandKey: FocusedValueKey {
    typealias Value = LedgerCommandActions
}

private extension FocusedValues {
    var ledgerActions: LedgerCommandActions? {
        get { self[LedgerCommandKey.self] }
        set { self[LedgerCommandKey.self] = newValue }
    }
}

private struct LedgerCommands: Commands {
    @FocusedValue(\.ledgerActions) private var actions
    let language: LedgerLanguage

    var body: some Commands {
        CommandMenu(LedgerLocalization.text("账本", language: language)) {
            Button(LedgerLocalization.text("新增订阅", language: language)) { actions?.add() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Divider()
            tabCommand(.home, key: "1")
            tabCommand(.subscriptions, key: "2")
            tabCommand(.calendar, key: "3")
            tabCommand(.overview, key: "4")
            tabCommand(.settings, key: "5")
        }
    }

    private func tabCommand(_ tab: LedgerTab, key: KeyEquivalent) -> some View {
        Button(tab.title(in: language)) { actions?.open(tab) }
            .keyboardShortcut(key)
            .disabled(actions == nil)
    }
}
#endif

private enum LedgerSheet: Identifiable {
    case subscription(Subscription?, renewalDate: Date?, copy: Bool)
    case budget(String?)
    case payments(Subscription?)
    case paymentEntry(LedgerPayment?, date: Date)
    case lifecycle(Subscription, billingDate: Date?)
    case theme(Subscription)

    var id: String {
        switch self {
        case .subscription(let subscription, _, let copy):
            return "\(copy ? "copy" : "subscription")-\(subscription?.id.uuidString ?? "new")"
        case .budget(let code): return "budget-\(code ?? "default")"
        case .payments(let subscription): return "payments-\(subscription?.id.uuidString ?? "all")"
        case .paymentEntry(let payment, _): return "payment-entry-\(payment?.id.uuidString ?? "new")"
        case .lifecycle(let subscription, _): return "lifecycle-\(subscription.id.uuidString)"
        case .theme(let subscription): return "theme-\(subscription.id.uuidString)"
        }
    }
}
