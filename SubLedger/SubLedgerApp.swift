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
    case subscriptions, calendar, overview, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: return "支出"
        case .calendar: return "日历"
        case .subscriptions: return "卡片"
        case .settings: return "设置"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "chart.bar"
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
    @State private var selectedTab: LedgerTab = .subscriptions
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
                    sidebar
                    Rectangle()
                        .fill(LedgerPalette.divider)
                        .frame(width: 1)
                        .accessibilityHidden(true)
                    screen(selectedTab)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                }
            }
            .accentColor(LedgerPalette.accent)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("订阅账本", systemImage: "arrow.triangle.2.circlepath")
                .font(.title2.weight(.semibold))
                .foregroundColor(LedgerPalette.ink)
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
                .accessibilityAddTraits(.isHeader)

            ForEach(LedgerTab.allCases) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    Label(tab.title, systemImage: tab.symbol)
                        .font(.body.weight(selectedTab == tab ? .semibold : .regular))
                        .foregroundColor(selectedTab == tab ? LedgerPalette.accent : LedgerPalette.muted)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(
                            selectedTab == tab ? LedgerPalette.accent.opacity(0.12) : Color.clear
                        ))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 34)
        .frame(width: 208)
        .background(LedgerPalette.panel.ignoresSafeArea(edges: .leading))
    }

    @ViewBuilder
    private func screen(_ tab: LedgerTab) -> some View {
        switch tab {
        case .overview:
            DashboardView(snapshot: store.snapshot, onAdd: add, onEdit: edit) {
                showingFilters = false
                selectedTab = .subscriptions
            }
        case .calendar:
            BillingCalendarView(snapshot: store.snapshot, onEdit: edit) { date in
                add(renewingOn: date)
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
                    onFilters: { showFilters(true) }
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

    private func showFilters(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            showingFilters = visible
        }
    }
}

private enum LedgerSheet: Identifiable {
    case subscription(Subscription?, renewalDate: Date?)
    case budget(String?)

    var id: String {
        switch self {
        case .subscription(let subscription, _): return "subscription-\(subscription?.id.uuidString ?? "new")"
        case .budget(let code): return "budget-\(code ?? "default")"
        }
    }
}
