import Combine
import SwiftUI
import UIKit

@main
struct SubLedgerApp: App {
    @StateObject private var store = LedgerStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LedgerRootView(store: store)
                .onAppear(perform: store.refreshNotifications)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { store.refreshNotifications() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    store.refreshNotifications()
                }
        }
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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: LedgerStore
    @AppStorage("launchesOnCards") private var launchesOnCards = false
    @State private var selectedTab: LedgerTab = .home
    @State private var configuredLaunch = false
    @State private var sidebarOpen = true
    @State private var sheet: LedgerSheet?
    @State private var showingFilters = false

    private var showsSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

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

            if showsSidebar {
                HStack(spacing: 0) {
                    if sidebarOpen {
                        sidebar
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Rectangle()
                            .fill(LedgerPalette.divider)
                            .frame(width: 1)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            toggleSidebar()
                        } label: {
                            Image(systemName: "sidebar.left")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(LedgerPalette.accent)
                        .accessibilityLabel(Text(sidebarOpen ? "隐藏侧边栏" : "显示侧边栏"))
                        .padding(.leading, 14)
                        screen(selectedTab)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .accentColor(LedgerPalette.accent)
        .onAppear(perform: configureLaunch)
        .sheet(item: $sheet) { route in
            Group {
                switch route {
                case .subscription(let subscription, let renewalDate):
                    SubscriptionEditorView(
                        subscription: subscription,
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
                }
            }
            .accentColor(LedgerPalette.accent)
        }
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

    @ViewBuilder
    private func screen(_ tab: LedgerTab) -> some View {
        switch tab {
        case .home:
            FinanceOverviewView(
                snapshot: store.snapshot,
                onTimeline: { selectedTab = .calendar },
                onAdd: add,
                onPayments: { showPayments() }
            )
        case .overview:
            DashboardView(snapshot: store.snapshot, onAdd: add, onEdit: edit) {
                showingFilters = false
                selectedTab = .subscriptions
            }
        case .calendar:
            BillingCalendarView(
                snapshot: store.snapshot, onEdit: edit, onAdd: { add(renewingOn: $0) },
                onReview: { showLifecycle(for: $0, billingDate: $1) }
            )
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
                    onLifecycle: { showLifecycle(for: $0) }
                )
                .transition(.opacity)
            }
        case .settings:
            SettingsView(store: store, onEditBudget: { sheet = .budget($0) })
        }
    }

    private func add() {
        add(renewingOn: nil)
    }

    private func add(renewingOn date: Date?) {
        if store.loadError == nil { sheet = .subscription(nil, renewalDate: date) }
        else { selectedTab = .settings }
    }

    private func edit(_ subscription: Subscription) {
        sheet = .subscription(subscription, renewalDate: nil)
    }

    private func showPayments(for subscription: Subscription? = nil) {
        if store.loadError == nil { sheet = .payments(subscription) }
        else { selectedTab = .settings }
    }

    private func showLifecycle(for subscription: Subscription, billingDate: Date? = nil) {
        if store.loadError == nil { sheet = .lifecycle(subscription, billingDate: billingDate) }
        else { selectedTab = .settings }
    }

    private func configureLaunch() {
        guard !configuredLaunch else { return }
        configuredLaunch = true
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--lifecycle-smoke"),
           let sample = store.snapshot.subscriptions.first(where: { $0.lifecycle != nil }) {
            selectedTab = .subscriptions
            showLifecycle(for: sample)
            return
        }
        if arguments.contains("--cards-smoke") {
            selectedTab = .subscriptions
            return
        }
        #endif
        selectedTab = launchesOnCards ? .subscriptions : .home
    }

    private func toggleSidebar() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { sidebarOpen.toggle() }
    }

    private func showFilters(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            showingFilters = visible
        }
    }
}

private enum LedgerSheet: Identifiable {
    case subscription(Subscription?, renewalDate: Date?)
    case budget(String?)
    case payments(Subscription?)
    case lifecycle(Subscription, billingDate: Date?)

    var id: String {
        switch self {
        case .subscription(let subscription, _): return "subscription-\(subscription?.id.uuidString ?? "new")"
        case .budget(let code): return "budget-\(code ?? "default")"
        case .payments(let subscription): return "payments-\(subscription?.id.uuidString ?? "all")"
        case .lifecycle(let subscription, _): return "lifecycle-\(subscription.id.uuidString)"
        }
    }
}
