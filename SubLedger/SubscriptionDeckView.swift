import Combine
import SwiftUI

struct SubscriptionDeckView: View {
    let snapshot: LedgerSnapshot
    let onAdd: () -> Void
    let onEdit: (Subscription) -> Void
    let onMove: (UUID, UUID) throws -> Void
    let onArchive: (UUID, Bool) throws -> Void
    let onDelete: (UUID) throws -> Void
    let onSettings: () -> Void
    var onFilters: (() -> Void)? = nil
    var onPayments: ((Subscription) -> Void)? = nil
    var onLifecycle: ((Subscription) -> Void)? = nil
    var onCopy: ((Subscription) -> Void)? = nil
    var onTheme: ((Subscription) -> Void)? = nil
    var onTracking: ((Subscription, Bool) -> Void)? = nil
    var selection: Binding<UUID?>? = nil
    var onRestore: ((UUID) throws -> Void)? = nil
    var insertedCardID: UUID? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.displayScale) private var displayScale
    #if !os(macOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @Namespace private var faceGeometry
    @AppStorage("subscriptionDeckDensity") private var densityRaw = DeckDensity.standard.rawValue
    @AppStorage("cardHaptics") private var haptics = true
    @AppStorage("cardSounds") private var sounds = false
    @AppStorage("cardTilt") private var tilt = true
    @AppStorage("cardReduceOnLowPower") private var reduceOnLowPower = true
    @AppStorage("cardDeleteEffect") private var deletionStyleRaw = LedgerCardShredStyle.shred.rawValue
    @AppStorage("cardAnimationSpeed") private var animationSpeed = "standard"
    @SceneStorage("subscriptionDeckMode") private var modeRaw = DeckMode.stack.rawValue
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
    @State private var dismissalOffset: CGSize = .zero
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
    @State private var hoverID: UUID?
    @State private var hoverVector: CGSize = .zero
    #if DEBUG
    @State private var selectedSmokeDetail = false
    @State private var startedSmokeDeletion = false
    @State private var smokeDeletionToken: UUID?
    #endif

    private static let deckSpace = "subscription-deck-canvas"

    private var expandedID: UUID? {
        if let selection = selection { return selection.wrappedValue }
        return localSelection
    }

    private var density: DeckDensity { DeckDensity(rawValue: densityRaw) ?? .standard }
    private var mode: DeckMode { DeckMode(rawValue: modeRaw) ?? .stack }
    private var limitsMotion: Bool { reduceMotion || (reduceOnLowPower && lowPower) }
    private var allowsMotion: Bool { !limitsMotion && scenePhase == .active }
    private var deletionStyle: LedgerCardShredStyle {
        let style = LedgerCardShredStyle(rawValue: deletionStyleRaw) ?? .shred
        return style != .none && limitsMotion ? .fade : style
    }
    private var speedFactor: Double { animationSpeed == "simple" ? 0.80 : (animationSpeed == "immersive" ? 1.14 : 1) }
    private var transitionAnimation: Animation? {
        #if os(macOS)
        let response = 0.30
        #else
        let response = 0.37
        #endif
        return limitsMotion ? nil : .interactiveSpring(response: response * speedFactor, dampingFraction: 0.93,
                                                         blendDuration: 0.12)
    }

    var body: some View {
        let base = cards
        let order = base.map(\.id)
        return GeometryReader { proxy in
            content(width: proxy.size.width, base: base, order: order)
        }
        .background(LedgerCanvas(surface: .deck).ignoresSafeArea())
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
                #if DEBUG
                smokeDeletionToken = nil
                #endif
                restoreTransientGestures()
                lift = nil
                clearDeletionEffect()
                finishTransition(transitionNumber)
            }
        }
        .onChange(of: limitsMotion) { limited in
            if limited {
                clearDeletionEffect()
                lift = nil
                endHover()
                finishTransition(transitionNumber)
            }
        }
        #if DEBUG
        .onChange(of: armedSmokeDeletionID) { id in
            if id != nil { startSmokeDeletionIfReady() }
            else { smokeDeletionToken = nil }
        }
        #endif
        .onChange(of: insertedCardID) { id in highlightInsertion(id) }
        .onChange(of: order) { ids in
            if let expandedID = expandedID, !ids.contains(expandedID) { setExpanded(nil) }
            if let lift = lift, !lift.acceptsOrder(ids) { self.lift = nil }
            if let focused = reorderFocus, !ids.contains(focused) { exitReordering() }
        }
        .onChange(of: query) { _ in
            exitReordering()
            clearDeletionEffect()
            endHover()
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
            if !active { restoreDismissal() }
        }
        .onDisappear {
            #if DEBUG
            smokeDeletionToken = nil
            #endif
            cancelSelectionWork()
            lift = nil
            interaction = expandedID.map(DeckInteraction.expanded) ?? .stacked
            detailChromeVisible = expandedID != nil
            returningHero = nil
            dismissalOffset = .zero
            clearDeletionEffect()
            undoExpiration?.cancel()
            undoExpiration = nil
            undo = nil
        }
        .alert(item: $alert, content: makeAlert)
    }

    private var cards: [Subscription] {
        let tokens = searchTokens
        return snapshot.subscriptions.filter { subscription in
            guard subscription.isArchived == showsArchive else { return false }
            guard !tokens.isEmpty else { return true }
            let state = LedgerAnalytics.lifecycleState(for: subscription, in: snapshot, on: today)
            let fields = [subscription.name, subscription.notes, subscription.currencyCode, subscription.managementURL,
                          subscription.category.title, subscription.status.title, state.phase.title, state.primaryTitle,
                          state.renewalMode.title, state.billing?.state.title ?? "", subscription.cycle.title,
                          subscription.planName ?? "", subscription.paymentMethod ?? ""]
            return tokens.allSatisfy { token in fields.contains { $0.localizedStandardContains(token) } }
        }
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
        let hasInspector = canShowInspector(width) && (!snapshot.subscriptions.isEmpty || deletion != nil)
        let deckWidth = hasInspector ? min(600, width * 0.48) : width
        let deckMetrics = DeckMetrics(width: deckWidth, sizeCategory: sizeCategory, density: density, mode: mode, hasInspector: hasInspector)
        let inspectorMetrics = DeckMetrics(width: max(0, width - deckWidth - 1), sizeCategory: sizeCategory)
        let detailMetrics = hasInspector ? inspectorMetrics : DeckMetrics(width: width, sizeCategory: sizeCategory)
        let focusedDeletion = deletion?.style == .shred
        let departing = interaction.departingSelection.flatMap { id in
            id == expanded?.id ? nil : base.first { $0.id == id }
        }
        let detailRecords = [departing, expanded].compactMap { $0 }

        return ZStack(alignment: .top) {
            HStack(spacing: 0) {
                deckPage(visible, base: base, order: order, metrics: deckMetrics)
                    .frame(width: hasInspector ? deckWidth : nil)
                    .opacity(hasInspector || expanded == nil ? (deletion?.holdsSeat == true && !focusedDeletion && !limitsMotion ? 0.89 : 1) : deckBackdropOpacity)
                    .allowsHitTesting(hasInspector || expanded == nil)
                    .accessibilityHidden(!hasInspector && expanded != nil)

                if hasInspector {
                    Rectangle()
                        .fill(LedgerPalette.divider)
                        .frame(width: 1)
                        .accessibilityHidden(true)
                    DeckInspectorPreview(snapshot: snapshot, cardIDs: order, today: today, searching: !searchTokens.isEmpty)
                        .equatable()
                        .opacity(expanded == nil ? 1 : 0)
                        .allowsHitTesting(expanded == nil)
                        .accessibilityHidden(expanded != nil)
                        .background(LedgerCanvas(surface: .inspector))
                }
            }
            .allowsHitTesting(!focusedDeletion)
            .accessibilityHidden(focusedDeletion)

            ForEach(detailRecords) { record in
                let presented = expanded?.id == record.id
                detailPage(record, metrics: detailMetrics, allowsPullToClose: !hasInspector, presented: presented)
                    .frame(width: detailMetrics.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hasInspector ? .trailing : .top)
                    .offset(limitsMotion || (!presented && expanded != nil) ? .zero : dismissalOffset)
                    .allowsHitTesting(presented)
                    .accessibilityHidden(!presented)
                    .zIndex(1)
                    .transition(.identity)
            }
            if let lift = lift, let record = base.first(where: { $0.id == lift.source }) {
                floatingCard(record, lift: lift, metrics: deckMetrics)
                    .zIndex(2)
            }
            if let deletion = deletion {
                LedgerCardShredView(snapshot: deletion.snapshot, cardFrame: deletion.frame, style: deletion.style,
                                    duration: deletion.duration, sound: sounds,
                                    onCut: { releaseDeletionSeat(deletion.token) }, onComplete: { finishDeletion(deletion.token) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(deletion.token)
                    .zIndex(3)
            }
            if let undo = undo, onRestore != nil {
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
        .onChange(of: hasInspector) { _ in
            restoreTransientGestures()
            lift = nil
            clearDeletionEffect()
            finishTransition(transitionNumber)
        }
        .onAppear { configureSmoke(inspector: hasInspector, visible: base) }
    }

    private func canShowInspector(_ width: CGFloat) -> Bool {
        guard width >= 675, !sizeCategory.isAccessibilityCategory else { return false }
        #if os(macOS)
        return true
        #else
        return verticalSizeClass != .compact
        #endif
    }

    private var deckBackdropOpacity: Double {
        DeckMotion.backdropOpacity(for: dismissalOffset)
    }

    private func deckPage(_ visible: [Subscription], base: [Subscription], order: [UUID], metrics: DeckMetrics) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(base, metrics: metrics)

                if visible.isEmpty {
                    emptyState
                } else if metrics.columns > 1 {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: metrics.columns), spacing: 12) {
                        deckRows(visible, order: order, metrics: metrics)
                    }
                } else {
                    LazyVStack(spacing: metrics.rowSpacing) {
                        deckRows(visible, order: order, metrics: metrics)
                    }
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .background(GeometryReader { geometry in
            Color.clear.preference(key: DeckViewportFrame.self, value: geometry.frame(in: .named(Self.deckSpace)))
        })
    }

    private func deckRows(_ visible: [Subscription], order: [UUID], metrics: DeckMetrics) -> some View {
        ForEach(Array(visible.enumerated()), id: \.element.id) { index, record in
            deckRow(record, index: index, in: visible, order: order, metrics: metrics)
                .zIndex(Double(index))
                .transition(cardTransition)
        }
    }

    @ViewBuilder private func deckRow(_ record: Subscription, index: Int, in visible: [Subscription],
                                      order: [UUID], metrics: DeckMetrics) -> some View {
        if deletion?.record.id == record.id && deletion?.holdsSeat == true && !order.contains(record.id) {
            if metrics.usesProportionalFace {
                Color.clear.frame(height: metrics.clipsCard(at: index, count: visible.count) ? metrics.stripHeight : metrics.faceHeight)
            } else {
                cardFace(record, display: presentation(for: record), metrics: metrics).hidden()
            }
        } else {
            deckCard(record, index: index, in: visible, order: order, metrics: metrics)
        }
    }

    private var cardTransition: AnyTransition {
        if limitsMotion { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: 0, y: 20)).combined(with: .scale(scale: 0.95)),
                           removal: .opacity.combined(with: .offset(x: 26, y: -8)).combined(with: .scale(scale: 0.97)))
    }

    private func header(_ records: [Subscription], metrics: DeckMetrics) -> some View {
        let title = metrics.contentWidth < 340 ? LedgerLocalization.text("订阅") : LedgerLocalization.text("订阅卡片")
        let heading = VStack(alignment: .leading, spacing: 4) {
            Text(showsArchive ? LedgerLocalization.text("已归档") : title)
                .font(.largeTitle.weight(.bold))
                .foregroundColor(LedgerPalette.ink)
                .minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(showsArchive ? LedgerLocalization.text("已归档") : LedgerLocalization.text("订阅卡片")))
                .accessibilityAddTraits(.isHeader)
            Label(reorderFocus == nil ? LedgerLocalization.format("%lld 张卡片", records.count) : LedgerLocalization.text("拖动手柄调整顺序"),
                  systemImage: reorderFocus == nil ? mode.symbol : "arrow.up.arrow.down")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundColor(LedgerPalette.accent)
        }

        return VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                heading
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !showsArchive && reorderFocus == nil {
                    addControl(labeled: metrics.contentWidth >= 550 && !sizeCategory.isAccessibilityCategory)
                        .opacity(showsSearch ? 0 : 1)
                        .allowsHitTesting(!showsSearch)
                        .accessibilityHidden(showsSearch)
                }
            }
            if let focused = reorderFocus {
                reorderControls(focused, visible: records)
            } else {
                browsingControls(records, metrics: metrics)
                if showsSearch && searchTokens.isEmpty && !records.isEmpty {
                    searchSuggestions(records)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func browsingControls(_ records: [Subscription], metrics: DeckMetrics) -> some View {
        HStack(spacing: 10) {
            searchCapsule(showsLabel: metrics.contentWidth >= 280 && !sizeCategory.isAccessibilityCategory)
                .frame(maxWidth: .infinity)
                .background(Color.clear.ledgerCapsuleSurface().allowsHitTesting(false).accessibilityHidden(true))
                #if DEBUG
                .background(GeometryReader { geometry in
                    Color.clear
                        .onAppear { markExpandedSearch(width: geometry.size.width) }
                        .onChange(of: geometry.size.width) { markExpandedSearch(width: $0) }
                }.allowsHitTesting(false))
                #endif

            if showsSearch {
                Button { setSearch(false) } label: {
                    toolIcon("xmark", color: LedgerPalette.heroForeground)
                        .background(Circle().fill(LedgerPalette.heroBackground))
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(Text("关闭搜索"))
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else {
                cardTools(records)
                    .fixedSize()
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .trailing)))
            }
        }
    }

    private func cardTools(_ records: [Subscription]) -> some View {
        HStack(spacing: 0) {
            Button { switchArchive(!showsArchive) } label: {
                toolIcon(showsArchive ? "archivebox.fill" : "archivebox")
                    .background(Capsule().fill(showsArchive ? LedgerPalette.accentFill : Color.clear))
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text(showsArchive ? LedgerLocalization.text("返回卡片") : LedgerLocalization.text("归档")))
            .accessibilityAddTraits(showsArchive ? .isSelected : [])

            Menu {
                Picker("显示方式", selection: $modeRaw) {
                    ForEach(DeckMode.allCases) { option in Label(option.title, systemImage: option.symbol).tag(option.rawValue) }
                }
                Picker("堆叠密度", selection: $densityRaw) {
                    ForEach(DeckDensity.allCases) { option in Text(option.title).tag(option.rawValue) }
                }
                if canReorder, records.count > 1, let first = records.first {
                    Button { enterReordering(first.id) } label: { Label("调整顺序", systemImage: "arrow.up.arrow.down") }
                }
                if let onFilters = onFilters {
                    Button(action: onFilters) { Label("高级筛选", systemImage: "line.horizontal.3.decrease.circle") }
                }
            } label: { toolIcon("slider.horizontal.3") }
            #if os(macOS)
            .menuStyle(BorderlessButtonMenuStyle())
            .menuIndicator(.hidden)
            #endif
            .accessibilityLabel(Text("卡片视图选项"))

            Button(action: onSettings) { toolIcon("gearshape") }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityLabel(Text("设置"))
        }
        .padding(.horizontal, 4)
        .ledgerCapsuleSurface()
    }

    private func addControl(labeled: Bool) -> some View {
        Button(action: onAdd) {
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
            .foregroundColor(LedgerPalette.heroForeground)
            .frame(minWidth: 44, minHeight: 44)
            .background(Capsule().fill(LedgerPalette.heroBackground))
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

    private func updateHover(_ id: UUID, point: CGPoint?, metrics: DeckMetrics) {
        guard let point = point, allowsMotion, expandedID == nil, lift == nil else {
            if hoverID == id { endHover() }
            return
        }
        let x = min(1, max(-1, point.x / metrics.cardWidth * 2 - 1))
        let y = min(1, max(-1, point.y / metrics.faceHeight * 2 - 1))
        if hoverID != id {
            withAnimation(.easeOut(duration: 0.22)) {
                hoverID = id
                hoverVector = CGSize(width: x, height: y)
            }
        } else if abs(hoverVector.width - x) >= 0.08 || abs(hoverVector.height - y) >= 0.08 {
            hoverVector = CGSize(width: x, height: y)
        }
    }

    private func endHover() {
        guard hoverID != nil else { return }
        withAnimation(limitsMotion ? nil : .easeOut(duration: 0.24)) {
            hoverID = nil
            hoverVector = .zero
        }
    }

    @ViewBuilder private func searchCapsule(showsLabel: Bool) -> some View {
        if showsSearch {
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
        } else {
            Button { setSearch(true) } label: {
                HStack(spacing: 7) {
                    searchSymbol
                    if showsLabel {
                        Text("搜索卡片")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundColor(LedgerPalette.muted)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel(Text("搜索卡片"))
        }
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

    private func deckCard(_ record: Subscription, index: Int, in visible: [Subscription],
                          order: [UUID], metrics: DeckMetrics) -> some View {
        let clipped = metrics.clipsCard(at: index, count: visible.count)
        let display = presentation(for: record)
        let selected = expandedID == record.id
        let lifted = lift?.source == record.id
        let focused = reorderFocus == record.id
        let orderIndex = canReorder && lift == nil ? order.firstIndex(of: record.id) : nil
        let moveUp = orderIndex.flatMap { $0 > 0 ? order[$0 - 1] : nil }
        let moveDown = orderIndex.flatMap { $0 + 1 < order.count ? order[$0 + 1] : nil }
        let accessParts: [String?] = [display.status, display.priceAccessibilityDescription(for: record), display.summary]
        let accessValue = accessParts.compactMap { $0 }.joined(separator: "，")

        return Button {
            if reorderFocus != nil {
                reorderFocus = record.id
                selectionFeedback()
            } else {
                setExpanded(selected ? nil : record.id)
            }
        } label: {
            tappableFace(record, display: display, clipped: clipped, metrics: metrics, isSource: !selected)
                .opacity(selected || lifted || returningHero == record.id ? 0 : 1)
                .overlay(selectionSlot(record, selected: selected && metrics.hasInspector, lifted: lifted,
                                       clipped: clipped))
                .overlay(
                    cardHighlight(focused: focused && !lifted, inserted: insertionHighlight == record.id)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(DeckCardPressStyle(enabled: allowsMotion && !selected && reorderFocus == nil) { pressed in
            updatePress(record.id, pressed: pressed)
        })
        .modifier(DeckPointerTracking(enabled: allowsMotion && !clipped && !selected && reorderFocus == nil,
                                      changed: { point in updateHover(record.id, point: point, metrics: metrics) }))
        .overlay(reorderHandle(record, order: order), alignment: .topTrailing)
        .background(snapshotLocator(record.id, faceHeight: clipped ? metrics.faceHeight : nil, foreground: false))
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
        .accessibilityHint(Text(selected ? LedgerLocalization.text("关闭详情") : (reorderFocus == nil ? LedgerLocalization.text("打开卡片详情") : LedgerLocalization.text("选中此卡片以调整顺序"))))
        .accessibilityAddTraits(selected || focused ? .isSelected : [])
        .contextMenu {
            Button { onEdit(record) } label: { Label("编辑订阅", systemImage: "pencil") }
            if let onTheme = onTheme {
                Button { onTheme(record) } label: { Label("编辑外观", systemImage: "paintbrush") }
            }
            if let onCopy = onCopy {
                Button { onCopy(record) } label: { Label("复制卡片", systemImage: "plus.square.on.square") }
            }
            if canReorder && order.count > 1 {
                Button { enterReordering(record.id) } label: { Label("调整顺序", systemImage: "arrow.up.arrow.down") }
            }
            Button { toggleArchive(record) } label: {
                Label(record.isArchived ? LedgerLocalization.text("恢复卡片") : LedgerLocalization.text("归档卡片"), systemImage: "archivebox")
            }
            Button { askToDelete(record) } label: {
                Label("删除订阅", systemImage: "trash").foregroundColor(.red)
            }
        }
        .modifier(DeckMoveAction(title: LedgerLocalization.text("上移卡片"), target: moveUp) { move(record.id, to: $0) })
        .modifier(DeckMoveAction(title: LedgerLocalization.text("下移卡片"), target: moveDown) { move(record.id, to: $0) })
    }

    private func cardHighlight(focused: Bool, inserted: Bool) -> some View {
        RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius, style: .continuous)
            .strokeBorder(focused ? LedgerPalette.accent : LedgerPalette.accent.opacity(inserted ? 0.52 : 0), lineWidth: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func selectionSlot(_ record: Subscription, selected: Bool, lifted: Bool, clipped: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius, style: .continuous)
        return Group {
            if selected || lifted {
                HStack(spacing: 10) {
                    Image(systemName: record.category.symbol)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(LedgerPalette.panel))
                    Text(record.name).font(.headline).lineLimit(clipped ? 1 : 2)
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "arrow.up.arrow.down")
                }
                .foregroundColor(LedgerPalette.accent)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(shape.fill(LedgerPalette.accentFill))
                .overlay(shape.strokeBorder(LedgerPalette.accent.opacity(selected ? 0.42 : 0.26),
                                            style: StrokeStyle(lineWidth: 1, dash: lifted ? [5, 5] : [])))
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

    @ViewBuilder private func tappableFace(_ record: Subscription, display: SubscriptionPresentation, clipped: Bool,
                                           metrics: DeckMetrics, isSource: Bool) -> some View {
        if clipped {
            let strip = Color.clear.frame(height: metrics.stripHeight).frame(maxWidth: .infinity)
                .background(matchedFace(record, display: display, metrics: metrics, isSource: isSource, motion: false,
                                        exposedHeight: metrics.stripHeight)
                    .accessibilityHidden(true).allowsHitTesting(false), alignment: .top)
            if metrics.mode == .list {
                strip.clipShape(RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius, style: .continuous))
            } else { strip }
        } else {
            let hovered = hoverID == record.id && isSource && allowsMotion && expandedID == nil
            matchedFace(record, display: display, metrics: metrics, isSource: isSource,
                        motion: isSource && expandedID == nil && reorderFocus == nil, hovered: hovered)
                .offset(y: hovered ? -2 : 0)
                .scaleEffect(hovered ? 1.007 : 1)
                .rotation3DEffect(.degrees(hovered && tilt ? Double(hoverVector.width) * 2 : 0), axis: (x: 0, y: 1, z: 0))
        }
    }

    @ViewBuilder private func matchedFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                          isSource: Bool, motion: Bool, hovered: Bool = false,
                                          exposedHeight: CGFloat? = nil) -> some View {
        if limitsMotion {
            cardFace(record, display: display, metrics: metrics, exposedHeight: exposedHeight)
        } else {
            cardFace(record, display: display, metrics: metrics, motion: motion, hovered: hovered,
                     exposedHeight: exposedHeight)
                .matchedGeometryEffect(id: record.id, in: faceGeometry, properties: .frame, anchor: .top, isSource: isSource)
        }
    }

    @ViewBuilder private func cardFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                       lifted: Bool = false, motion: Bool = false, hovered: Bool = false,
                                       exposedHeight: CGFloat? = nil) -> some View {
        let face = SubscriptionCardFace(subscription: record, presentation: display,
                                        allowsMotion: motion && allowsMotion && deletion?.style != .shred
                                            && !interaction.transitionsSelection && !isInserting(record.id),
                                        allowsLighting: !limitsMotion,
                                        lightOffset: hovered ? hoverVector : .zero,
                                        exposedHeight: exposedHeight)
        let raised = lifted || hovered
        if metrics.usesProportionalFace {
            face.frame(height: metrics.faceHeight)
                .shadow(color: Color.black.opacity(raised ? 0.18 : 0.12), radius: raised ? 12 : 6, x: 0, y: raised ? 7 : 2)
        } else {
            face.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presentation(for record: Subscription) -> SubscriptionPresentation {
        if let cached = reorderPresentations[record.id] { return cached }
        let state = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: today)
        return SubscriptionPresentation(state: state, today: today)
    }

    private func detailPage(_ record: Subscription, metrics: DeckMetrics, allowsPullToClose: Bool, presented: Bool) -> some View {
        let display = presentation(for: record)
        let showsChrome = presented && detailChromeVisible
        return DeckDetailScroller(recordID: record.id, compactAfter: min(126, metrics.faceHeight * 0.54),
                                  onCompactChange: { compact in
            guard expandedID == record.id else { return }
            compactDetailID = compact ? record.id : nil
        }) { pinned in
            VStack(alignment: .leading, spacing: 16) {
                detailHeader(record, display: display, metrics: metrics, allowsPullToClose: allowsPullToClose && !pinned,
                             pinned: pinned, presented: presented, showsChrome: showsChrome)
                SubscriptionDetailView(
                    snapshot: snapshot,
                    subscription: record,
                    presentation: display,
                    onEdit: { onEdit(record) },
                    onPayments: onPayments.map { action in { action(record) } },
                    onLifecycle: onLifecycle.map { action in { action(record) } }
                )
                .opacity(showsChrome ? 1 : 0)
                .offset(y: showsChrome || limitsMotion ? 0 : 8)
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
                SubscriptionDetailCompactHeader(subscription: record, isTrialing: display.state.phase == .trial)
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
        .background(Group {
            if allowsPullToClose {
                LedgerCanvas(surface: .deck).opacity(showsChrome ? 1 : 0)
            }
        })
        .overlay(edgeBackGesture(enabled: allowsPullToClose && presented), alignment: .leading)
        .accessibilityAction(.escape) { setExpanded(nil) }
        .accessibilityIdentifier("subscription-detail")
        .onAppear { markDetail(record.id, inspector: !allowsPullToClose) }
        .onChange(of: record.id) { id in markDetail(id, inspector: !allowsPullToClose) }
        .onChange(of: allowsPullToClose) { phone in markDetail(record.id, inspector: !phone) }
    }

    private func detailHeader(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                              allowsPullToClose: Bool, pinned: Bool, presented: Bool, showsChrome: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                closeButton(compact: false)
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                detailMenu(record, display: display)
            }
            .opacity(showsChrome ? 1 : 0)
            .allowsHitTesting(showsChrome)
            .accessibilityHidden(!showsChrome)
            detailHero(record, display: display, metrics: metrics, pinned: pinned, presented: presented)
                .contentShape(Rectangle())
                .simultaneousGesture(dismissGesture(id: record.id, axis: .vertical),
                                     including: allowsPullToClose && presented ? .all : .none)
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

    @ViewBuilder private func detailHero(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                        pinned: Bool, presented: Bool) -> some View {
        if !pinned {
            matchedFace(record, display: display, metrics: metrics, isSource: presented, motion: presented)
                .background(snapshotLocator(record.id, foreground: true, enabled: presented))
                .opacity(presented || returningHero == record.id ? 1 : 0)
        } else {
            cardFace(record, display: display, metrics: metrics)
                .opacity(presented ? 1 : 0)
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

    @ViewBuilder private func edgeBackGesture(enabled: Bool) -> some View {
        #if !os(macOS)
        if enabled, let id = expandedID {
            Color.clear
                .frame(width: 18)
                .contentShape(Rectangle())
                .gesture(dismissGesture(id: id, axis: .horizontal))
                .accessibilityHidden(true)
        }
        #endif
    }

    private func dismissGesture(id: UUID, axis: Axis) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($draggingDetail) { _, active, _ in active = true }
            .onChanged { value in
                guard expandedID == id else { return }
                let locked = interaction == .interactiveCollapse(id)
                let offset = DeckMotion.dismissalOffset(for: value.translation, axis: axis, direction: layoutDirection,
                                                         axisLocked: locked)
                guard offset != .zero else {
                    if locked && dismissalOffset != .zero { dismissalOffset = .zero }
                    return
                }
                if !locked { interaction = .interactiveCollapse(id) }
                let nextOffset = limitsMotion ? .zero : offset
                if dismissalOffset != nextOffset { dismissalOffset = nextOffset }
            }
            .onEnded { value in
                guard expandedID == id else { return }
                let primary = DeckMotion.dismissalDistance(for: value.translation, axis: axis, direction: layoutDirection)
                let secondary = axis == .vertical ? value.translation.width : value.translation.height
                let predicted = DeckMotion.dismissalDistance(for: value.predictedEndTranslation, axis: axis, direction: layoutDirection)
                let followsAxis = interaction == .interactiveCollapse(id) || primary > abs(secondary)
                if followsAxis && DeckMotion.shouldDismiss(travel: primary, predicted: predicted) { setExpanded(nil) }
                else { restoreDismissal() }
            }
    }

    private func setExpanded(_ id: UUID?) {
        let current = expandedID
        guard current != id else { return }
        exitReordering()
        endHover()
        cancelSelectionWork()
        let phase = id.map { target in current.map { DeckInteraction.switching($0, target) } ?? .expanding(target) }
            ?? current.map(DeckInteraction.collapsing) ?? .stacked
        let token = transitionNumber + 1
        withAnimation(transitionAnimation) {
            interaction = phase
            returningHero = !limitsMotion && current == visibleSelectionSlot && current != compactDetailID ? current : nil
            compactDetailID = nil
            detailChromeVisible = limitsMotion && id != nil
            updateSelection(id)
            dismissalOffset = .zero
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
                withAnimation(.easeOut(duration: 0.23 * speedFactor)) { detailChromeVisible = true }
            }
            revealDetailWork = reveal
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.075 * speedFactor, execute: reveal)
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
        guard interaction.selection != id else { return }
        cancelSelectionWork()
        interaction = id.map(DeckInteraction.expanded) ?? .stacked
        detailChromeVisible = id != nil
        returningHero = nil
        compactDetailID = nil
        dismissalOffset = .zero
    }

    private func updatePress(_ id: UUID, pressed: Bool) {
        guard expandedID == nil, reorderFocus == nil, !interaction.transitionsSelection else { return }
        if pressed { interaction = .pressed(id) }
        else if interaction == .pressed(id) { interaction = .stacked }
    }

    private func restoreDismissal() {
        guard case .interactiveCollapse(let id) = interaction, expandedID == id else { return }
        interaction = .expanded(id)
        withAnimation(transitionAnimation) {
            dismissalOffset = .zero
        }
    }

    private func restoreTransientGestures() {
        cancelLift()
        restoreDismissal()
        endHover()
    }

    private func switchArchive(_ enabled: Bool) {
        exitReordering()
        clearDeletionEffect()
        query = ""
        showsSearch = false
        if expandedID != nil { setExpanded(nil) }
        withAnimation(transitionAnimation) { showsArchive = enabled }
        LedgerPlatform.moveAccessibilityFocus()
    }

    private func configureSmoke(inspector: Bool, visible: [Subscription]) {
        #if DEBUG
        let arguments = LedgerSimulatorSmoke.arguments
        if arguments.contains("--lifecycle-smoke") { return }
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
                pendingDelete = fixture.id
                setExpanded(fixture.id)
            }
            return
        }
        LedgerSimulatorSmoke.mark("deck", presentation: inspector ? "inspector" : "fullScreen")
        if arguments.contains("--detail-smoke"), !selectedSmokeDetail,
           let first = visible.first(where: { $0.lifecycle != nil }) ?? visible.first {
            selectedSmokeDetail = true
            setExpanded(first.id)
        }
        #endif
    }

    #if DEBUG
    private static let smokeDeletionFixture = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    private var armedSmokeDeletionID: UUID? {
        guard LedgerSimulatorSmoke.verifiesDeletion, !startedSmokeDeletion else { return nil }
        return readySmokeDeletion?.id
    }

    private var readySmokeDeletion: Subscription? {
        guard scenePhase == .active, detailChromeVisible,
              pendingDelete == Self.smokeDeletionFixture, expandedID == Self.smokeDeletionFixture,
              let position = snapshotFrame, position.foreground, position.id == Self.smokeDeletionFixture,
              position.canCapture else { return nil }
        return snapshot.subscriptions.first { $0.id == Self.smokeDeletionFixture }
    }

    private func startSmokeDeletionIfReady() {
        guard LedgerSimulatorSmoke.verifiesDeletion, !startedSmokeDeletion,
              smokeDeletionToken == nil, readySmokeDeletion != nil else { return }
        let token = UUID()
        smokeDeletionToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            guard smokeDeletionToken == token else { return }
            smokeDeletionToken = nil
            guard !startedSmokeDeletion, let fixture = readySmokeDeletion else { return }
            startedSmokeDeletion = true
            delete(fixture)
        }
    }
    #endif

    private func markDetail(_ id: UUID, inspector: Bool) {
        #if DEBUG
        if LedgerSimulatorSmoke.arguments.contains("--detail-smoke") {
            LedgerSimulatorSmoke.mark("detail", presentation: inspector ? "inspector" : "fullScreen", subscriptionID: id)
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
        endHover()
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
        let height = metrics.usesProportionalFace ? metrics.faceHeight : lift.originFrame.height
        let landing = lift.landingFrame
        let visibleHeight = metrics.usesProportionalFace ? landing?.height ?? height : height
        return cardFace(record, display: presentation(for: record), metrics: metrics, lifted: true)
            .frame(width: landing?.width ?? lift.originFrame.width, height: height)
            .frame(height: visibleHeight, alignment: .top)
            .clipped()
            .shadow(color: .black.opacity(landing == nil && !limitsMotion ? 0.17 : 0), radius: 10, x: 0, y: 5)
            .scaleEffect(landing == nil && !limitsMotion ? 1.02 : 1, anchor: .top)
            .modifier(DeckFloatingPosition(motion: lift.motion, origin: lift.originFrame, landing: landing,
                                           height: visibleHeight))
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
                try onMove(source, target)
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
        let face = SubscriptionCardFace(subscription: record, presentation: presentation(for: record), allowsMotion: false)
            .environment(\.colorScheme, colorScheme)
            .environment(\.layoutDirection, layoutDirection)
            .environment(\.sizeCategory, sizeCategory)
            .frame(width: position.frame.width, height: position.frame.height)
        guard let image = LedgerCardShredSnapshot.capture(face, size: position.frame.size, scale: min(2, displayScale)) else { return nil }
        return DeckDeletion(record: record, index: index, frame: position.frame, snapshot: image, style: style,
                            duration: deletionDuration(style), holdsSeat: style != .fade)
    }

    private func deletionDuration(_ style: LedgerCardShredStyle) -> TimeInterval {
        if style == .shred {
            switch animationSpeed {
            case "simple": return 1.85
            case "immersive": return 3.05
            default: return 2.60
            }
        }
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
            endHover()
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
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.body.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .accessibilityHidden(true)
            Text("已移到最近删除")
                .font(.subheadline)
                .foregroundColor(LedgerPalette.ink)
            Spacer(minLength: 0)
            Button("撤销") { restore(offer) }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(LedgerCapsulePressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 3)
        .ledgerCapsuleSurface()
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
        lastHandledInsertion = id
        guard force || cards.contains(where: { $0.id == id }) else { return }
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

// Keep projections independent of the live drag, hover and selection state.
private struct DeckInspectorPreview: View, Equatable {
    let snapshot: LedgerSnapshot
    let cardIDs: [UUID]
    let today: Date
    let searching: Bool

    private var charges: [UpcomingRenewal] {
        guard !cardIDs.isEmpty else { return [] }
        let visible = Set(cardIDs)
        var scoped = snapshot
        scoped.subscriptions = snapshot.subscriptions.filter { visible.contains($0.id) }
        return Array(LedgerAnalytics.upcoming(scoped, on: today).prefix(4))
    }

    var body: some View {
        let entries = charges
        return GeometryReader { bounds in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    if let next = entries.first {
                        forecast(next, others: entries.dropFirst())
                    } else {
                        DeckEmptyIllustration(symbol: cardIDs.isEmpty ? "rectangle.stack" : "calendar")
                        if !cardIDs.isEmpty {
                            Text("没有计划扣费")
                                .font(.headline)
                                .foregroundColor(LedgerPalette.ink)
                        }
                    }
                    if !cardIDs.isEmpty {
                        Label("选择卡片查看详情", systemImage: "rectangle.stack")
                    } else if searching {
                        Text("可按名称、备注、分类、状态、周期、币种或管理网址查找。")
                    } else {
                        Text("订阅卡片")
                    }
                }
                .font(.subheadline)
                .foregroundColor(LedgerPalette.muted)
                .frame(maxWidth: 450)
                .padding(24)
                .padding(.top, entries.isEmpty ? 0 : min(134, bounds.size.height * 0.12))
                .frame(maxWidth: .infinity, minHeight: bounds.size.height, alignment: entries.isEmpty ? .center : .top)
            }
        }
    }

    private func forecast(_ next: UpcomingRenewal, others: ArraySlice<UpcomingRenewal>) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label(next.isOverdue ? LedgerLocalization.text("已逾期扣费") : LedgerLocalization.text("下次计划扣费"),
                      systemImage: next.isOverdue ? "exclamationmark.circle" : "calendar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(next.isOverdue ? LedgerPalette.warning : LedgerPalette.accent)
                Text(LedgerLocalization.date(next.date, dateStyle: .long))
                    .font(.title.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            chargeRow(next, featured: true)
            if !others.isEmpty {
                Divider().accessibilityHidden(true)
                ForEach(others) { charge in
                    chargeRow(charge, featured: false)
                }
            }
        }
        .foregroundColor(LedgerPalette.ink)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
    }

    private func chargeRow(_ charge: UpcomingRenewal, featured: Bool) -> some View {
        let record = charge.subscription
        let amount = LedgerFormatting.amount(record.amount, currencyCode: record.currencyCode)
        return HStack(spacing: 10) {
            Image(systemName: record.category.symbol)
                .font(.body.weight(.medium))
                .foregroundColor(featured ? LedgerPalette.heroForeground : LedgerPalette.accent)
                .frame(width: 34, height: 34)
                .background(Circle().fill(featured ? LedgerPalette.heroBackground : LedgerPalette.accentFill))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.name)
                    .font(featured ? .headline : .subheadline.weight(.medium))
                    .lineLimit(2)
                if !featured && charge.isOverdue {
                    Label(LedgerLocalization.date(charge.date), systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundColor(LedgerPalette.warning)
                        .accessibilityLabel(Text("已逾期扣费"))
                        .accessibilityValue(Text(LedgerLocalization.date(charge.date)))
                } else {
                    Text(featured ? record.cycle.title : LedgerLocalization.date(charge.date))
                        .foregroundColor(LedgerPalette.muted)
                        .font(.caption)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                Text(amount)
                    .font((featured ? Font.headline : Font.subheadline).monospacedDigit())
                    .minimumScaleFactor(0.62)
                    .lineLimit(1)
                Text(record.currencyCode)
                    .font(.caption)
                    .foregroundColor(LedgerPalette.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DeckMetrics {
    let width: CGFloat
    let sizeCategory: ContentSizeCategory
    var density: DeckDensity = .standard
    var mode: DeckMode = .stack
    var hasInspector = false

    var usesProportionalFace: Bool {
        switch sizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return false
        default: return !sizeCategory.isAccessibilityCategory
        }
    }

    var overlaps: Bool { mode == .stack && usesProportionalFace }
    var rowSpacing: CGFloat { overlaps ? 0 : 12 }
    var contentWidth: CGFloat { max(1, min(620, width - 2 * gutter)) }
    var columns: Int { mode == .grid && usesProportionalFace && contentWidth >= 532 ? 2 : 1 }
    var cardWidth: CGFloat { (contentWidth - CGFloat(columns - 1) * 12) / CGFloat(columns) }
    var faceHeight: CGFloat { max(128, cardWidth / SubscriptionCardFace.aspectRatio) }
    var stripHeight: CGFloat { mode == .list ? 76 : density.exposedHeight }
    var gutter: CGFloat { width < 360 ? 16 : 20 }

    func clipsCard(at index: Int, count: Int) -> Bool {
        usesProportionalFace && (mode == .list || (overlaps && index < count - 1))
    }
}

private enum DeckMode: String, CaseIterable, Identifiable {
    case stack, list, grid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .stack: return LedgerLocalization.text("卡片堆叠")
        case .list: return LedgerLocalization.text("紧凑列表")
        case .grid: return LedgerLocalization.text("卡片网格")
        }
    }
    var symbol: String {
        switch self {
        case .stack: return "rectangle.stack"
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        }
    }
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
        case .compact: return 60
        case .standard: return 76
        case .spacious: return 96
        }
    }
}

private enum DeckInteraction: Equatable {
    case stacked, pressed(UUID), expanding(UUID), expanded(UUID), switching(UUID, UUID)
    case interactiveCollapse(UUID), collapsing(UUID), reordering

    var transitionsSelection: Bool {
        switch self {
        case .expanding, .switching, .collapsing: return true
        default: return false
        }
    }

    var selection: UUID? {
        switch self {
        case .expanding(let id), .expanded(let id), .interactiveCollapse(let id), .switching(_, let id): return id
        default: return nil
        }
    }

    var departingSelection: UUID? {
        switch self {
        case .collapsing(let id), .switching(let id, _): return id
        default: return nil
        }
    }
}

private enum DeckMotion {
    static let movePreview = Animation.interactiveSpring(response: 0.26, dampingFraction: 0.94, blendDuration: 0.12)

    static func dismissalDistance(for translation: CGSize, axis: Axis, direction: LayoutDirection) -> CGFloat {
        if axis == .vertical { return translation.height }
        return direction == .rightToLeft ? -translation.width : translation.width
    }

    static func dismissalOffset(for translation: CGSize, axis: Axis, direction: LayoutDirection, axisLocked: Bool) -> CGSize {
        let primary = dismissalDistance(for: translation, axis: axis, direction: direction)
        let secondary = axis == .vertical ? translation.width : translation.height
        guard primary > 0, axisLocked || primary > abs(secondary) else { return .zero }
        let distance = min(160, primary) + max(0, primary - 160) * 0.52
        return axis == .vertical ? CGSize(width: 0, height: distance)
            : CGSize(width: direction == .rightToLeft ? -distance : distance, height: 0)
    }

    static func backdropOpacity(for offset: CGSize) -> Double {
        min(0.82, 0.30 + Double(max(abs(offset.height), abs(offset.width))) / 280)
    }

    static func neighbor(from index: Int?, by offset: Int, count: Int) -> Int? {
        guard let index = index, (0..<count).contains(index + offset) else { return nil }
        return index + offset
    }

    static func shouldDismiss(travel: CGFloat, predicted: CGFloat) -> Bool {
        travel >= 120 || (travel >= 34 && predicted >= 176)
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
    // Only the floating card observes the pointer, so the deck's rows stay still between slots.
    @Published private(set) var translation = CGSize.zero

    func move(to value: CGSize) {
        if translation != value { translation = value }
    }
}

private struct DeckFloatingPosition: ViewModifier {
    @ObservedObject var motion: DeckLiftMotion
    let origin: CGRect
    let landing: CGRect?
    let height: CGFloat

    func body(content: Content) -> some View {
        content.position(x: landing?.midX ?? origin.midX + motion.translation.width,
                         y: (landing?.minY ?? origin.minY + motion.translation.height) + height / 2)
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
    let compactAfter: CGFloat
    let onCompactChange: (Bool) -> Void
    let content: (Bool) -> Content
    let compact: (Bool) -> Compact
    @State private var position: CGFloat = 0

    init(recordID: UUID, compactAfter: CGFloat, onCompactChange: @escaping (Bool) -> Void,
         @ViewBuilder content: @escaping (Bool) -> Content,
         @ViewBuilder compact: @escaping (Bool) -> Compact) {
        self.recordID = recordID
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

private struct DeckPointerTracking: ViewModifier {
    let enabled: Bool
    let changed: (CGPoint?) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
        if enabled {
            if #available(macOS 13.0, *) {
                content.onContinuousHover { phase in
                    switch phase {
                    case .active(let point): changed(point)
                    case .ended: changed(nil)
                    }
                }
            } else {
                content.onHover { inside in changed(inside ? .zero : nil) }
            }
        } else {
            content
        }
        #else
        content
        #endif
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
