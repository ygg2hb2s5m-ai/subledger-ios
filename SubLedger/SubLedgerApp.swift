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

    var body: some Scene {
        WindowGroup("订阅账本") {
            LedgerRootView(store: store)
                .onAppear(perform: refreshLocalServices)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { refreshLocalServices() }
                }
                .onReceive(LedgerPlatform.dateChanges) { _ in
                    refreshLocalServices()
                }
        }
        #if os(macOS)
        .defaultSize(width: 1_200, height: 800)
        .commands {
            SidebarCommands()
            LedgerCommands()
        }
        #endif
    }

    private func refreshLocalServices() {
        store.refreshNotifications()
        store.refreshAutomaticBackups()
    }
}

private enum LedgerTab: String, CaseIterable, Identifiable {
    case home, subscriptions, calendar, overview, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .home: return "概览"
        case .overview: return "分析"
        case .calendar: return "日历"
        case .subscriptions: return "订阅"
        case .settings: return "设置"
        }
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
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: LedgerStore
    @AppStorage("launchesOnCards") private var launchesOnCards = false
    @State private var selectedTab: LedgerTab = .home
    @State private var selectedCard: Subscription.ID?
    @State private var configuredLaunch = false
    @State private var sidebarOpen = true
    @State private var sheet: LedgerSheet?
    @State private var showingFilters = false
    @State private var showingActions = false
    @State private var showingBills = false
    @State private var showingBackup = false
    @State private var actionError: LedgerActionError?
    #if DEBUG
    @State private var launchedLifecycleSmoke = false
    #endif

    var body: some View {
        VStack(spacing: 0) {
            if store.loadError != nil {
                Button {
                    selectedTab = .settings
                } label: {
                    Label("账本暂时无法读取 · 前往设置", systemImage: "exclamationmark.circle")
                        .font(.footnote.weight(.semibold))
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(LedgerPalette.panel)
                }
                .buttonStyle(PlainButtonStyle())
            }

            workspace
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .accentColor(LedgerPalette.accent)
        .onAppear(perform: configureLaunch)
        .sheet(item: $sheet) { route in
            Group {
                switch route {
                case .subscription(let subscription, let renewalDate, let copy):
                    SubscriptionEditorView(
                        subscription: subscription,
                        startsAsCopy: copy,
                        initialRenewalDate: renewalDate,
                        existingSubscriptions: store.snapshot.subscriptions,
                        onSave: store.save,
                        onDelete: store.delete
                    )
                case .budget(let code):
                    BudgetEditorView(initialCode: code, store: store)
                case .payments(let selected):
                    PaymentHistoryView(
                        snapshot: store.snapshot, selected: selected,
                        onSave: store.savePayment, onDelete: store.deletePayment
                    )
                case .lifecycle(let subscription, let billingDate):
                    LifecycleManagementView(
                        snapshot: store.snapshot, subscription: subscription,
                        onSave: store.saveLifecycle, onSaveReview: store.saveBillingReview,
                        onDeleteReview: store.deleteBillingReview, billingDate: billingDate
                    )
                    #if DEBUG
                    .ledgerLifecycleSmokeVisibility {
                        LedgerSimulatorSmoke.mark("lifecycle", subscriptionID: subscription.id)
                    }
                    #endif
                case .theme(let subscription):
                    LedgerCardThemePicker(subscription: subscription, snapshot: store.snapshot) { theme in
                        try store.setCardTheme(subscription.id, theme)
                    }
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
                Label(LedgerTab.home.title, systemImage: LedgerTab.home.symbol).tag(LedgerTab.home)
                Section("订阅管理") {
                    Label(LedgerTab.subscriptions.title, systemImage: LedgerTab.subscriptions.symbol).tag(LedgerTab.subscriptions)
                }
                Section("财务") {
                    Label(LedgerTab.calendar.title, systemImage: LedgerTab.calendar.symbol).tag(LedgerTab.calendar)
                    Label(LedgerTab.overview.title, systemImage: LedgerTab.overview.symbol).tag(LedgerTab.overview)
                    Button { showPayments() } label: { Label("支付记录", systemImage: "list.bullet.rectangle") }
                        .buttonStyle(PlainButtonStyle())
                }
                Section("系统") {
                    Label(LedgerTab.settings.title, systemImage: LedgerTab.settings.symbol).tag(LedgerTab.settings)
                }
            }
            .listStyle(SidebarListStyle())
            .navigationSplitViewColumnWidth(min: 200, ideal: 218, max: 260)
        } detail: {
            screen(selectedTab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(selectedTab.title)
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
                            .buttonStyle(PlainButtonStyle())
                            .foregroundColor(LedgerPalette.accent)
                            .accessibilityLabel(Text(sidebarOpen ? "隐藏侧边栏" : "显示侧边栏"))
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
                        .tabItem { Label(tab.title, systemImage: tab.symbol) }
                        .tag(tab)
                }
            }
        }
        #endif
    }

    #if !os(macOS)
    private var tabletTabBar: some View {
        HStack(spacing: 0) {
            ForEach(LedgerTab.allCases) { tab in
                Button { selectedTab = tab } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol).font(.body)
                        Text(tab.title).font(.caption2.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 49)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .foregroundColor(selectedTab == tab ? LedgerPalette.accent : LedgerPalette.muted)
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .background(LedgerPalette.panel.ignoresSafeArea(edges: .bottom))
        .overlay(Divider(), alignment: .top)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("订阅账本", systemImage: "arrow.triangle.2.circlepath")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(LedgerPalette.ink)
                    .padding(.horizontal, 12)
                    .accessibilityAddTraits(.isHeader)

                sidebarItem(.home)
                sidebarGroup("订阅管理") { sidebarItem(.subscriptions) }
                sidebarGroup("财务") {
                    sidebarItem(.calendar)
                    sidebarItem(.overview)
                    Button { sheet = .payments(nil) } label: {
                        sidebarLabel("支付记录", symbol: "list.bullet.rectangle", selected: false)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(store.loadError != nil)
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
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(LedgerPalette.muted)
                .padding(.horizontal, 12)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func sidebarItem(_ tab: LedgerTab) -> some View {
        Button { selectedTab = tab } label: {
            sidebarLabel(tab.title, symbol: tab.symbol, selected: tab == selectedTab)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
    }

    private func sidebarLabel(_ title: String, symbol: String, selected: Bool) -> some View {
        Label(title, systemImage: symbol)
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
                    onTimeline: { selectedTab = .calendar },
                    onAdd: add,
                    onPayments: { showPayments() },
                    onActions: { showingActions = true },
                    actionBackupIssue: store.backupIssue
                )
                #if DEBUG
                .onAppear { LedgerSimulatorSmoke.mark("finance") }
                .ledgerLifecycleSmokeVisibility(launchLifecycleSmoke)
                #endif
            }
        case .overview:
            DashboardView(snapshot: store.snapshot, onAdd: add, onEdit: edit) {
                showingFilters = false
                selectedTab = .subscriptions
            }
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
                    onReview: { showLifecycle(for: $0, billingDate: $1) },
                    onBills: { showingBills = true }
                )
            }
        case .subscriptions:
            if showingFilters {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        showFilters(false)
                    } label: {
                        Label("返回卡片", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .padding(.horizontal, 20)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .foregroundColor(LedgerPalette.accent)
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
                    onFilters: { showFilters(true) },
                    onPayments: { showPayments(for: $0) },
                    onLifecycle: { showLifecycle(for: $0) },
                    onCopy: { sheet = .subscription($0, renewalDate: nil, copy: true) },
                    onTheme: { sheet = .theme($0) },
                    onTracking: setTrackingPaused,
                    selection: $selectedCard
                )
                .transition(.opacity)
            }
        case .settings:
            SettingsView(store: store, onEditBudget: { sheet = .budget($0) }, showBackup: $showingBackup)
        }
    }

    private func returnButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "chevron.left")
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

    private func configureLaunch() {
        guard !configuredLaunch else { return }
        configuredLaunch = true
        #if DEBUG
        let arguments = LedgerSimulatorSmoke.arguments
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
        if arguments.contains("--backup-smoke") {
            showingBackup = true
            selectedTab = .settings
            return
        }
        if LedgerSimulatorSmoke.verifiesLifecycle {
            selectedTab = .home
            return
        }
        if arguments.contains("--cards-smoke") || arguments.contains("--detail-smoke") {
            selectedTab = .subscriptions
            return
        }
        #endif
        selectedTab = launchesOnCards ? .subscriptions : .home
    }

    #if DEBUG
    private func launchLifecycleSmoke() {
        guard !launchedLifecycleSmoke,
              let sample = store.snapshot.subscriptions.first(where: { $0.lifecycle != nil }) else { return }
        launchedLifecycleSmoke = true
        DispatchQueue.main.async { showLifecycle(for: sample) }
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

private struct LedgerCardThemePicker: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var selected: SubscriptionCategory?
    @State private var actionError: LedgerActionError?
    let subscription: Subscription
    let snapshot: LedgerSnapshot
    let onSave: (SubscriptionCategory?) throws -> Void

    init(subscription: Subscription, snapshot: LedgerSnapshot, onSave: @escaping (SubscriptionCategory?) throws -> Void) {
        self.subscription = subscription
        self.snapshot = snapshot
        self.onSave = onSave
        _selected = State(initialValue: subscription.cardTheme)
    }

    var body: some View {
        LedgerSheetNavigation {
            ScrollView {
                VStack(spacing: 24) {
                    SubscriptionCardFace(subscription: preview, presentation: cardPresentation)
                        .frame(height: 206)
                    Picker("主题", selection: $selected) {
                        Text("跟随分类").tag(nil as SubscriptionCategory?)
                        ForEach(SubscriptionCategory.allCases) { theme in
                            Text(theme.title).tag(Optional(theme))
                        }
                    }
                    .pickerStyle(MenuPickerStyle())
                }
                .frame(maxWidth: 360)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(LedgerPalette.canvas)
            .navigationTitle("修改卡片主题")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(selected == subscription.cardTheme)
                }
            }
            .alert(item: $actionError) { issue in
                Alert(title: Text("无法保存主题"), message: Text(issue.message), dismissButton: .default(Text("好")))
            }
        }
    }

    private var preview: Subscription {
        var card = subscription
        card.cardTheme = selected
        return card
    }

    private var cardPresentation: SubscriptionPresentation {
        SubscriptionPresentation(state: LedgerAnalytics.lifecycleState(for: subscription, in: snapshot), today: Date())
    }

    private func save() {
        do {
            try onSave(selected)
            presentationMode.wrappedValue.dismiss()
        } catch {
            actionError = LedgerActionError(message: error.localizedDescription)
        }
    }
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

    var body: some Commands {
        CommandMenu("账本") {
            Button("新增订阅") { actions?.add() }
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
        Button(tab.title) { actions?.open(tab) }
            .keyboardShortcut(key)
            .disabled(actions == nil)
    }
}
#endif

private enum LedgerSheet: Identifiable {
    case subscription(Subscription?, renewalDate: Date?, copy: Bool)
    case budget(String?)
    case payments(Subscription?)
    case lifecycle(Subscription, billingDate: Date?)
    case theme(Subscription)

    var id: String {
        switch self {
        case .subscription(let subscription, _, let copy):
            return "\(copy ? "copy" : "subscription")-\(subscription?.id.uuidString ?? "new")"
        case .budget(let code): return "budget-\(code ?? "default")"
        case .payments(let subscription): return "payments-\(subscription?.id.uuidString ?? "all")"
        case .lifecycle(let subscription, _): return "lifecycle-\(subscription.id.uuidString)"
        case .theme(let subscription): return "theme-\(subscription.id.uuidString)"
        }
    }
}
