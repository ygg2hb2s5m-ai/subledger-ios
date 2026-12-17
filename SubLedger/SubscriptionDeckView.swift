import Combine
import QuartzCore
import UIKit
import SwiftUI

@MainActor struct SubscriptionDeckView: View {
    let snapshot: LedgerSnapshot
    let onAdd: () -> Void
    let onAddCover: (String) -> Void
    let onGallery: () -> Void
    let onServices: () -> Void
    let onAdvisor: () -> Void
    let onBatch: () -> Void
    let onRestoreBackup: () -> Void
    let onEdit: (Subscription) -> Void
    let onMove: (UUID, UUID, [UUID]?) throws -> Void
    let onArchive: (UUID, Bool) throws -> Void
    let onDelete: (UUID) throws -> Void
    let onSettings: () -> Void
    let onCalendar: (Date) -> Void
    let onRecordCharge: (CalendarPaymentDraft) -> Void
    let onOverview: () -> Void
    let onRenewalMap: () -> Void
    var onFilters: (() -> Void)? = nil
    var onPayments: ((Subscription) -> Void)? = nil
    var onLifecycle: ((Subscription) -> Void)? = nil
    var onCopy: ((Subscription) -> Void)? = nil
    var onTheme: ((Subscription) -> Void)? = nil
    var onTracking: ((Subscription, Bool) -> Void)? = nil
    var selection: Binding<UUID?>? = nil
    var onRestore: ((UUID) throws -> Void)? = nil
    var insertedCardID: UUID? = nil
    var canReceiveReminders: Bool? = nil
    var notificationPlan: RenewalNotifications.PlanStatus? = nil
    var opening: LedgerLaunchTargets? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.displayScale) private var displayScale
    @EnvironmentObject private var rateBook: LedgerRateBook
    @Environment(\.overviewCurrency) private var overviewCurrency
    @AppStorage(LedgerCurrencyPreferences.cardConversionKey) private var showConversion = true
    @Namespace private var faceGeometry
    @AppStorage("subscriptionDeckDensity") private var densityRaw = DeckDensity.standard.rawValue
    @AppStorage("cardHaptics") private var haptics = true
    @AppStorage("cardSounds") private var sounds = false
    @AppStorage("cardReduceOnLowPower") private var reduceOnLowPower = true
    @AppStorage("cardDynamicBackgrounds") private var dynamicBackgrounds = true
    @AppStorage("cardDeleteEffect") private var deletionStyleRaw = LedgerCardShredStyle.shred.rawValue
    @AppStorage("cardAnimationSpeed") private var animationSpeed = "standard"
    @StateObject private var timelineCache = DeckTimelineCache()
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""
    @AppStorage("orbitAutomaticOrder") private var automaticOrder = true
    @AppStorage("orbitArchiveOrder") private var archiveOrder = true
    @State private var spotlight: UUID?
    @State private var detailReplay = 0
    // Only the moving layers observe presentation frames. The deck and
    // ledger never need to be projected again on every display-link tick.
    @State private var detailMotion = DeckDetailMotion()
    @State private var coverCue: OrbitCue = .arrive
    @SceneStorage("subscriptionDeckArchive") private var showsArchive = false
    @State private var query = ""
    @State private var showsSearch = false
    @State private var today = Date()
    @State private var localSelection: UUID?
    @State private var interaction = DeckInteraction.stacked
    @State private var transitionNumber: CGFloat = 0
    @State private var detailChromeVisible = false
    @State private var returningHero: UUID?
    @State private var compactDetailID: UUID?
    @State private var visibleSelectionSlot: UUID?
    @State private var revealDetailWork: DispatchWorkItem?
    @State private var finishSelectionWork: DispatchWorkItem?
    @State private var reorderFocus: UUID?
    @State private var lift: DeckLift?
    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var snapshotFrame: DeckSnapshotFrame?
    @State private var deckViewport = CGRect.zero
    @State private var reorderPresentations: [UUID: SubscriptionPresentation] = [:]
    @GestureState private var draggingCard = false
    @GestureState private var draggingDetail = false
    @State private var alert: DeckAlert?
    @State private var pendingDelete: UUID?
    @State private var deletion: DeckDeletion?
    @State private var undo: DeckUndo?
    @State private var undoExpiration: DispatchWorkItem?
    @State private var insertionHighlight: UUID?
    @State private var lastHandledInsertion: UUID?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    #if DEBUG
    @State private var selectedSmokeDetail = false
    @State private var startedSmokeDeletion = false
    #endif

    private static let deckSpace = "subscription-deck-canvas"

    private var expandedID: UUID? {
        if let selection = selection { return selection.wrappedValue }
        return localSelection
    }

    private var density: DeckDensity { DeckDensity(rawValue: densityRaw) ?? .standard }
    private var timeline: OrbitTimeline { timelineCache.value(for: snapshot, today: today) }
    private var dateOrder: Bool { showsArchive ? archiveOrder : automaticOrder }

    private func setDateOrder(_ value: Bool) {
        if showsArchive { archiveOrder = value } else { automaticOrder = value }
    }

    private var limitsMotion: Bool { reduceMotion || (reduceOnLowPower && lowPower) }
    private var allowsMotion: Bool { !limitsMotion && scenePhase == .active }
    private var allowsCoverMotion: Bool {
        dynamicBackgrounds && allowsMotion && opening == nil && deletion == nil && lift == nil && reorderFocus == nil
    }
    private var deletionStyle: LedgerCardShredStyle {
        let style = LedgerCardShredStyle(rawValue: deletionStyleRaw) ?? .shred
        return style != .none && limitsMotion ? .fade : style
    }
    private var speedFactor: Double { animationSpeed == "simple" ? 0.80 : (animationSpeed == "immersive" ? 1.14 : 1) }
    private var transitionAnimation: Animation? {
        let response = 0.34
        return limitsMotion ? nil : .interactiveSpring(response: response * speedFactor, dampingFraction: 0.93,
                                                         blendDuration: 0.055)
    }

    var body: some View {
        let base = cards
        let order = base.map(\.id)
        return GeometryReader { proxy in
            content(width: proxy.size.width, base: base, order: order)
        }
        .background(LedgerCanvas(surface: .deck, glow: tint(for: focusedCard(in: base))).ignoresSafeArea())
        .background(DeckMotionAnchor(motion: detailMotion).allowsHitTesting(false))
        .modifier(DeckAnimationObserver(value: transitionNumber, complete: finishTransition))
        .onAppear {
            today = Date()
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            highlightInsertion(insertedCardID)
            reconcileSelection(expandedID)
        }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                today = Date()
            } else {
                restoreTransientGestures()
                lift = nil
                clearDeletionEffect()
                finishTransition(transitionNumber)
            }
        }
        .onChange(of: limitsMotion) { limited in
            if limited {
                detailMotion.reset()
                clearDeletionEffect()
                lift = nil
                finishTransition(transitionNumber)
            }
        }
        .onChange(of: insertedCardID) { id in highlightInsertion(id) }
        .onChange(of: order) { ids in
            if let expandedID = expandedID, !ids.contains(expandedID) { setExpanded(nil) }
            if let lift = lift, !lift.acceptsOrder(ids) { self.lift = nil }
            if let focused = reorderFocus, !ids.contains(focused) { exitReordering() }
        }
        .onChange(of: query) { _ in
            exitReordering()
            clearDeletionEffect()
        }
        .onChange(of: expandedID) { id in reconcileSelection(id) }
        .onChange(of: draggingCard) { active in
            if !active, let token = lift?.token {
                DispatchQueue.main.async {
                    if !draggingCard && lift?.token == token { cancelLift() }
                }
            }
        }
        .onChange(of: draggingDetail) { active in
            // SwiftUI resets GestureState on cancellation and sometimes
            // just before onEnded. Don't discard an actual release velocity.
            if !active {
                DispatchQueue.main.async {
                    if !draggingDetail { detailMotion.cancelContact(speedFactor: speedFactor) }
                }
            }
        }
        .onDisappear {
            cancelSelectionWork()
            lift = nil
            interaction = expandedID.map(DeckInteraction.expanded) ?? .stacked
            detailChromeVisible = expandedID != nil
            returningHero = nil
            detailMotion.reset()
            clearDeletionEffect()
            undoExpiration?.cancel()
            undoExpiration = nil
            undo = nil
        }
        .alert(item: $alert, content: makeAlert)
    }

    private var cards: [Subscription] {
        let tokens = searchTokens
        let projection = timeline
        let filtered = snapshot.subscriptions.filter { subscription in
            guard subscription.isArchived == showsArchive else { return false }
            guard !tokens.isEmpty else { return true }
            let state = projection.states[subscription.id] ?? LedgerAnalytics.lifecycleState(for: subscription, in: snapshot, on: today)
            let fields = [subscription.name, subscription.notes, subscription.currencyCode, subscription.managementURL,
                          subscription.category.title, subscription.status.title, state.phase.title, state.primaryTitle,
                          state.renewalMode.title, state.billing?.state.title ?? "", subscription.billingCycleTitle,
                          subscription.planName ?? "", subscription.paymentMethod ?? ""]
            return tokens.allSatisfy { token in fields.contains { $0.localizedStandardContains(token) } }
        }
        return dateOrder ? projection.ordered(filtered) : filtered
    }

    private var searchTokens: [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private var canReorder: Bool {
        expandedID == nil && searchTokens.isEmpty
    }

    private func content(width: CGFloat, base: [Subscription], order: [UUID]) -> some View {
        let visible = cardsHoldingDeletionSlot(previewCards(base, order: order))
        let expanded = base.first { $0.id == expandedID }
        let deckMetrics = DeckMetrics(width: width, sizeCategory: sizeCategory, density: density, isTimeline: true)
        let detailMetrics = DeckMetrics(width: width, sizeCategory: sizeCategory)
        let focusedDeletion = deletion?.style == .shred
        let departing = interaction.departingSelection.flatMap { id in base.first { $0.id == id } }
        let deckOpacity = deletion?.holdsSeat == true && !focusedDeletion && !limitsMotion ? 0.89 : 1

        return ZStack(alignment: .top) {
            deckPage(visible, base: base, order: order, metrics: deckMetrics)
                .modifier(DeckBackdropMotion(motion: detailMotion, visible: expanded == nil, opacity: deckOpacity))
                .allowsHitTesting(expanded == nil && !focusedDeletion)
                .accessibilityHidden(expanded != nil || focusedDeletion)

            if let record = expanded ?? departing {
                let presented = expanded != nil
                let pages = DeckPages(records: base, selected: record.id, rtl: layoutDirection == .rightToLeft)
                detailPage(record, pages: pages, metrics: detailMetrics, presented: presented)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .modifier(DeckPullMotion(motion: detailMotion))
                    .allowsHitTesting((presented || returningHero == record.id) && !focusedDeletion)
                    .accessibilityHidden(!presented || focusedDeletion)
                    .zIndex(1)
                    .transition(.identity)
            }
            if expanded == nil, departing == nil, let lift = lift, let record = base.first(where: { $0.id == lift.source }) {
                floatingCard(record, lift: lift, metrics: deckMetrics)
                    .zIndex(2)
            }
            if let deletion = deletion {
                LedgerCardShredView(snapshot: deletion.snapshot, cardFrame: deletion.frame, style: deletion.style,
                                    profile: deletion.profile, duration: deletion.duration, sound: sounds,
                                    onCut: { releaseDeletionSeat(deletion.token) }, onComplete: { finishDeletion(deletion.token) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(deletion.token)
                    .zIndex(3)
            }
            if expanded == nil, departing == nil, let undo = undo, onRestore != nil {
                undoBanner(undo)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(4)
            }
        }
        .coordinateSpace(name: Self.deckSpace)
        .onPreferenceChange(DeckCardFrames.self) { cardFrames = $0 }
        .onPreferenceChange(DeckVisibleSelection.self) { visibleSelectionSlot = $0 }
        .onPreferenceChange(DeckSnapshotLocation.self) { snapshotFrame = $0 }
        .onPreferenceChange(DeckViewportFrame.self) { deckViewport = $0 }
        .onChange(of: width) { _ in
            restoreTransientGestures()
            lift = nil
            clearDeletionEffect()
            finishTransition(transitionNumber)
        }
        .onAppear { configureSmoke(visible: base) }
    }

    private func deckPage(_ visible: [Subscription], base: [Subscription], order: [UUID], metrics: DeckMetrics) -> some View {
        let hero = focusedCard(in: visible)
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(base)
                    if visible.isEmpty && snapshot.subscriptions.isEmpty && !showsArchive && !showsSearch && searchTokens.isEmpty {
                        OrbitCoverGallery(onAdd: onAddCover, onRestore: onRestoreBackup, onServices: onServices)
                    } else if visible.isEmpty {
                        emptyState
                    } else {
                        LazyVStack(spacing: metrics.rowSpacing) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, record in
                                timelineRow(record, index: index, heroID: hero?.id,
                                            visible: visible, order: order, metrics: metrics)
                                    .id(record.id)
                                    .transition(cardTransition)
                            }
                        }
                    }
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, metrics.gutter)
                .padding(.top, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            // Scroll after the insertion has selected the right deck and
            // cleared the search, so the lazy stack contains the new row.
            .onChange(of: lastHandledInsertion) { id in
                guard let id = id, order.contains(id) else { return }
                withAnimation(transitionAnimation) { reader.scrollTo(id, anchor: .center) }
            }
            .onChange(of: expandedID) { id in
                // Keep the return destination mounted after paging through details.
                if let id = id, order.contains(id), id != visibleSelectionSlot {
                    reader.scrollTo(id)
                }
            }
            .background(GeometryReader { geometry in
                Color.clear.preference(key: DeckViewportFrame.self, value: geometry.frame(in: .named(Self.deckSpace)))
            })
        }
    }

    private func focusedCard(in records: [Subscription]) -> Subscription? {
        let focus = expandedID ?? spotlight
        return records.first { $0.id == focus } ?? records.first
    }

    private func dissolveProfile(for record: Subscription) -> OrbitDissolve {
        guard record.appearance?.imageData == nil else { return .rings }
        return CardBackgroundCatalog.resolved(appearance: record.appearance, defaultID: defaultPreset,
                                              category: record.cardTheme ?? record.category).dissolveProfile
    }

    private func tint(for record: Subscription?) -> Color {
        guard let record = record else { return LedgerPalette.rgb(0xFFD197) }
        return CardBackgroundCatalog.resolved(appearance: record.appearance, defaultID: defaultPreset,
                                              category: record.cardTheme ?? record.category).orbitAccent
    }

    private func detailTint(for record: Subscription) -> Color {
        record.appearance?.ambientColor ?? tint(for: record)
    }

    private func focusCard(_ id: UUID, cue: OrbitCue = .select) {
        guard expandedID == nil, lift == nil, reorderFocus == nil, spotlight != id else { return }
        var animation = transitionAnimation
        #if DEBUG && targetEnvironment(simulator)
        if LedgerSimulatorSmoke.arguments.contains("--verify-smoke"),
           LedgerSimulatorSmoke.arguments.contains("--corner-swipe-smoke") {
            // Keep the real height transfer in flight long enough for simctl
            // to take a still, including on a contended CI host.
            animation = .timingCurve(0.08, 0.86, 0.92, 0.14, duration: 48)
        }
        #endif
        withAnimation(animation) {
            coverCue = cue
            spotlight = id
        }
        selectionFeedback()
    }

    private func timelineRow(_ record: Subscription, index: Int, heroID: UUID?, visible: [Subscription],
                             order: [UUID], metrics: DeckMetrics) -> some View {
        let focused = heroID == record.id
        let clipped = metrics.usesProportionalFace && !focused
        let display = presentation(for: record)
        let day = display.state.focusDate
        let holdsSeat = deletion?.record.id == record.id && deletion?.holdsSeat == true && !order.contains(record.id)
        return HStack(alignment: .top, spacing: metrics.railGap) {
            if !sizeCategory.isAccessibilityCategory {
                dateRail(for: day, record: record, index: index, visible: visible, active: focused, metrics: metrics)
                    .frame(width: metrics.rail)
            }
            if holdsSeat {
                Color.clear.frame(height: clipped ? metrics.stripHeight : metrics.faceHeight)
            } else {
                deckCard(record, display: display, hero: focused, clipped: clipped, order: order, metrics: metrics)
                    .background(Group {
                        if let opening = opening, focused, expandedID == nil {
                            LedgerLaunchAnchor(targets: opening, role: .card)
                        }
                    })
            }
        }
        .background(railConnector(first: index == 0, last: index == visible.count - 1, active: focused,
                                  color: tint(for: record), metrics: metrics), alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func railConnector(first: Bool, last: Bool, active: Bool, color: Color, metrics: DeckMetrics) -> some View {
        if !sizeCategory.isAccessibilityCategory {
            let axis = active ? CGFloat(40) : metrics.stripHeight / 2
            VStack(spacing: 0) {
                Rectangle().fill(first ? Color.clear : LedgerPalette.divider)
                    .frame(width: 1, height: max(0, axis - 29))
                Color.clear.frame(width: 1, height: 58)
                if !last || active {
                    LinearGradient(gradient: Gradient(colors: [active ? color.opacity(0.72) : LedgerPalette.divider,
                                                                last ? Color.clear : LedgerPalette.divider]),
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: 1)
                        .overlay(Group {
                            if active {
                                Circle().fill(color).frame(width: 7, height: 7)
                                    .background(Group {
                                        if let opening = opening {
                                            LedgerLaunchAnchor(targets: opening, role: .pin)
                                        }
                                    })
                                    .shadow(color: color, radius: 5).offset(y: 11)
                            }
                        }, alignment: .top)
                        .padding(.bottom, last ? 0 : -metrics.rowSpacing)
                }
                if last && !active { Spacer(minLength: 0) }
            }
            .frame(width: metrics.rail)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func dateRail(for date: Date?, record: Subscription, index: Int, visible: [Subscription],
                          active: Bool, metrics: DeckMetrics) -> some View {
        let color = colorScheme == .dark ? tint(for: record) : LedgerPalette.accent
        let label = date.map { LedgerLocalization.date($0, dateStyle: .full) } ?? record.status.title
        let action = date == nil ? LedgerLocalization.text("查看订阅详情") : LedgerLocalization.text("查看日历")
        let step = metrics.stripHeight + metrics.rowSpacing
        return Button {
            if let date = date { onCalendar(date) }
            else { setExpanded(record.id) }
        } label: {
            VStack(spacing: 2) {
                if let date = date {
                    Text(verbatim: LedgerLocalization.date(date, template: "dd"))
                        .font(.system(size: metrics.rail < 44 ? 21 : 24, weight: .medium).monospacedDigit())
                        .foregroundColor(active ? color : LedgerPalette.ink)
                    Text(verbatim: railCaption(date))
                        .font(.caption.weight(.medium))
                        .foregroundColor(active ? color : LedgerPalette.muted)
                } else {
                    Image(systemName: "minus").foregroundColor(LedgerPalette.muted)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: metrics.rail, height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .padding(.top, (active ? 40 : metrics.stripHeight / 2) - 24)
        .accessibilityLabel(Text(label + ", " + action))
        .accessibilityHint(Text("轻点日期查看当天账单，在日期上滑动可切换卡片。"))
        .disabled(reorderFocus != nil)
        .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                let target = MotionPhysics.railTarget(index: index, count: visible.count, step: step,
                                                      y: value.translation.height, predicted: nil)
                if visible.indices.contains(target) { focusCard(visible[target].id, cue: .transfer) }
            }
            .onEnded { value in
                let target = MotionPhysics.railTarget(index: index, count: visible.count, step: step,
                                                      y: value.translation.height,
                                                      predicted: allowsMotion ? value.predictedEndTranslation.height : nil)
                if visible.indices.contains(target) { focusCard(visible[target].id, cue: .transfer) }
            })
    }

    private func railCaption(_ date: Date) -> String {
        let calendar = LedgerCalendar.current
        if calendar.isDate(date, inSameDayAs: today) { return LedgerLocalization.text("今天") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), calendar.isDate(date, inSameDayAs: tomorrow) {
            return LedgerLocalization.text("明天")
        }
        return LedgerLocalization.date(date, template: "MMM")
    }

    private var cardTransition: AnyTransition {
        if limitsMotion { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: 0, y: 20)).combined(with: .scale(scale: 0.95)),
                           removal: .opacity.combined(with: .offset(x: 26, y: -8)).combined(with: .scale(scale: 0.97)))
    }

    private func header(_ records: [Subscription]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                Menu {
                    Button { switchArchive(!showsArchive) } label: {
                        Label(showsArchive ? LedgerLocalization.text("返回卡片") : LedgerLocalization.text("归档"), systemImage: "archivebox")
                    }
                    Button(action: onAdvisor) {
                        let count = SubscriptionAdvisor.pendingFollowUps(in: snapshot)
                        Label(featureText("Subscription review", "订阅体检") + (count > 0 ? " (\(count))" : ""), systemImage: "sparkles")
                    }
                    if !snapshot.subscriptions.isEmpty {
                        Button(action: onBatch) {
                            Label(featureText("Edit multiple", "批量管理"), systemImage: "checkmark.circle")
                        }
                    }
                    Button(action: onGallery) { Label("封面画廊", systemImage: "rectangle.stack") }
                    if let onFilters = onFilters {
                        Button(action: onFilters) { Label("高级筛选", systemImage: "line.horizontal.3.decrease.circle") }
                    }
                    Toggle("自动按日期排列", isOn: Binding(get: { dateOrder }, set: { value in
                        withAnimation(transitionAnimation) {
                            exitReordering()
                            setDateOrder(value)
                            spotlight = nil
                        }
                    }))
                    if canReorder, records.count > 1, let first = records.first {
                        Button { enterReordering(first.id) } label: { Label("调整顺序", systemImage: "arrow.up.arrow.down") }
                    }
                    Picker("堆叠密度", selection: $densityRaw) {
                        ForEach(DeckDensity.allCases) { option in Text(option.title).tag(option.rawValue) }
                    }
                    Button(action: onSettings) { Label("设置", systemImage: "gearshape") }
                } label: {
                    HStack(spacing: 8) {
                        Text(showsArchive ? LedgerLocalization.text("已归档") : LedgerLocalization.text("我的订阅"))
                            .font(.title.weight(.bold)).minimumScaleFactor(0.72)
                            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .frame(width: 19, height: 19)
                            .background(Circle().fill(LedgerPalette.divider))
                    }
                    .multilineTextAlignment(.leading)
                    .foregroundColor(LedgerPalette.ink)
                    .frame(minHeight: 44)
                }
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if reorderFocus == nil {
                    Button { setSearch(!showsSearch) } label: {
                        toolIcon(showsSearch ? "xmark" : "magnifyingglass", color: LedgerPalette.ink)
                            .background(Circle().fill(LedgerPalette.divider))
                    }
                    .buttonStyle(LedgerCapsulePressStyle())
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel(Text(showsSearch ? LedgerLocalization.text("关闭搜索") : LedgerLocalization.text("搜索卡片")))
                    if !showsArchive { addControl(labeled: false) }
                }
            }
            if let focused = reorderFocus {
                reorderControls(focused, visible: records)
            } else if showsSearch {
                searchCapsule
                    .background(Color.clear.ledgerCapsuleSurface().allowsHitTesting(false).accessibilityHidden(true))
                    #if DEBUG
                    .background(GeometryReader { geometry in
                        Color.clear.onAppear { markExpandedSearch(width: geometry.size.width) }
                            .onChange(of: geometry.size.width) { markExpandedSearch(width: $0) }
                    }.allowsHitTesting(false))
                    #endif
                if searchTokens.isEmpty && !records.isEmpty { searchSuggestions(records) }
            } else if !records.isEmpty {
                if showsArchive {
                    Button("返回卡片") { switchArchive(false) }.frame(minHeight: 44)
                } else if sizeCategory.isAccessibilityCategory {
                    monthlyTotal
                    RenewalMapButton(action: onRenewalMap).disabled(deletion != nil)
                } else {
                    HStack(spacing: 8) {
                        monthlyTotal
                        Spacer(minLength: 0)
                        RenewalMapButton(action: onRenewalMap).disabled(deletion != nil)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monthlyTotal: some View {
        let converted = timeline.outlook?.usesForeignCurrency(overviewCurrency) == true
        let total = timeline.outlook?.expectedNet(in: overviewCurrency, rates: rateBook.rates)
        let summary = total.map {
            (converted ? "≈ " : "") + LedgerFormatting.amount($0, currencyCode: overviewCurrency)
        } ?? LedgerLocalization.text("总额暂不可用")
        return Button(action: onOverview) {
            HStack(spacing: 6) {
                Text("预计净支出").font(.footnote).foregroundColor(LedgerPalette.muted)
                Text(verbatim: summary).font(.subheadline.weight(.semibold).monospacedDigit())
                Image(systemName: layoutDirection.ledgerForwardChevron).font(.caption)
            }
            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
            .minimumScaleFactor(0.78)
            .multilineTextAlignment(.leading)
            .foregroundColor(LedgerPalette.ink)
            .frame(minHeight: 44)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityValue(Text(verbatim: summary))
    }

    @ViewBuilder private func previewButton(for record: Subscription, metrics: DeckMetrics) -> some View {
        if allowsMotion && !sizeCategory.isAccessibilityCategory {
            Button { previewDust(record, metrics: metrics) } label: {
                Label("试播消散", systemImage: "sparkles")
                    .font(.footnote.weight(.medium))
                    .foregroundColor(LedgerPalette.ink)
                    .frame(minHeight: 44)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(deletion != nil)
        }
    }

    private func addControl(labeled: Bool) -> some View {
        Menu {
            Button(action: onAdd) { Label(featureText("Enter manually", "手动添加"), systemImage: "plus") }
            Button(action: onServices) {
                Label(featureText("Scan or find a service", "识别账单或查找服务"), systemImage: "doc.text.viewfinder")
            }
        } label: {
            Group {
                if labeled {
                    Label("添加订阅", systemImage: "plus")
                        .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                } else {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.canvas)
            .frame(minWidth: 44, minHeight: 44)
            .background(Capsule().fill(LedgerPalette.ink))
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text("添加订阅"))
    }

    private func reorderControls(_ focused: UUID, visible: [Subscription]) -> some View {
        let index = visible.firstIndex { $0.id == focused }
        let canMove = canReorder && lift == nil
        return HStack(spacing: 8) {
            Menu {
                Button("向上移动") { moveFocused(focused, by: -1) }
                    .keyboardShortcut(.upArrow, modifiers: .option)
                    .disabled(!canMove || DeckMotion.neighbor(from: index, by: -1, count: visible.count) == nil)
                Button("向下移动") { moveFocused(focused, by: 1) }
                    .keyboardShortcut(.downArrow, modifiers: .option)
                    .disabled(!canMove || DeckMotion.neighbor(from: index, by: 1, count: visible.count) == nil)
            } label: {
                toolIcon("arrow.up.arrow.down")
                    .ledgerCapsuleSurface(interactive: true)
            }
            .accessibilityLabel(Text("移动所选卡片"))

            Button("完成", action: exitReordering)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 44)
                .ledgerCapsuleSurface(interactive: true)
                .buttonStyle(LedgerCapsulePressStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    private func toolIcon(_ symbol: String, color: Color = LedgerPalette.accent) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundColor(color)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }

    private func selectionFeedback() {
        if haptics { LedgerPlatform.selectionFeedback() }
    }

    private var searchCapsule: some View {
        HStack(spacing: 8) {
            searchSymbol
            LedgerCapsuleSearchEntry(text: $query, placeholder: LedgerLocalization.text("搜索卡片"))
                .foregroundColor(LedgerPalette.ink)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(LedgerPalette.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityLabel(Text("清除搜索"))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, query.isEmpty ? 12 : 2)
        .frame(minHeight: 44)
    }

    private var searchSymbol: some View {
        Image(systemName: "magnifyingglass")
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.muted)
            .accessibilityHidden(true)
    }

    private func setSearch(_ open: Bool) {
        withAnimation(limitsMotion ? nil : .spring(response: 0.29, dampingFraction: 0.89)) {
            showsSearch = open
            if !open { query = "" }
        }
    }

    #if DEBUG
    private func markExpandedSearch(width: CGFloat) {
        guard showsSearch, width > 200, LedgerSimulatorSmoke.arguments.contains("--deck-search-smoke") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if showsSearch { LedgerSimulatorSmoke.mark("deck-search", presentation: "expanded") }
        }
    }
    #endif

    private func searchSuggestions(_ records: [Subscription]) -> some View {
        let names = Set(records.prefix(8).map(\.name))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(names.prefix(3)), id: \.self) { name in
                    Button { query = name } label: {
                        Text(verbatim: name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .foregroundColor(LedgerPalette.accent)
                            .background(Capsule().fill(LedgerPalette.accentFill))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(LedgerCapsulePressStyle())
                }
            }
        }
    }

    private var emptyState: some View {
        let searching = !searchTokens.isEmpty
        let message = showsArchive ? LedgerLocalization.text("还没有归档卡片") : LedgerLocalization.text("还没有订阅卡片")
        return VStack(spacing: 12) {
            DeckEmptyIllustration(symbol: searching ? "magnifyingglass" : (showsArchive ? "archivebox" : "plus"))
            Text(searching ? LedgerLocalization.text("没有匹配的卡片") : message)
                .font(.title3.weight(.semibold))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
            if searching || showsArchive {
                Button {
                    if searching { query = "" } else { switchArchive(false) }
                } label: {
                    Text(searching ? LedgerLocalization.text("清除搜索") : LedgerLocalization.text("返回卡片"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .ledgerCapsuleSurface(interactive: true)
                .buttonStyle(LedgerCapsulePressStyle())
            } else {
                Text("添加第一个订阅，记录价格和下次扣费日期。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .frame(maxWidth: 300)
                addControl(labeled: true)
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 42)
        .frame(maxWidth: .infinity)
    }

    private func deckCard(_ record: Subscription, display: SubscriptionPresentation, hero: Bool, clipped: Bool,
                          order: [UUID], metrics: DeckMetrics) -> some View {
        let selected = expandedID == record.id
        let lifted = lift?.source == record.id
        let focused = reorderFocus == record.id
        let orderIndex = canReorder && lift == nil ? order.firstIndex(of: record.id) : nil
        let moveUp = orderIndex.flatMap { $0 > 0 ? order[$0 - 1] : nil }
        let moveDown = orderIndex.flatMap { $0 + 1 < order.count ? order[$0 + 1] : nil }
        let accessParts: [String?] = [display.status, display.priceAccessibilityDescription(for: record),
                                     display.trialDeadline() ?? display.summary]
        let accessValue = accessParts.compactMap { $0 }.joined(separator: "，")

        return Button {
            if reorderFocus != nil {
                reorderFocus = record.id
                selectionFeedback()
            } else if clipped {
                focusCard(record.id)
            } else {
                setExpanded(selected ? nil : record.id)
            }
        } label: {
            // With accessibility text, every row is full height. Only the
            // focused card owns a live cover, regardless of its height.
            matchedFace(record, display: display, metrics: metrics, isSource: !selected,
                        motion: hero && expandedID == nil, exposedHeight: clipped ? metrics.stripHeight : nil)
                .opacity(selected || lifted || returningHero == record.id ? 0 : 1)
                .overlay(liftSlot(record, lifted: lifted, clipped: clipped))
                .overlay(
                    cardHighlight(focused: focused && !lifted, inserted: insertionHighlight == record.id)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(DeckCardPressStyle(enabled: allowsMotion && !selected && reorderFocus == nil) { pressed in
            updatePress(record.id, pressed: pressed)
        })
        .background(snapshotLocator(record.id, foreground: false, enabled: !selected))
        .background(Group {
            if reorderFocus != nil || selected {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .named(Self.deckSpace))
                    Color.clear
                        .preference(key: DeckCardFrames.self, value: reorderFocus != nil ? [record.id: frame] : [:])
                        .preference(key: DeckVisibleSelection.self, value: selected && frame.intersects(deckViewport) ? record.id : nil)
                }
            }
        })
        .accessibilityLabel(Text(record.name))
        .accessibilityValue(Text(accessValue))
        .accessibilityHint(Text(selected ? LedgerLocalization.text("关闭详情") : (reorderFocus == nil ? (clipped ? LedgerLocalization.text("展开卡片") : LedgerLocalization.text("查看订阅详情")) : LedgerLocalization.text("选中此卡片以调整顺序"))))
        .accessibilityAddTraits(selected || focused || (!clipped && metrics.usesProportionalFace) ? .isSelected : [])
        .contextMenu {
            if reorderFocus == nil {
                cardCommands(record, canMove: canReorder && order.count > 1)
            }
        }
        .overlay(reorderHandle(record, order: order), alignment: .topTrailing)
        .modifier(DeckMoveAction(title: LedgerLocalization.text("上移卡片"), target: moveUp) { move(record.id, to: $0) })
        .modifier(DeckMoveAction(title: LedgerLocalization.text("下移卡片"), target: moveDown) { move(record.id, to: $0) })
    }

    @ViewBuilder private func cardCommands(_ record: Subscription, canMove: Bool) -> some View {
        Button { onEdit(record) } label: { Label("编辑订阅", systemImage: "pencil") }
        if let onPayments = onPayments {
            Button { onPayments(record) } label: { Label("支付历史", systemImage: "clock") }
        }
        if let url = LedgerValidation.parseManagementURL(record.managementURL) {
            Link(destination: url) { Label("管理订阅", systemImage: "arrow.up.right.square") }
                .accessibilityHint(Text("打开服务商的网站"))
        }
        if let onTracking = onTracking, record.reminderDays != nil || record.isTrackingPaused {
            Button { onTracking(record, !record.isTrackingPaused) } label: {
                Label(record.isTrackingPaused ? LedgerLocalization.text("恢复追踪提醒") : LedgerLocalization.text("暂停追踪提醒"),
                      systemImage: record.isTrackingPaused ? "bell" : "bell.slash")
            }
        }
        if canMove {
            Button { enterReordering(record.id) } label: { Label("调整顺序", systemImage: "arrow.up.arrow.down") }
        }
        if onTheme != nil || onCopy != nil {
            Menu {
                if let onTheme = onTheme {
                    Button { onTheme(record) } label: { Label("编辑外观", systemImage: "paintbrush") }
                }
                if let onCopy = onCopy {
                    Button { onCopy(record) } label: { Label("复制卡片", systemImage: "plus.square.on.square") }
                }
            } label: { Label("更多订阅操作", systemImage: "ellipsis.circle") }
        }
        Divider()
        Button { toggleArchive(record) } label: {
            Label(record.isArchived ? LedgerLocalization.text("恢复卡片") : LedgerLocalization.text("归档卡片"), systemImage: "archivebox")
        }
        if #available(iOS 15, *) {
            Button(role: .destructive) { askToDelete(record) } label: { Label("删除订阅", systemImage: "trash") }
        } else {
            Button { askToDelete(record) } label: { Label("删除订阅", systemImage: "trash").foregroundColor(.red) }
        }
    }

    private func cardHighlight(focused: Bool, inserted: Bool) -> some View {
        RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius, style: .continuous)
            .strokeBorder(focused ? LedgerPalette.accent : LedgerPalette.accent.opacity(inserted ? 0.52 : 0), lineWidth: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func liftSlot(_ record: Subscription, lifted: Bool, clipped: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius, style: .continuous)
        return Group {
            if lifted {
                HStack(spacing: 10) {
                    Image(systemName: record.category.symbol)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(LedgerPalette.panel))
                    Text(record.name).font(.headline).lineLimit(clipped ? 1 : 2)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.arrow.down")
                }
                .foregroundColor(LedgerPalette.accent)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(shape.fill(LedgerPalette.accentFill))
                .overlay(shape.strokeBorder(LedgerPalette.accent.opacity(0.26),
                                            style: StrokeStyle(lineWidth: 1, dash: [5, 5])))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func reorderHandle(_ record: Subscription, order: [UUID]) -> some View {
        if reorderFocus != nil && canReorder && order.count > 1 {
            Image(systemName: "line.3.horizontal")
                .font(.body.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(LedgerPalette.panel))
                .contentShape(Rectangle())
                .gesture(reorderGesture(record.id, order: order))
                .padding(.trailing, 5)
                .padding(.top, 5)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func matchedFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                          isSource: Bool, motion: Bool, travel: CGSize = .zero,
                                          exposedHeight: CGFloat? = nil) -> some View {
        if limitsMotion {
            cardFace(record, display: display, metrics: metrics, exposedHeight: exposedHeight)
        } else {
            cardFace(record, display: display, metrics: metrics, motion: motion, travel: travel,
                     exposedHeight: exposedHeight)
                .matchedGeometryEffect(id: record.id, in: faceGeometry, properties: .frame, anchor: .top, isSource: isSource)
        }
    }

    @ViewBuilder private func cardFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                       lifted: Bool = false, motion: Bool = false, travel: CGSize = .zero,
                                       exposedHeight: CGFloat? = nil) -> some View {
        let face = SubscriptionCardFace(subscription: record, presentation: display,
                                        allowsMotion: motion && allowsCoverMotion && !interaction.transitionsSelection
                                            && !isInserting(record.id) && record.appearance?.imageData == nil,
                                        compact: exposedHeight != nil,
                                        faceHeight: metrics.usesProportionalFace ? (exposedHeight ?? metrics.faceHeight) : nil,
                                        showsDisclosure: metrics.isTimeline && exposedHeight == nil,
                                        motionReplay: metrics.isTimeline ? 0 : detailReplay,
                                        touchTravel: allowsCoverMotion && motion ? travel : .zero,
                                        coverCue: motion && !isInserting(record.id) ? coverCue : .arrive)
        if metrics.usesProportionalFace {
            face.shadow(color: Color.black.opacity(lifted ? 0.18 : 0.12), radius: lifted ? 12 : 6, x: 0, y: lifted ? 7 : 2)
        } else {
            face.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presentation(for record: Subscription) -> SubscriptionPresentation {
        if let cached = reorderPresentations[record.id] { return cached }
        let state = timeline.states[record.id] ?? LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: today)
        return SubscriptionPresentation(state: state, today: today)
            .priced(for: record, in: showConversion ? overviewCurrency : nil, rates: rateBook.rates)
    }

    private func detailPage(_ record: Subscription, pages: DeckPages, metrics: DeckMetrics, presented: Bool) -> some View {
        let display = presentation(for: record)
        let showsChrome = presented && detailChromeVisible
        return DeckDetailScroller(recordID: record.id, motion: detailMotion, compactAfter: min(126, metrics.faceHeight * 0.54),
                                  onCompactChange: { compact in
            guard expandedID == record.id else { return }
            compactDetailID = compact ? record.id : nil
        }) { pinned in
            VStack(alignment: .leading, spacing: 16) {
                detailHeader(record, display: display, pages: pages, metrics: metrics,
                             pinned: pinned, presented: presented, showsChrome: showsChrome)
                    .zIndex(1)
                SubscriptionDetailView(
                    snapshot: snapshot,
                    subscription: record,
                    presentation: display,
                    onEdit: { onEdit(record) },
                    onCalendar: onCalendar,
                    onRecordCharge: onRecordCharge,
                    onPayments: onPayments.map { action in { action(record) } },
                    onLifecycle: onLifecycle.map { action in { action(record) } },
                    canReceiveReminders: canReceiveReminders,
                    notificationPlan: notificationPlan,
                    reveal: showsChrome || limitsMotion ? 1 : 0,
                    coverTint: detailTint(for: record)
                )
                .modifier(DeckFactsMotion(motion: detailMotion, pitch: metrics.pitch))
                .opacity(limitsMotion && !showsChrome ? 0 : 1)
                .allowsHitTesting(showsChrome)
                .accessibilityHidden(!showsChrome)
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 16)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        } compact: { pinned in
            HStack(spacing: 8) {
                closeButton(compact: true)
                SubscriptionDetailCompactHeader(subscription: record, price: display.compactDetailPrice(for: record))
                    .frame(maxWidth: .infinity, alignment: .leading)
                detailMenu(record, display: display)
            }
            .padding(.horizontal, metrics.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LedgerPalette.canvas)
            .background(snapshotLocator(record.id, faceHeight: metrics.faceHeight, faceWidth: metrics.cardWidth,
                                        foreground: true, enabled: pinned && presented))
            .overlay(Rectangle().fill(LedgerPalette.divider).frame(height: 1), alignment: .bottom)
            .opacity(showsChrome ? 1 : 0)
            .allowsHitTesting(showsChrome)
            .accessibilityHidden(!showsChrome)
        }
        .background(DeckAtmosphere(motion: detailMotion, pitch: metrics.pitch, visible: showsChrome,
                                   tint: { detailTint(for: pages.physical($0) ?? record) }))
        .overlay(edgeBackGesture(enabled: presented, metrics: metrics), alignment: .leading)
        .accessibilityAction(.escape) { setExpanded(nil) }
        .accessibilityIdentifier("subscription-detail")
        #if DEBUG && targetEnvironment(simulator)
        .background(Group {
            // Arm the fixture from the visible detail page, after the matched
            // transition. A busy simulator can coalesce selection and layout.
            if LedgerSimulatorSmoke.verifiesDeletion && record.id == Self.smokeDeletionFixture &&
                showsChrome && scenePhase == .active && !startedSmokeDeletion {
                Color.clear.onReceive(Timer.publish(every: 0.65, on: .main, in: .common).autoconnect()) { _ in
                    advanceSmokeDeletion()
                }
            }
        })
        #endif
        .onAppear { markDetail(record.id) }
        .onChange(of: record.id) { markDetail($0) }
    }

    private func detailHeader(_ record: Subscription, display: SubscriptionPresentation, pages: DeckPages, metrics: DeckMetrics,
                              pinned: Bool, presented: Bool, showsChrome: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                closeButton(compact: false)
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                previewButton(for: record, metrics: metrics)
                detailMenu(record, display: display)
            }
            .opacity(showsChrome ? 1 : 0)
            .allowsHitTesting(showsChrome)
            .accessibilityHidden(!showsChrome)
            detailHero(record, display: display, pages: pages, metrics: metrics, pinned: pinned, presented: presented)
                .contentShape(Rectangle())
                .simultaneousGesture(dismissGesture(id: record.id, edge: false, metrics: metrics, canPage: pages.records.count > 1),
                                     including: !pinned && (presented || returningHero == record.id) ? .all : .none)
                // During a matched transition the visible face can still cover
                // the pager's layout slot. Keep the card above its controls.
                .zIndex(1)
            pageControls(record.id, pages: pages, metrics: metrics)
                .modifier(DetailArrival(progress: showsChrome ? 1 : 0, start: 0.42))
                .allowsHitTesting(showsChrome)
                .accessibilityHidden(!showsChrome)
        }
    }

    @MainActor private func previewDust(_ record: Subscription, metrics: DeckMetrics) {
        guard allowsMotion, deletion == nil, deckViewport.width > 0 else { return }
        let size = CGSize(width: metrics.cardWidth, height: metrics.faceHeight)
        let frame = CGRect(x: deckViewport.midX - size.width / 2,
                           y: deckViewport.midY - size.height / 2,
                           width: size.width, height: size.height)
        let face = SubscriptionCardFace(subscription: record, presentation: presentation(for: record),
                                        showsDisclosure: metrics.isTimeline)
            .environment(\.colorScheme, colorScheme)
            .environment(\.layoutDirection, layoutDirection)
            .environment(\.sizeCategory, sizeCategory)
        guard let image = LedgerCardShredSnapshot.capture(face, size: size, scale: min(2, displayScale)) else { return }
        // The preview has no delete request, reserved slot, undo item or storage callback.
        deletion = DeckDeletion(record: record, index: 0, frame: frame, snapshot: image,
                                style: .shred, profile: dissolveProfile(for: record),
                                duration: deletionDuration(.shred), holdsSeat: false)
    }

    private func adjacentRecord(to id: UUID, delta: Int) -> Subscription? {
        let records = cards
        guard records.count > 1, let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        return records[(index + delta + records.count) % records.count]
    }

    private func pageDetail(from id: UUID, delta: Int, metrics: DeckMetrics,
                            velocity: MotionPhysics.Frame = .init()) {
        guard expandedID == id, let target = adjacentRecord(to: id, delta: delta) else {
            detailMotion.reset()
            return
        }
        cancelSelectionWork()
        // Exchange the center and adjoining faces at exactly their current
        // screen positions. Only the remaining distance is animated.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            interaction = .expanded(target.id)
            returningHero = nil
            compactDetailID = nil
            detailChromeVisible = true
            coverCue = .transfer
            spotlight = target.id
            updateSelection(target.id)
            if allowsMotion && metrics.usesProportionalFace {
                let step = CGFloat(delta) * (layoutDirection == .rightToLeft ? -1 : 1)
                detailMotion.turn(by: step * metrics.pitch, velocity: velocity,
                                  speedFactor: speedFactor)
            } else {
                detailMotion.reset()
            }
        }
        selectionFeedback()
        LedgerPlatform.moveAccessibilityFocus()
    }

    @ViewBuilder private func pageControls(_ id: UUID, pages: DeckPages, metrics: DeckMetrics) -> some View {
        let records = pages.records
        if records.count > 1, let index = pages.index {
            let count = records.count
            HStack(spacing: 6) {
                Button { pageDetail(from: id, delta: -1, metrics: metrics) } label: {
                    toolIcon(layoutDirection.ledgerBackChevron)
                }
                .accessibilityLabel(Text(records[(index + count - 1) % count].name))
                if count > 10 {
                    Text(verbatim: "\(index + 1) / \(count)").font(.caption.monospacedDigit())
                } else {
                    ForEach(records) { item in
                        Capsule().fill(item.id == id ? LedgerPalette.ink : LedgerPalette.divider)
                            .frame(width: item.id == id ? 15 : 6, height: 6)
                            .accessibilityHidden(true)
                    }
                }
                Button { pageDetail(from: id, delta: 1, metrics: metrics) } label: {
                    toolIcon(layoutDirection.ledgerForwardChevron)
                }
                .accessibilityLabel(Text(records[(index + 1) % count].name))
            }
            .buttonStyle(PlainButtonStyle())
            .frame(maxWidth: .infinity)
        }
    }

    private func detailMenu(_ record: Subscription, display: SubscriptionPresentation) -> some View {
        SubscriptionDetailMenu(
            subscription: record,
            trackingPaused: display.state.trackingPaused,
            onArchive: { toggleArchive(record) },
            onDelete: { askToDelete(record) },
            onCopy: onCopy.map { action in { action(record) } },
            onTheme: onTheme.map { action in { action(record) } },
            onTracking: onTracking.map { action in { paused in action(record, paused) } }
        )
    }

    @ViewBuilder private func detailHero(_ record: Subscription, display: SubscriptionPresentation, pages: DeckPages,
                                        metrics: DeckMetrics, pinned: Bool, presented: Bool) -> some View {
        if !pinned {
            DeckHeroTrack(motion: detailMotion, size: CGSize(width: metrics.cardWidth, height: metrics.faceHeight),
                          pitch: metrics.pitch, face: { travel in
                matchedFace(record, display: display, metrics: metrics, isSource: presented,
                            motion: presented, travel: travel)
                    .background(snapshotLocator(record.id, foreground: true, enabled: presented))
                    .modifier(CoverReplayTarget(enabled: allowsCoverMotion && record.appearance?.imageData == nil,
                                                replay: $detailReplay))
                    .opacity(presented || returningHero == record.id ? 1 : 0)
            }, adjacent: { side in
                sideFace(pages.physical(side), metrics: metrics)
            })
        } else {
            cardFace(record, display: display, metrics: metrics)
                .opacity(presented ? 1 : 0)
        }
    }

    @ViewBuilder private func sideFace(_ record: Subscription?, metrics: DeckMetrics) -> some View {
        if let record = record, metrics.usesProportionalFace {
            cardFace(record, display: presentation(for: record), metrics: metrics)
                .id(record.id)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func closeButton(compact: Bool) -> some View {
        Button {
            setExpanded(nil)
        } label: {
            if compact {
                Image(systemName: layoutDirection.ledgerBackChevron)
                    .font(.body.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            } else {
                Label(showsArchive ? LedgerLocalization.text("返回归档") : LedgerLocalization.text("返回卡片"),
                      systemImage: layoutDirection.ledgerBackChevron)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(showsArchive ? LedgerLocalization.text("返回归档") : LedgerLocalization.text("返回卡片")))
    }

    @ViewBuilder private func edgeBackGesture(enabled: Bool, metrics: DeckMetrics) -> some View {
        if enabled, let id = expandedID {
            Color.clear
                .frame(width: 18)
                .contentShape(Rectangle())
                .gesture(dismissGesture(id: id, edge: true, metrics: metrics))
                .accessibilityHidden(true)
        }
    }

    private func dismissGesture(id: UUID, edge: Bool, metrics: DeckMetrics, canPage: Bool = false) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($draggingDetail) { _, active, _ in active = true }
            .onChanged { value in
                if returningHero == id && expandedID == nil {
                    setExpanded(id)
                }
                guard expandedID == id, deletion == nil else { return }
                detailMotion.track(value, edge: edge, pitch: metrics.pitch, rtl: layoutDirection == .rightToLeft,
                                   canPage: canPage,
                                   animate: allowsMotion && metrics.usesProportionalFace)
            }
            .onEnded { value in
                guard expandedID == id, deletion == nil, let release = detailMotion.end(value) else {
                    detailMotion.cancelContact(speedFactor: speedFactor)
                    return
                }
                if release.pageStep != 0 {
                    pageDetail(from: id, delta: release.pageStep, metrics: metrics,
                               velocity: release.velocity)
                } else if release.dismiss {
                    let speed = max(abs(release.velocity.dismissal.width), abs(release.velocity.dismissal.height))
                    setExpanded(nil, releaseSpeed: speed)
                } else {
                    detailMotion.settle(velocity: release.velocity, speedFactor: speedFactor)
                }
            }
    }

    private func setExpanded(_ id: UUID?, releaseSpeed: CGFloat = 0) {
        let current = expandedID
        guard current != id else { return }
        exitReordering()
        cancelSelectionWork()
        let phase = id.map(DeckInteraction.expanding)
            ?? current.map(DeckInteraction.collapsing) ?? .stacked
        let token = transitionNumber + 1
        // Compress the return in proportion to the real release speed.
        // Interactive springs preserve velocity when a touch retargets them.
        let impulse = min(1, Double(releaseSpeed) / 1800)
        let animation = impulse > 0 && allowsMotion
            ? Animation.interactiveSpring(response: (0.34 - impulse * 0.10) * speedFactor,
                                          dampingFraction: 0.92, blendDuration: 0.045)
            : transitionAnimation
        withAnimation(animation) {
            if let id = id {
                spotlight = id
                coverCue = .select
            }
            interaction = phase
            returningHero = !limitsMotion && current == visibleSelectionSlot && current != compactDetailID ? current : nil
            compactDetailID = nil
            detailChromeVisible = limitsMotion && id != nil
            updateSelection(id)
            detailMotion.reset()
            transitionNumber = token
        }
        if limitsMotion {
            finishTransition(token)
        } else {
            scheduleSelectionCompletion(token, revealsDetail: id != nil)
        }
        if id != nil { selectionFeedback() }
    }

    private func scheduleSelectionCompletion(_ token: CGFloat, revealsDetail: Bool) {
        if revealsDetail {
            let reveal = DispatchWorkItem {
                guard token == transitionNumber, expandedID != nil else { return }
                withAnimation(.easeOut(duration: 0.36 * speedFactor)) { detailChromeVisible = true }
            }
            revealDetailWork = reveal
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.045 * speedFactor, execute: reveal)
        }
        let finish = DispatchWorkItem { finishTransition(token) }
        finishSelectionWork = finish
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65 * speedFactor, execute: finish)
    }

    private func cancelSelectionWork() {
        revealDetailWork?.cancel()
        revealDetailWork = nil
        finishSelectionWork?.cancel()
        finishSelectionWork = nil
    }

    private func updateSelection(_ id: UUID?) {
        if let selection = selection { selection.wrappedValue = id }
        else { localSelection = id }
    }

    private func finishTransition(_ token: CGFloat) {
        guard token == transitionNumber, interaction.transitionsSelection else { return }
        cancelSelectionWork()
        interaction = expandedID.map(DeckInteraction.expanded) ?? .stacked
        returningHero = nil
        if expandedID != nil && !detailChromeVisible {
            withAnimation(limitsMotion ? nil : .easeOut(duration: 0.18)) { detailChromeVisible = true }
        }
        LedgerPlatform.moveAccessibilityFocus()
    }

    private func reconcileSelection(_ id: UUID?) {
        if let id = id { spotlight = id }
        guard interaction.selection != id else { return }
        if let id = id, let record = snapshot.subscriptions.first(where: { $0.id == id }) {
            revealInDeck(record)
        }
        cancelSelectionWork()
        interaction = id.map(DeckInteraction.expanded) ?? .stacked
        detailChromeVisible = id != nil
        returningHero = nil
        compactDetailID = nil
        detailMotion.reset()
    }

    private func revealInDeck(_ record: Subscription) {
        if record.isArchived != showsArchive || showsSearch || !query.isEmpty {
            query = ""
            showsSearch = false
            showsArchive = record.isArchived
        }
        exitReordering()
    }

    private func updatePress(_ id: UUID, pressed: Bool) {
        guard expandedID == nil, reorderFocus == nil, !interaction.transitionsSelection else { return }
        if pressed { interaction = .pressed(id) }
        else if interaction == .pressed(id) { interaction = .stacked }
    }

    private func restoreTransientGestures() {
        cancelLift()
        detailMotion.reset()
    }

    private func switchArchive(_ enabled: Bool) {
        exitReordering()
        clearDeletionEffect()
        query = ""
        showsSearch = false
        if expandedID != nil { setExpanded(nil) }
        withAnimation(transitionAnimation) {
            spotlight = nil
            showsArchive = enabled
        }
        LedgerPlatform.moveAccessibilityFocus()
    }

    private func configureSmoke(visible: [Subscription]) {
        #if DEBUG
        let arguments = LedgerSimulatorSmoke.arguments
        #if targetEnvironment(simulator)
        if arguments.contains("--verify-smoke"), arguments.contains("--corner-swipe-smoke"), visible.count > 1 {
            let next = visible[1].id
            LedgerSimulatorSmoke.mark("deck", presentation: "preparing")
            // Schedule once from the mounted deck, independently of when
            // the app becomes active relative to the launch overlay.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                focusCard(next)
                LedgerSimulatorSmoke.mark("deck", presentation: "switching", subscriptionID: next)
            }
            return
        }
        #endif
        if arguments.contains("--lifecycle-smoke") || arguments.contains("--first-card-smoke") { return }
        if arguments.contains("--deck-search-smoke") {
            if !showsSearch { DispatchQueue.main.async { setSearch(true) } }
            return
        }
        if LedgerSimulatorSmoke.verifiesDeletion {
            guard !selectedSmokeDetail,
                  let fixture = visible.first(where: { $0.id == Self.smokeDeletionFixture && $0.lifecycle != nil }) else { return }
            selectedSmokeDetail = true
            DispatchQueue.main.async {
                LedgerSimulatorSmoke.mark("delete-queued", subscriptionID: fixture.id)
                setExpanded(fixture.id)
            }
            return
        }
        LedgerSimulatorSmoke.mark("deck", presentation: "fullScreen")
        if arguments.contains("--detail-smoke"), !selectedSmokeDetail {
            let trial = arguments.contains("--trial-smoke")
            guard let first = visible.first(where: { trial ? $0.trialEndDate != nil : $0.id == Self.smokeDeletionFixture }) ?? visible.first else { return }
            selectedSmokeDetail = true
            setExpanded(first.id)
        }
        #endif
    }

    #if DEBUG
    private static let smokeDeletionFixture = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    private func advanceSmokeDeletion() {
        let id = Self.smokeDeletionFixture
        guard LedgerSimulatorSmoke.verifiesDeletion, !startedSmokeDeletion,
              scenePhase == .active, detailChromeVisible, expandedID == id,
              let fixture = snapshot.subscriptions.first(where: { $0.id == id && $0.lifecycle != nil }) else { return }
        if pendingDelete == nil {
            LedgerSimulatorSmoke.mark("delete-detail", subscriptionID: id)
            pendingDelete = id
            return
        }
        guard pendingDelete == id, let position = snapshotFrame, position.foreground,
              position.id == id, position.canCapture else { return }
        startedSmokeDeletion = true
        delete(fixture)
    }
    #endif

    private func markDetail(_ id: UUID) {
        #if DEBUG
        if LedgerSimulatorSmoke.arguments.contains("--detail-smoke"),
           !LedgerSimulatorSmoke.arguments.contains("--detail-payment-smoke") {
            LedgerSimulatorSmoke.mark("detail", presentation: "fullScreen", subscriptionID: id)
        }
        #endif
    }

    private func previewCards(_ base: [Subscription], order: [UUID]) -> [Subscription] {
        guard let lift = lift, lift.baseOrder == order else { return base }
        return lift.preview(base)
    }

    private func enterReordering(_ id: UUID) {
        guard canReorder else { return }
        let visible = cards
        guard visible.count > 1, visible.contains(where: { $0.id == id }) else { return }
        clearDeletionEffect()
        reorderPresentations = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, presentation(for: $0)) })
        reorderFocus = id
        interaction = .reordering
        selectionFeedback()
        LedgerPlatform.announce(LedgerLocalization.text("已进入排序，拖动卡片手柄或使用移动操作。"))
    }

    private func exitReordering() {
        lift = nil
        reorderFocus = nil
        reorderPresentations = [:]
        if interaction == .reordering { interaction = .stacked }
    }

    private func reorderGesture(_ id: UUID, order: [UUID]) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.deckSpace))
            .updating($draggingCard) { _, active, _ in active = true }
            .onChanged { value in
                guard canReorder, reorderFocus != nil else { return }
                // A previous drop must never lock out the next grab. The
                // landing callback is token-guarded against a replacement.
                if lift?.landingFrame != nil { lift = nil }
                if lift == nil, let frame = cardFrames[id], let index = order.firstIndex(of: id) {
                    lift = DeckLift(source: id, baseOrder: order, sourceIndex: index, originFrame: frame,
                                    slotFrames: order.map { cardFrames[$0] }, targetIndex: index)
                    reorderFocus = id
                    selectionFeedback()
                }
                guard let lift = lift, lift.source == id, lift.landingFrame == nil, lift.baseOrder == order else { return }
                lift.motion.move(to: value.translation)
                guard deckViewport.contains(value.location), let target = lift.slot(near: value.location), target != lift.targetIndex else { return }
                withAnimation(limitsMotion ? nil : DeckMotion.movePreview) { self.lift?.targetIndex = target }
                selectionFeedback()
            }
            .onEnded { value in
                guard let lift = lift, lift.source == id, lift.landingFrame == nil, canReorder,
                      cards.map(\.id) == lift.baseOrder, deckViewport.contains(value.location),
                      let index = lift.slot(near: value.location), index != lift.sourceIndex else {
                    cancelLift()
                    return
                }
                lift.motion.move(to: value.translation)
                move(id, to: lift.baseOrder[index], landingIndex: index)
            }
    }

    private func floatingCard(_ record: Subscription, lift: DeckLift, metrics: DeckMetrics) -> some View {
        let height = lift.originFrame.height
        let landing = lift.landingFrame
        // Reordering moves the subscription's own face. The destination can
        // still describe a neighbouring strip when a long press ends early.
        // Use it for placement only, never as a rectangular crop.
        let compact = metrics.usesProportionalFace && height < metrics.faceHeight - 1
        return cardFace(record, display: presentation(for: record), metrics: metrics,
                        lifted: landing == nil && !limitsMotion, exposedHeight: compact ? height : nil)
            .frame(width: lift.originFrame.width, height: height)
            .scaleEffect(landing == nil && !limitsMotion ? 1.02 : 1, anchor: .top)
            .modifier(DeckFloatingPosition(motion: lift.motion, origin: lift.originFrame, landing: landing))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func moveFocused(_ id: UUID, by offset: Int) {
        let visible = cards
        let index = visible.firstIndex { $0.id == id }
        guard canReorder, lift == nil, let neighbor = DeckMotion.neighbor(from: index, by: offset, count: visible.count) else { return }
        move(id, to: visible[neighbor].id)
    }

    private func cancelLift() {
        guard let lift = lift, lift.landingFrame == nil else { return }
        withAnimation(transitionAnimation) { landLift(at: lift.sourceIndex) }
    }

    private func landLift(at index: Int) {
        guard let lift = lift, !limitsMotion, lift.baseOrder.indices.contains(index) else {
            self.lift = nil
            return
        }
        let frame = index == lift.targetIndex ? cardFrames[lift.source] : nil
        guard let destination = frame ?? lift.slotFrames[index], !destination.isEmpty else {
            self.lift = nil
            return
        }
        self.lift?.targetIndex = index
        self.lift?.landingFrame = destination
        let token = lift.token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.47 * speedFactor) {
            if self.lift?.token == token { self.lift = nil }
        }
    }

    private func move(_ source: UUID, to target: UUID, landingIndex: Int? = nil) {
        guard canReorder, source != target else { return }
        do {
            try withAnimation(transitionAnimation) {
                try onMove(source, target, dateOrder ? cards.map(\.id) : nil)
                setDateOrder(false)
                if let index = landingIndex { landLift(at: index) }
            }
            selectionFeedback()
            LedgerPlatform.announce(LedgerLocalization.text("卡片顺序已更新"))
        } catch {
            if landingIndex != nil { cancelLift() }
            alert = .failure(LedgerLocalization.text("无法移动卡片"), error.localizedDescription)
        }
    }

    private func toggleArchive(_ record: Subscription) {
        do {
            try leaveAfterSaving(record.id) { try onArchive(record.id, !record.isArchived) }
            selectionFeedback()
        } catch {
            alert = .failure(LedgerLocalization.text(record.isArchived ? "无法恢复卡片" : "无法归档卡片"), error.localizedDescription)
        }
    }

    private func askToDelete(_ record: Subscription) {
        pendingDelete = record.id
        alert = .delete(record)
    }

    @ViewBuilder private func snapshotLocator(_ id: UUID, faceHeight: CGFloat? = nil, faceWidth: CGFloat? = nil,
                                              foreground: Bool, enabled: Bool = true) -> some View {
        if enabled && pendingDelete == id {
            GeometryReader { geometry in
                let slot = geometry.frame(in: .named(Self.deckSpace))
                let width = faceWidth ?? slot.width
                let height = faceHeight ?? slot.height
                let frame = CGRect(x: slot.midX - width / 2, y: slot.minY, width: width, height: height)
                Color.clear.preference(key: DeckSnapshotLocation.self, value: DeckSnapshotFrame(id: id, frame: frame, foreground: foreground))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @MainActor private func makeDeletion(_ record: Subscription, style: LedgerCardShredStyle) -> DeckDeletion? {
        guard style != .none, scenePhase == .active, let position = snapshotFrame, position.id == record.id,
              position.canCapture,
              let index = cards.firstIndex(where: { $0.id == record.id }) else { return nil }
        let compact = !position.foreground && position.frame.height < 150
        let face = SubscriptionCardFace(subscription: record, presentation: presentation(for: record),
                                        compact: compact, faceHeight: position.frame.height,
                                        showsDisclosure: !position.foreground && !compact)
            .environment(\.colorScheme, colorScheme)
            .environment(\.layoutDirection, layoutDirection)
            .environment(\.sizeCategory, sizeCategory)
            .frame(width: position.frame.width, height: position.frame.height)
        guard let image = LedgerCardShredSnapshot.capture(face, size: position.frame.size, scale: min(2, displayScale)) else { return nil }
        return DeckDeletion(record: record, index: index, frame: position.frame, snapshot: image, style: style,
                            profile: dissolveProfile(for: record), duration: deletionDuration(style), holdsSeat: style != .fade)
    }

    private func deletionDuration(_ style: LedgerCardShredStyle) -> TimeInterval {
        if style == .shred { return OrbitDissolve.duration(for: animationSpeed) }
        switch animationSpeed {
        case "simple": return style == .fade ? 0.16 : 0.76
        case "immersive": return style == .fade ? 0.28 : 1.20
        default: return style == .fade ? 0.20 : 1.08
        }
    }

    @MainActor private func delete(_ requested: Subscription) {
        defer { pendingDelete = nil }
        let record = snapshot.subscriptions.first { $0.id == requested.id } ?? requested
        let style = deletionStyle
        let artifact = makeDeletion(record, style: style)
        #if DEBUG
        let verifiesFixture = LedgerSimulatorSmoke.verifiesDeletion && record.id == Self.smokeDeletionFixture
        let artifactStyle = artifact?.style.rawValue ?? "no-artifact"
        if verifiesFixture {
            LedgerSimulatorSmoke.mark("delete-prepared", presentation: artifactStyle, subscriptionID: record.id)
        }
        #endif
        let layoutAnimation: Animation? = style == .none ? nil : (style == .fade ? .easeOut(duration: 0.18) : transitionAnimation)
        do {
            try withAnimation(layoutAnimation) {
                try onDelete(record.id)
                if expandedID == record.id { updateSelection(nil) }
                deletion = artifact
            }
            #if DEBUG
            if verifiesFixture {
                LedgerSimulatorSmoke.mark("delete-persisted", presentation: artifactStyle, subscriptionID: record.id)
            }
            #endif
            exitReordering()
            offerUndo(record.id)
            LedgerPlatform.announce(LedgerLocalization.text("已移到最近删除，可撤销。"))
            if artifact == nil { selectionFeedback() }
        } catch {
            alert = .failure(LedgerLocalization.text("无法删除卡片"), error.localizedDescription)
        }
    }

    private func cardsHoldingDeletionSlot(_ cards: [Subscription]) -> [Subscription] {
        guard let deletion = deletion, deletion.holdsSeat, deletion.record.isArchived == showsArchive,
              !cards.contains(where: { $0.id == deletion.record.id }) else { return cards }
        var result = cards
        result.insert(deletion.record, at: min(deletion.index, result.count))
        return result
    }

    private func releaseDeletionSeat(_ token: UUID) {
        guard let deletion = deletion, deletion.token == token else { return }
        let animation = deletion.style == .shred ? .easeOut(duration: 0.20) : transitionAnimation
        withAnimation(animation) { self.deletion?.holdsSeat = false }
        selectionFeedback()
    }

    private func finishDeletion(_ token: UUID) {
        guard let deletion = deletion, deletion.token == token else { return }
        clearDeletionEffect()
        selectionFeedback()
        #if DEBUG
        if LedgerSimulatorSmoke.verifiesDeletion, deletion.style == .shred, deletion.record.id == Self.smokeDeletionFixture {
            LedgerSimulatorSmoke.mark("delete-effect", subscriptionID: deletion.record.id)
        }
        #endif
    }

    private func clearDeletionEffect() {
        deletion = nil
    }

    private func offerUndo(_ id: UUID) {
        guard onRestore != nil else { return }
        undoExpiration?.cancel()
        let offer = DeckUndo(subscriptionID: id)
        let animation = transitionAnimation
        withAnimation(animation) { undo = offer }
        let pending = $undo
        let expiration = DispatchWorkItem {
            if pending.wrappedValue?.token == offer.token {
                withAnimation(animation) { pending.wrappedValue = nil }
            }
        }
        undoExpiration = expiration
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: expiration)
    }

    private func undoBanner(_ offer: DeckUndo) -> some View {
        let action = LedgerPalette.rgb(0xC7DAFF)
        return HStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.body.weight(.semibold))
                .foregroundColor(action)
                .accessibilityHidden(true)
            Text("已移到最近删除")
                .font(.subheadline)
                .foregroundColor(.white)
            Spacer(minLength: 0)
            Button("撤销") { restore(offer) }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(action)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(LedgerCapsulePressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LedgerPalette.rgb(0x1C2234)))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        .frame(maxWidth: 420)
        .padding(16)
        .transition(limitsMotion ? .opacity : .opacity.combined(with: .offset(x: 0, y: 10)))
    }

    private func restore(_ offer: DeckUndo) {
        guard undo?.token == offer.token, let onRestore = onRestore else { return }
        do {
            try withAnimation(transitionAnimation) {
                try onRestore(offer.subscriptionID)
                if deletion?.record.id == offer.subscriptionID { clearDeletionEffect() }
                undo = nil
            }
            undoExpiration?.cancel()
            undoExpiration = nil
            highlightInsertion(offer.subscriptionID, force: true)
            selectionFeedback()
            LedgerPlatform.announce(LedgerLocalization.text("订阅已恢复。"))
        } catch {
            alert = .failure(LedgerLocalization.text("无法撤销删除"), error.localizedDescription)
        }
    }

    private func highlightInsertion(_ id: UUID?, force: Bool = false) {
        guard let id = id, force || lastHandledInsertion != id else { return }
        // Undo runs before the restored snapshot arrives. It already belongs
        // to the visible deck, so preserve the user's current search there.
        if !force {
            guard let record = snapshot.subscriptions.first(where: { $0.id == id }) else { return }
            revealInDeck(record)
        }
        lastHandledInsertion = id
        coverCue = .arrive
        spotlight = id
        if limitsMotion { return }
        insertionHighlight = id
        let target = $insertionHighlight
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.44 * speedFactor) {
            guard target.wrappedValue == id else { return }
            withAnimation(.easeOut(duration: 0.22)) { target.wrappedValue = nil }
        }
    }

    private func isInserting(_ id: UUID) -> Bool {
        insertionHighlight == id || (insertedCardID == id && lastHandledInsertion != id)
    }

    private func leaveAfterSaving(_ id: UUID, _ save: () throws -> Void) throws {
        try withAnimation(transitionAnimation) {
            try save()
            if expandedID == id { updateSelection(nil) }
        }
        exitReordering()
        LedgerPlatform.moveAccessibilityFocus()
    }

    private func makeAlert(_ item: DeckAlert) -> Alert {
        switch item {
        case .delete(let record):
            return Alert(
                title: Text(LedgerLocalization.format("删除「%@」？", record.name)),
                message: Text("订阅会移至「最近删除」，30 天内可恢复。已记录的付款和退款会保留。请在商家页面取消实际订阅。"),
                primaryButton: .destructive(Text("删除")) {
                    DispatchQueue.main.async { delete(record) }
                },
                secondaryButton: .cancel(Text("取消")) { pendingDelete = nil }
            )
        case .failure(let title, let message):
            return Alert(title: Text(title), message: Text(message), dismissButton: .default(Text("好")))
        }
    }
}

private struct DeckEmptyIllustration: View {
    let symbol: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            shape.fill(LedgerPalette.accent.opacity(0.22))
                .rotationEffect(.degrees(-13)).offset(x: -9, y: -10)
            shape.fill(LedgerPalette.accent)
                .rotationEffect(.degrees(8)).offset(x: 8, y: -5)
            shape.fill(LedgerPalette.heroBackground)
                .overlay(Image(systemName: symbol).font(.title2).foregroundColor(LedgerPalette.heroForeground))
                .offset(y: 6)
        }
        .frame(width: 92, height: 58)
        .padding(.vertical, 18)
        .accessibilityHidden(true)
    }
}

// Keep projection work off the frame path during presses, drags and matched transitions.
private final class DeckTimelineCache: ObservableObject {
    private var previous: LedgerSnapshot?
    private var date: Date?
    private var result: OrbitTimeline?

    func value(for snapshot: LedgerSnapshot, today: Date) -> OrbitTimeline {
        if let result = result, date == today, previous == snapshot { return result }
        let timeline = OrbitTimeline(snapshot: snapshot, today: today)
        previous = snapshot
        date = today
        result = timeline
        return timeline
    }
}

private struct DeckMetrics {
    let width: CGFloat
    let sizeCategory: ContentSizeCategory
    var density: DeckDensity = .standard
    var isTimeline = false

    var usesProportionalFace: Bool {
        switch sizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return false
        default: return !sizeCategory.isAccessibilityCategory
        }
    }

    var gutter: CGFloat { width < 366 ? 11 : 16 }
    var rail: CGFloat { sizeCategory.isAccessibilityCategory ? 0 : 44 }
    var railGap: CGFloat { rail > 0 ? (width < 366 ? 3 : 6) : 0 }
    var rowSpacing: CGFloat { density == .compact ? 8 : (density == .spacious ? 15 : 11) }
    var contentWidth: CGFloat { max(1, min(620, width - 2 * gutter)) }
    var cardWidth: CGFloat { max(1, contentWidth - (isTimeline ? rail + railGap : 0)) }
    var faceHeight: CGFloat { max(157, cardWidth / SubscriptionCardFace.aspectRatio) }
    var stripHeight: CGFloat { density.exposedHeight }
    var pitch: CGFloat { cardWidth + 2 * gutter + 6 }
}

enum DeckDensity: String, CaseIterable, Identifiable {
    case compact, standard, spacious
    var id: String { rawValue }
    var title: String {
        switch self {
        case .compact: return LedgerLocalization.text("紧凑")
        case .standard: return LedgerLocalization.text("标准")
        case .spacious: return LedgerLocalization.text("舒展")
        }
    }
    var exposedHeight: CGFloat {
        switch self {
        case .compact: return 74
        case .standard: return 90
        case .spacious: return 106
        }
    }
}

private enum DeckInteraction: Equatable {
    case stacked, pressed(UUID), expanding(UUID), expanded(UUID)
    case collapsing(UUID), reordering

    var transitionsSelection: Bool {
        switch self {
        case .expanding, .collapsing: return true
        default: return false
        }
    }

    var selection: UUID? {
        switch self {
        case .expanding(let id), .expanded(let id): return id
        default: return nil
        }
    }

    var departingSelection: UUID? {
        switch self {
        case .collapsing(let id): return id
        default: return nil
        }
    }
}

private enum DeckMotion {
    static let movePreview = Animation.interactiveSpring(response: 0.26, dampingFraction: 0.94, blendDuration: 0.12)

    static func neighbor(from index: Int?, by offset: Int, count: Int) -> Int? {
        guard let index = index, (0..<count).contains(index + offset) else { return nil }
        return index + offset
    }

}

/// The published frame is the presentation position, not the goal. A new
/// touch stops the display link and uses exactly that frame as its origin.
@MainActor private final class DeckDetailMotion: ObservableObject {
    @Published private(set) var frame = MotionPhysics.Frame()
    weak var host: UIView?
    private let clock = LedgerDisplayClock()
    private var contact: MotionPhysics.Drag?
    private var animatedContact = false

    func track(_ value: DragGesture.Value, edge: Bool, pitch: CGFloat, rtl: Bool, canPage: Bool, animate: Bool) {
        if contact == nil {
            let gesture = MotionPhysics.Drag(origin: frame, translation: value.translation,
                                             edge: edge, pitch: pitch, rtl: rtl, canPage: canPage)
            contact = gesture
            guard gesture.axis != .scroll else { return }
            clock.stop()
            animatedContact = animate
        }
        guard contact?.axis != .scroll else { return }
        let next = contact?.update(value.translation, at: value.time.timeIntervalSinceReferenceDate)
        if animatedContact, let next = next, next != frame { frame = next }
    }

    func end(_ value: DragGesture.Value) -> MotionPhysics.Release? {
        guard var gesture = contact else { return nil }
        contact = nil
        guard gesture.axis != .scroll else { return nil }
        let final = gesture.update(value.translation, at: value.time.timeIntervalSinceReferenceDate)
        if animatedContact && frame != final { frame = final }
        return gesture.release(final, predicted: value.predictedEndTranslation)
    }

    func cancelContact(speedFactor: Double) {
        guard let gesture = contact else { return }
        contact = nil
        guard gesture.axis != .scroll else { return }
        settle(velocity: .init(), speedFactor: speedFactor)
    }

    func turn(by distance: CGFloat, velocity: MotionPhysics.Frame, speedFactor: Double) {
        contact = nil
        frame = MotionPhysics.Frame(page: frame.page + distance)
        settle(velocity: velocity, speedFactor: speedFactor)
    }

    func settle(velocity: MotionPhysics.Frame, speedFactor: Double) {
        guard frame != .init(), let host = host, host.window != nil else { reset(); return }
        let spring = MotionPhysics.Spring(initial: frame, velocity: velocity, speedFactor: speedFactor)
        let start = CACurrentMediaTime()
        clock.start(for: host) { [weak self] time in
            guard let self = self else { return }
            let next = spring.sample(at: time - start)
            if self.frame != next { self.frame = next }
            if next == .init() { self.clock.stop() }
        }
    }

    func reset() {
        clock.stop()
        contact = nil
        if frame != .init() { frame = .init() }
    }
}

private struct DeckMotionAnchor: UIViewRepresentable {
    let motion: DeckDetailMotion

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        motion.host = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { motion.host = view }
}

private struct DeckBackdropMotion: ViewModifier {
    @ObservedObject var motion: DeckDetailMotion
    let visible: Bool
    let opacity: Double

    func body(content: Content) -> some View {
        let reveal = min(1, Double(motion.frame.pull) / 198)
        // Keep matched geometry destinations mounted but completely invisible
        // at rest. Only the exposed margin reveals the deck during dismissal.
        return content.opacity(visible ? opacity : reveal * 0.9)
    }
}

private struct DeckPullMotion: ViewModifier {
    @ObservedObject var motion: DeckDetailMotion

    func body(content: Content) -> some View {
        let pull = min(1, motion.frame.pull / 205)
        return content
            .scaleEffect(1 - 0.055 * pull, anchor: .top)
            .offset(motion.frame.dismissal)
    }
}

private struct DeckFactsMotion: ViewModifier {
    @ObservedObject var motion: DeckDetailMotion
    let pitch: CGFloat

    func body(content: Content) -> some View {
        let distance = motion.frame.page
        let progress = min(1, abs(distance) / pitch)
        return content
            .offset(x: distance * 0.15, y: progress * 7)
            .opacity(1 - Double(progress) * 0.9)
            .allowsHitTesting(progress < 0.20)
    }
}

/// Capture the filtered order once per selection, never on a display tick.
private struct DeckPages {
    let records: [Subscription]
    let index: Int?
    let rtl: Bool

    init(records: [Subscription], selected: UUID, rtl: Bool) {
        self.records = records
        self.index = records.firstIndex { $0.id == selected }
        self.rtl = rtl
    }

    func physical(_ offset: Int) -> Subscription? {
        guard let index = index, records.count > 1 else { return nil }
        let delta = (rtl ? -offset : offset) % records.count
        return records[(index + delta + records.count) % records.count]
    }
}

private struct DeckHeroTrack<Hero: View, Neighbor: View>: View {
    @ObservedObject var motion: DeckDetailMotion
    let size: CGSize
    let pitch: CGFloat
    let face: (CGSize) -> Hero
    let adjacent: (Int) -> Neighbor

    var body: some View {
        let x = motion.frame.page
        let pair = motion.frame.neighbors(pitch: pitch)
        return face(motion.frame.travel(in: size))
            .overlay(Group {
                if pair.near != 0 { side(pair.near) }
                if pair.fraction > 0.0005 { side(pair.far) }
            })
            .offset(x: x)
    }

    private func side(_ index: Int) -> some View {
        adjacent(index)
            .offset(x: CGFloat(index) * pitch)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct DeckAtmosphere: View {
    @ObservedObject var motion: DeckDetailMotion
    let pitch: CGFloat
    let visible: Bool
    let tint: (Int) -> Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let pair = motion.frame.neighbors(pitch: pitch)
        return ZStack {
            LedgerCanvas(surface: .inspector)
            if !solid && contrast == .standard {
                wash(tint(pair.near)).opacity(1 - pair.fraction)
                if pair.fraction > 0 { wash(tint(pair.far)).opacity(pair.fraction) }
            }
        }
        .opacity(visible ? 1 : 0)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func wash(_ accent: Color) -> some View {
        GeometryReader { canvas in
            let radius = max(1, canvas.size.width * 0.94)
            RadialGradient(gradient: Gradient(colors: [
                accent.opacity(scheme == .dark ? 0.28 : 0.23), accent.opacity(0)
            ]), center: UnitPoint(x: 0.70, y: 0.24), startRadius: 0, endRadius: radius)
        }
    }
}

private struct DeckLift {
    let source: UUID
    let baseOrder: [UUID]
    let sourceIndex: Int
    let originFrame: CGRect
    let slotFrames: [CGRect?]
    var targetIndex: Int
    var landingFrame: CGRect?
    let motion = DeckLiftMotion()
    let token = UUID()

    func preview(_ cards: [Subscription]) -> [Subscription] {
        guard sourceIndex != targetIndex else { return cards }
        var result = cards
        let record = result.remove(at: sourceIndex)
        result.insert(record, at: targetIndex)
        return result
    }

    func acceptsOrder(_ ids: [UUID]) -> Bool {
        guard landingFrame != nil, sourceIndex != targetIndex else { return ids == baseOrder }
        var expected = baseOrder
        expected.remove(at: sourceIndex)
        expected.insert(source, at: targetIndex)
        return ids == expected
    }

    func slot(near point: CGPoint) -> Int? {
        if let current = slotFrames[targetIndex], current.insetBy(dx: -6, dy: -6).contains(point) {
            return targetIndex
        }
        var closest: Int?
        var closestDistance = CGFloat.infinity
        for (index, frame) in slotFrames.enumerated() {
            guard let frame = frame else { continue }
            if frame.contains(point) { return index }
            let candidate = distance(from: point, to: frame)
            if closest == nil || candidate < closestDistance {
                closest = index
                closestDistance = candidate
            }
        }
        return closest
    }

    private func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let x = point.x - rect.midX
        let y = point.y - rect.midY
        return x * x + y * y
    }
}

private final class DeckLiftMotion: ObservableObject {
    // Only the floating card observes the drag, so the deck's rows stay still between slots.
    @Published private(set) var translation = CGSize.zero

    func move(to value: CGSize) {
        if translation != value { translation = value }
    }
}

private struct DeckFloatingPosition: ViewModifier {
    @ObservedObject var motion: DeckLiftMotion
    let origin: CGRect
    let landing: CGRect?

    func body(content: Content) -> some View {
        content.position(x: landing?.midX ?? origin.midX + motion.translation.width,
                         y: (landing?.minY ?? origin.minY + motion.translation.height) + origin.height / 2)
    }
}

private struct DeckCardFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct DeckViewportFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private struct DeckVisibleSelection: PreferenceKey {
    static let defaultValue: UUID? = nil
    static func reduce(value: inout UUID?, nextValue: () -> UUID?) { value = nextValue() ?? value }
}

private struct DeckSnapshotFrame: Equatable {
    let id: UUID
    let frame: CGRect
    let foreground: Bool

    var canCapture: Bool {
        frame.width.isFinite && frame.height.isFinite && frame.width >= 48 && frame.height >= 40
    }
}

private struct DeckSnapshotLocation: PreferenceKey {
    static let defaultValue: DeckSnapshotFrame? = nil

    static func reduce(value: inout DeckSnapshotFrame?, nextValue: () -> DeckSnapshotFrame?) {
        if let next = nextValue(), next.foreground || value == nil { value = next }
    }
}

private struct DeckDeletion {
    let record: Subscription
    let index: Int
    let frame: CGRect
    let snapshot: LedgerCardShredSnapshot
    let style: LedgerCardShredStyle
    let profile: OrbitDissolve
    let duration: TimeInterval
    var holdsSeat: Bool
    let token = UUID()
}

private struct DeckUndo {
    let subscriptionID: UUID
    let token = UUID()
}

private struct DeckDetailOffset: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private enum DeckDetailCoordinates {
    static let space = "subscription-detail-scroll"
    static let start = "subscription-detail-start"
}

private struct DeckDetailScroller<Content: View, Compact: View>: View {
    let recordID: UUID
    let motion: DeckDetailMotion
    let compactAfter: CGFloat
    let onCompactChange: (Bool) -> Void
    let content: (Bool) -> Content
    let compact: (Bool) -> Compact
    @State private var position: CGFloat = 0

    init(recordID: UUID, motion: DeckDetailMotion, compactAfter: CGFloat, onCompactChange: @escaping (Bool) -> Void,
         @ViewBuilder content: @escaping (Bool) -> Content,
         @ViewBuilder compact: @escaping (Bool) -> Compact) {
        self.recordID = recordID
        self.motion = motion
        self.compactAfter = compactAfter
        self.onCompactChange = onCompactChange
        self.content = content
        self.compact = compact
    }

    var body: some View {
        let pinned = -position >= compactAfter + 16
        ScrollViewReader { reader in
            ScrollView {
                content(pinned)
                    .modifier(DeckPullCompensation(motion: motion, overscroll: max(0, position)))
                    .id(DeckDetailCoordinates.start)
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: DeckDetailOffset.self, value: geometry.frame(in: .named(DeckDetailCoordinates.space)).minY)
                    })
            }
            .coordinateSpace(name: DeckDetailCoordinates.space)
            .onPreferenceChange(DeckDetailOffset.self) { position = $0 }
            .onChange(of: pinned, perform: onCompactChange)
            .onChange(of: recordID) { _ in
                position = 0
                reader.scrollTo(DeckDetailCoordinates.start, anchor: .top)
            }
            .overlay(
                compact(pinned)
                    .opacity(Double(min(1, max(0, (-position - compactAfter) / 32))))
                    .allowsHitTesting(pinned)
                    .accessibilityHidden(!pinned),
                alignment: .top
            )
        }
    }
}

/// ScrollView rubber-bands even during a simultaneous downward card drag.
/// Subtract only that overscroll so the hero travels once with the finger.
private struct DeckPullCompensation: ViewModifier {
    @ObservedObject var motion: DeckDetailMotion
    let overscroll: CGFloat

    func body(content: Content) -> some View {
        content.offset(y: -min(overscroll, motion.frame.dismissal.height))
    }
}

private struct DeckCardPressStyle: ButtonStyle {
    let enabled: Bool
    let changed: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(enabled && configuration.isPressed ? 0.985 : 1)
            .animation(enabled ? .interactiveSpring(response: 0.23, dampingFraction: 0.94, blendDuration: 0.12) : nil,
                       value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { changed($0) }
    }
}

private struct DeckAnimationObserver: AnimatableModifier {
    private let target: CGFloat
    let complete: (CGFloat) -> Void
    var animatableData: CGFloat {
        didSet {
            guard animatableData == target else { return }
            let value = target
            let didFinish = complete
            DispatchQueue.main.async { didFinish(value) }
        }
    }

    init(value: CGFloat, complete: @escaping (CGFloat) -> Void) {
        target = value
        animatableData = value
        self.complete = complete
    }

    func body(content: Content) -> some View { content }
}

private struct DeckMoveAction: ViewModifier {
    let title: String
    let target: UUID?
    let move: (UUID) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if let target = target {
            content.accessibilityAction(named: Text(title)) { move(target) }
        } else {
            content
        }
    }
}

private enum DeckAlert: Identifiable {
    case delete(Subscription)
    case failure(String, String)

    var id: String {
        switch self {
        case .delete(let record): return record.id.uuidString
        case .failure(let title, let message): return "\(title)\n\(message)"
        }
    }
}
