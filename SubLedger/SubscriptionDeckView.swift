import Combine
import SwiftUI

struct SubscriptionDeckView: View {
    let snapshot: LedgerSnapshot
    let onAdd: () -> Void
    let onEdit: (Subscription) -> Void
    let onMove: (UUID, UUID) throws -> Void
    let onArchive: (UUID, Bool) throws -> Void
    let onDelete: (UUID) throws -> Void
    var onFilters: (() -> Void)? = nil
    var onPayments: ((Subscription) -> Void)? = nil
    var onLifecycle: ((Subscription) -> Void)? = nil
    var onCopy: ((Subscription) -> Void)? = nil
    var onTheme: ((Subscription) -> Void)? = nil
    var onTracking: ((Subscription, Bool) -> Void)? = nil
    var selection: Binding<UUID?>? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sizeCategory) private var sizeCategory
    #if !os(macOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @Namespace private var faceGeometry
    @AppStorage("subscriptionDeckDensity") private var densityRaw = DeckDensity.standard.rawValue
    @SceneStorage("subscriptionDeckMode") private var modeRaw = DeckMode.stack.rawValue
    @SceneStorage("subscriptionDeckQuery") private var query = ""
    @SceneStorage("subscriptionDeckSearch") private var showsSearch = false
    @SceneStorage("subscriptionDeckArchive") private var showsArchive = false
    @State private var today = Date()
    @State private var localSelection: UUID?
    @State private var interaction = DeckInteraction.stacked
    @State private var transitionNumber: CGFloat = 0
    @State private var reorderFocus: UUID?
    @State private var lift: DeckLift?
    @State private var cardFrames: [UUID: CGRect] = [:]
    @State private var deckViewport = CGRect.zero
    @State private var reorderPresentations: [UUID: SubscriptionPresentation] = [:]
    @State private var dismissalOffset: CGSize = .zero
    @GestureState private var draggingCard = false
    @GestureState private var draggingDetail = false
    @State private var alert: DeckAlert?
    #if DEBUG
    @State private var selectedSmokeDetail = false
    #endif

    private static let deckSpace = "subscription-deck-canvas"

    private var expandedID: UUID? {
        if let selection = selection { return selection.wrappedValue }
        return localSelection
    }

    private var density: DeckDensity { DeckDensity(rawValue: densityRaw) ?? .standard }
    private var mode: DeckMode { DeckMode(rawValue: modeRaw) ?? .stack }
    private var desktopAnimation: Animation {
        .spring(response: 0.30, dampingFraction: 0.88)
    }
    private var mobileAnimation: Animation {
        .spring(response: 0.42, dampingFraction: 0.85)
    }
    private var transitionAnimation: Animation? {
        #if os(macOS)
        return reduceMotion ? nil : desktopAnimation
        #else
        return reduceMotion ? nil : mobileAnimation
        #endif
    }

    var body: some View {
        GeometryReader { proxy in
            content(width: proxy.size.width)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .modifier(DeckAnimationObserver(value: transitionNumber, complete: finishTransition))
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
            else { restoreTransientGestures() }
        }
        .onChange(of: cards.map(\.id)) { ids in
            if let expandedID = expandedID, !ids.contains(expandedID) { setExpanded(nil) }
            if let lift = lift, ids != lift.baseOrder { cancelLift() }
            if let focused = reorderFocus, !ids.contains(focused) { exitReordering() }
        }
        .onChange(of: query) { _ in exitReordering() }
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

    private func content(width: CGFloat) -> some View {
        let base = cards
        let visible = previewCards(base)
        let expanded = base.first { $0.id == expandedID }
        let hasInspector = canShowInspector(width)
        let deckWidth = hasInspector ? min(600, width * 0.48) : width
        let deckMetrics = DeckMetrics(width: deckWidth, sizeCategory: sizeCategory, density: density, mode: mode, hasInspector: hasInspector)
        let inspectorMetrics = DeckMetrics(width: max(0, width - deckWidth - 1), sizeCategory: sizeCategory)
        let detailMetrics = hasInspector ? inspectorMetrics : DeckMetrics(width: width, sizeCategory: sizeCategory)

        return ZStack(alignment: .top) {
            HStack(spacing: 0) {
                deckPage(visible, base: base, metrics: deckMetrics)
                    .frame(width: hasInspector ? deckWidth : nil)
                    .opacity(hasInspector || expanded == nil ? 1 : deckBackdropOpacity)
                    .allowsHitTesting(hasInspector || expanded == nil)
                    .accessibilityHidden(!hasInspector && expanded != nil)

                if hasInspector {
                    Rectangle()
                        .fill(LedgerPalette.divider)
                        .frame(width: 1)
                        .accessibilityHidden(true)
                    inspectorPlaceholder.opacity(expanded == nil ? 1 : 0)
                        .accessibilityHidden(expanded != nil)
                }
            }

            if let expanded = expanded {
                detailPage(expanded, metrics: detailMetrics, allowsPullToClose: !hasInspector)
                    .frame(width: detailMetrics.width)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hasInspector ? .trailing : .top)
                    .offset(reduceMotion ? .zero : dismissalOffset)
                    .zIndex(1)
                    .transition(.identity)
            }
            if let lift = lift, let record = base.first(where: { $0.id == lift.source }) {
                floatingCard(record, lift: lift, metrics: deckMetrics)
                    .zIndex(2)
            }
        }
        .coordinateSpace(name: Self.deckSpace)
        .onPreferenceChange(DeckCardFrames.self) { cardFrames = $0 }
        .onPreferenceChange(DeckViewportFrame.self) { deckViewport = $0 }
        .onChange(of: hasInspector) { _ in restoreTransientGestures() }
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
        min(0.82, 0.30 + Double(max(dismissalOffset.height, dismissalOffset.width)) / 280)
    }

    private var inspectorPlaceholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.stack")
                .font(.title2)
                .accessibilityHidden(true)
            Text("选择卡片查看详情")
                .font(.subheadline)
        }
        .foregroundColor(LedgerPalette.muted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func deckPage(_ visible: [Subscription], base: [Subscription], metrics: DeckMetrics) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(count: visible.count, metrics: metrics)
                if showsSearch { searchField }

                if visible.isEmpty {
                    emptyState
                } else if metrics.columns > 1 {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: metrics.columns), spacing: 12) {
                        deckRows(visible, base: base, metrics: metrics)
                    }
                } else {
                    LazyVStack(spacing: metrics.rowSpacing) {
                        deckRows(visible, base: base, metrics: metrics)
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

    private func deckRows(_ visible: [Subscription], base: [Subscription], metrics: DeckMetrics) -> some View {
        ForEach(Array(visible.enumerated()), id: \.element.id) { index, record in
            deckCard(record, index: index, in: visible, base: base, metrics: metrics)
                .zIndex(Double(index))
        }
    }

    private func header(count: Int, metrics: DeckMetrics) -> some View {
        let heading = VStack(alignment: .leading, spacing: 5) {
            Text(showsArchive ? "已归档" : "订阅卡片")
                .font(.largeTitle.weight(.bold))
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(reorderFocus == nil ? "\(count) 张卡片" : "拖动手柄调整顺序")
                .font(.subheadline.monospacedDigit())
                .foregroundColor(LedgerPalette.muted)
        }

        return Group {
            if metrics.stacksHeader {
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    controls
                }
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    controls
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var controls: some View {
        if let focused = reorderFocus {
            reorderControls(focused)
        } else {
            browsingControls
        }
    }

    private var browsingControls: some View {
        HStack(spacing: 6) {
            Button {
                if showsSearch { query = "" }
                showsSearch.toggle()
            } label: {
                controlIcon(showsSearch ? "xmark" : "magnifyingglass", filled: false)
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(Text(showsSearch ? "关闭搜索" : "搜索卡片"))

            if showsArchive {
                Button {
                    switchArchive(false)
                } label: {
                    controlIcon("tray", filled: false)
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("返回卡片"))
            }

            Menu {
                Picker("显示方式", selection: $modeRaw) {
                    ForEach(DeckMode.allCases) { option in Label(option.title, systemImage: option.symbol).tag(option.rawValue) }
                }
                Picker("堆叠密度", selection: $densityRaw) {
                    ForEach(DeckDensity.allCases) { option in Text(option.title).tag(option.rawValue) }
                }
                if canReorder, cards.count > 1, let first = cards.first {
                    Button { enterReordering(first.id) } label: { Label("调整顺序", systemImage: "arrow.up.arrow.down") }
                }
                if !showsArchive {
                    Button { switchArchive(true) } label: { Label("归档", systemImage: "archivebox") }
                }
                if let onFilters = onFilters {
                    Button(action: onFilters) { Label("高级筛选", systemImage: "line.horizontal.3.decrease.circle") }
                }
            } label: {
                controlIcon("ellipsis", filled: false)
            }
            .accessibilityLabel(Text("卡片视图选项"))

            if !showsArchive {
                Button(action: onAdd) {
                    controlIcon("plus", filled: true)
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("添加订阅"))
            }
        }
    }

    private func reorderControls(_ focused: UUID) -> some View {
        HStack(spacing: 8) {
            Menu {
                Button("向上移动") { moveFocused(focused, by: -1) }
                    .keyboardShortcut(.upArrow, modifiers: .option)
                Button("向下移动") { moveFocused(focused, by: 1) }
                    .keyboardShortcut(.downArrow, modifiers: .option)
            } label: {
                controlIcon("arrow.up.arrow.down", filled: false)
            }
            .accessibilityLabel(Text("移动所选卡片"))

            Button("完成", action: exitReordering)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .keyboardShortcut(.cancelAction)
        }
    }

    private func controlIcon(_ symbol: String, filled: Bool) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundColor(filled ? LedgerPalette.heroForeground : LedgerPalette.accent)
            .frame(width: 44, height: 44)
            .background(Circle().fill(filled ? LedgerPalette.heroBackground : LedgerPalette.accentFill))
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(LedgerPalette.muted)
                .accessibilityHidden(true)
            TextField("搜索卡片", text: $query)
                .disableAutocorrection(true)
                .foregroundColor(LedgerPalette.ink)
                .accessibilityLabel(Text("搜索卡片"))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(LedgerPalette.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("清除搜索"))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 14).fill(LedgerPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(LedgerPalette.divider).allowsHitTesting(false))
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: showsArchive ? "archivebox" : "rectangle.stack")
                .font(.title2.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .accessibilityHidden(true)
            Text(searchTokens.isEmpty ? (showsArchive ? "还没有归档卡片" : "还没有订阅卡片") : "没有匹配的卡片")
                .font(.headline)
                .foregroundColor(LedgerPalette.ink)
            if !showsArchive && searchTokens.isEmpty {
                Button("添加订阅", action: onAdd)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(minHeight: 44)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(LedgerPalette.panel))
    }

    private func deckCard(_ record: Subscription, index: Int, in visible: [Subscription],
                          base: [Subscription], metrics: DeckMetrics) -> some View {
        let clipped = metrics.clipsCard(at: index, count: visible.count)
        let display = presentation(for: record)
        let selected = expandedID == record.id
        let lifted = lift?.source == record.id
        let focused = reorderFocus == record.id
        let moveUp = canReorder && index > 0 ? visible[index - 1].id : nil
        let moveDown = canReorder && index + 1 < visible.count ? visible[index + 1].id : nil
        let accessParts: [String?] = [display.status, display.priceAccessibilityDescription(for: record), display.summary]
        let accessValue = accessParts.compactMap { $0 }.joined(separator: "，")

        return Button {
            if reorderFocus != nil {
                reorderFocus = record.id
                LedgerPlatform.selectionFeedback()
            } else {
                setExpanded(selected ? nil : record.id)
            }
        } label: {
            tappableFace(record, display: display, clipped: clipped, metrics: metrics, isSource: !selected)
                .opacity(selected || lifted ? 0 : 1)
                .overlay(selectionSlot(record, selected: selected && metrics.hasInspector, lifted: lifted))
                .overlay(
                    RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius)
                        .strokeBorder(focused && !lifted ? LedgerPalette.accent : Color.clear, lineWidth: 2)
                        .allowsHitTesting(false)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(DeckCardPressStyle(enabled: !reduceMotion && !selected && reorderFocus == nil) { pressed in
            updatePress(record.id, pressed: pressed)
        })
        .overlay(reorderHandle(record, base: base), alignment: .topTrailing)
        .background(Group {
            if reorderFocus != nil {
                GeometryReader { geometry in
                    Color.clear.preference(key: DeckCardFrames.self, value: [record.id: geometry.frame(in: .named(Self.deckSpace))])
                }
            }
        })
        .accessibilityLabel(Text(record.name))
        .accessibilityValue(Text(accessValue))
        .accessibilityHint(Text(selected ? "关闭详情" : (reorderFocus == nil ? "打开卡片详情" : "选中此卡片以调整顺序")))
        .accessibilityAddTraits(selected || focused ? .isSelected : [])
        .contextMenu {
            Button { onEdit(record) } label: { Label("编辑订阅", systemImage: "pencil") }
            if canReorder && base.count > 1 {
                Button { enterReordering(record.id) } label: { Label("调整顺序", systemImage: "arrow.up.arrow.down") }
            }
            Button { toggleArchive(record) } label: {
                Label(record.isArchived ? "恢复卡片" : "归档卡片", systemImage: "archivebox")
            }
        }
        .modifier(DeckMoveAction(title: "上移卡片", target: moveUp) { move(record.id, to: $0) })
        .modifier(DeckMoveAction(title: "下移卡片", target: moveDown) { move(record.id, to: $0) })
    }

    private func selectionSlot(_ record: Subscription, selected: Bool, lifted: Bool) -> some View {
        Group {
            if selected || lifted {
                RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius)
                    .fill(LedgerPalette.accentFill.opacity(selected ? 1 : 0.50))
                    .overlay(
                        HStack {
                            Text(record.name).font(.headline).lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: selected ? "checkmark.circle.fill" : "arrow.up.arrow.down")
                        }
                        .foregroundColor(LedgerPalette.accent)
                        .padding(.horizontal, 16)
                        .frame(height: 52),
                        alignment: .top
                    )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func reorderHandle(_ record: Subscription, base: [Subscription]) -> some View {
        if reorderFocus != nil && canReorder && base.count > 1 {
            Image(systemName: "line.3.horizontal")
                .font(.body.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(LedgerPalette.panel))
                .contentShape(Rectangle())
                .gesture(reorderGesture(record.id, order: base.map(\.id)))
                .padding(.trailing, 5)
                .padding(.top, 5)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func tappableFace(_ record: Subscription, display: SubscriptionPresentation, clipped: Bool,
                                           metrics: DeckMetrics, isSource: Bool) -> some View {
        if clipped {
            let strip = Color.clear.frame(height: metrics.stripHeight).frame(maxWidth: .infinity)
                .background(matchedFace(record, display: display, metrics: metrics, isSource: isSource)
                    .accessibilityHidden(true).allowsHitTesting(false), alignment: .top)
            if metrics.mode == .list { strip.clipped() }
            else { strip }
        } else {
            matchedFace(record, display: display, metrics: metrics, isSource: isSource)
        }
    }

    @ViewBuilder private func matchedFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                          isSource: Bool) -> some View {
        if reduceMotion {
            cardFace(record, display: display, metrics: metrics)
        } else {
            cardFace(record, display: display, metrics: metrics)
                .matchedGeometryEffect(id: record.id, in: faceGeometry, properties: .frame, anchor: .top, isSource: isSource)
        }
    }

    @ViewBuilder private func cardFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                       lifted: Bool = false) -> some View {
        let face = SubscriptionCardFace(subscription: record, presentation: display)
        if metrics.usesProportionalFace {
            face.frame(height: metrics.faceHeight)
                .shadow(color: Color.black.opacity(lifted ? 0.18 : 0.10), radius: lifted ? 12 : 8, x: 0, y: lifted ? 7 : 3)
        } else {
            face.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presentation(for record: Subscription) -> SubscriptionPresentation {
        if let cached = reorderPresentations[record.id] { return cached }
        let state = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: today)
        return SubscriptionPresentation(state: state, today: today)
    }

    private func detailPage(_ record: Subscription, metrics: DeckMetrics, allowsPullToClose: Bool) -> some View {
        let display = presentation(for: record)
        return DeckDetailScroller(recordID: record.id, compactAfter: min(126, metrics.faceHeight * 0.54)) { pinned in
            VStack(alignment: .leading, spacing: 16) {
                detailHeader(record, display: display, metrics: metrics, allowsPullToClose: allowsPullToClose && !pinned,
                             isGeometrySource: !pinned)
                SubscriptionDetailView(
                    snapshot: snapshot,
                    subscription: record,
                    presentation: display,
                    onEdit: { onEdit(record) },
                    onArchive: { toggleArchive(record) },
                    onDelete: { alert = .delete(record) },
                    onPayments: onPayments.map { action in { action(record) } },
                    onLifecycle: onLifecycle.map { action in { action(record) } },
                    onCopy: onCopy.map { action in { action(record) } },
                    onTheme: onTheme.map { action in { action(record) } },
                    onTracking: onTracking.map { action in { paused in action(record, paused) } }
                )
                .transition(reduceMotion ? .identity : .opacity)
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 16)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        } compact: { pinned in
            HStack(spacing: 8) {
                closeButton(compact: true)
                compactHero(record, display: display, isGeometrySource: pinned)
            }
            .padding(.horizontal, metrics.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LedgerPalette.canvas)
            .overlay(Rectangle().fill(LedgerPalette.divider).frame(height: 1), alignment: .bottom)
        }
        .background(LedgerPalette.canvas)
        .overlay(edgeBackGesture(enabled: allowsPullToClose), alignment: .leading)
        .accessibilityAction(.escape) { setExpanded(nil) }
        .accessibilityIdentifier("subscription-detail")
        .onAppear { markDetail(record.id, inspector: !allowsPullToClose) }
        .onChange(of: record.id) { id in markDetail(id, inspector: !allowsPullToClose) }
        .onChange(of: allowsPullToClose) { phone in markDetail(record.id, inspector: !phone) }
    }

    private func detailHeader(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                              allowsPullToClose: Bool, isGeometrySource: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            closeButton(compact: false)
                .keyboardShortcut(.cancelAction)
            if allowsPullToClose {
                detailHero(record, display: display, metrics: metrics, isGeometrySource: isGeometrySource)
                    .contentShape(Rectangle())
                    .simultaneousGesture(dismissGesture(id: record.id, axis: .vertical))
            } else {
                detailHero(record, display: display, metrics: metrics, isGeometrySource: isGeometrySource)
            }
        }
    }

    @ViewBuilder private func detailHero(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics,
                                        isGeometrySource: Bool) -> some View {
        if isGeometrySource { matchedFace(record, display: display, metrics: metrics, isSource: true) }
        else { cardFace(record, display: display, metrics: metrics) }
    }

    @ViewBuilder private func compactHero(_ record: Subscription, display: SubscriptionPresentation, isGeometrySource: Bool) -> some View {
        let header = SubscriptionDetailCompactHeader(subscription: record, isTrialing: display.state.phase == .trial)
        if isGeometrySource && !reduceMotion {
            header.matchedGeometryEffect(id: record.id, in: faceGeometry, properties: .frame, anchor: .top, isSource: true)
        } else {
            header
        }
    }

    private func closeButton(compact: Bool) -> some View {
        Button {
            setExpanded(nil)
        } label: {
            if compact {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            } else {
                Label(showsArchive ? "返回归档" : "返回卡片", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(showsArchive ? "返回归档" : "返回卡片"))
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
                let primary = axis == .vertical ? value.translation.height : value.translation.width
                let secondary = axis == .vertical ? value.translation.width : value.translation.height
                guard primary > abs(secondary) else { return }
                interaction = .interactiveCollapse(id)
                let travel = reduceMotion ? 0 : primary * 0.88
                dismissalOffset = axis == .vertical ? CGSize(width: 0, height: travel) : CGSize(width: travel, height: 0)
            }
            .onEnded { value in
                guard expandedID == id else { return }
                let primary = axis == .vertical ? value.translation.height : value.translation.width
                let secondary = axis == .vertical ? value.translation.width : value.translation.height
                let predicted = axis == .vertical ? value.predictedEndTranslation.height : value.predictedEndTranslation.width
                if primary > abs(secondary), DeckMotion.shouldDismiss(travel: primary, predicted: predicted) { setExpanded(nil) }
                else { restoreDismissal() }
            }
    }

    private func setExpanded(_ id: UUID?) {
        let current = expandedID
        guard current != id else { return }
        exitReordering()
        if let id = id {
            interaction = current.map { .switching($0, id) } ?? .expanding(id)
        } else if let current = current {
            interaction = .collapsing(current)
        }
        let token = transitionNumber + 1
        withAnimation(transitionAnimation) {
            updateSelection(id)
            dismissalOffset = .zero
            transitionNumber = token
        }
        if reduceMotion { finishTransition(token) }
        if id != nil { LedgerPlatform.selectionFeedback() }
    }

    private func updateSelection(_ id: UUID?) {
        if let selection = selection { selection.wrappedValue = id }
        else { localSelection = id }
    }

    private func finishTransition(_ token: CGFloat) {
        guard token == transitionNumber, interaction.transitionsSelection else { return }
        interaction = expandedID.map(DeckInteraction.expanded) ?? .stacked
        LedgerPlatform.moveAccessibilityFocus()
    }

    private func reconcileSelection(_ id: UUID?) {
        if !interaction.transitionsSelection && interaction.selection != id {
            interaction = id.map(DeckInteraction.expanded) ?? .stacked
        }
    }

    private func updatePress(_ id: UUID, pressed: Bool) {
        guard expandedID == nil, reorderFocus == nil, !interaction.transitionsSelection else { return }
        if pressed { interaction = .pressed(id) }
        else if interaction == .pressed(id) { interaction = .stacked }
    }

    private func restoreDismissal() {
        guard case .interactiveCollapse(let id) = interaction, expandedID == id else { return }
        interaction = .expanded(id)
        withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.30, dampingFraction: 0.86)) {
            dismissalOffset = .zero
        }
    }

    private func restoreTransientGestures() {
        cancelLift()
        restoreDismissal()
    }

    private func switchArchive(_ enabled: Bool) {
        exitReordering()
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
        LedgerSimulatorSmoke.mark("deck", presentation: inspector ? "inspector" : "fullScreen")
        if arguments.contains("--detail-smoke"), !selectedSmokeDetail,
           let first = visible.first(where: { $0.lifecycle != nil }) ?? visible.first {
            selectedSmokeDetail = true
            setExpanded(first.id)
        }
        #endif
    }

    private func markDetail(_ id: UUID, inspector: Bool) {
        #if DEBUG
        if LedgerSimulatorSmoke.arguments.contains("--detail-smoke") {
            LedgerSimulatorSmoke.mark("detail", presentation: inspector ? "inspector" : "fullScreen", subscriptionID: id)
        }
        #endif
    }

    private func previewCards(_ base: [Subscription]) -> [Subscription] {
        guard let lift = lift, lift.baseOrder == base.map(\.id) else { return base }
        return lift.preview(base)
    }

    private func enterReordering(_ id: UUID) {
        guard canReorder else { return }
        let visible = cards
        guard visible.count > 1, visible.contains(where: { $0.id == id }) else { return }
        reorderPresentations = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, presentation(for: $0)) })
        reorderFocus = id
        interaction = .reordering
        LedgerPlatform.selectionFeedback()
        LedgerPlatform.announce("已进入排序，拖动卡片手柄或使用移动操作。")
    }

    private func exitReordering() {
        cancelLift()
        reorderFocus = nil
        reorderPresentations = [:]
        if interaction == .reordering { interaction = .stacked }
    }

    private func reorderGesture(_ id: UUID, order: [UUID]) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.deckSpace))
            .updating($draggingCard) { _, active, _ in active = true }
            .onChanged { value in
                guard canReorder, reorderFocus != nil, order == cards.map(\.id) else { return }
                if lift == nil, let frame = cardFrames[id], let index = order.firstIndex(of: id) {
                    lift = DeckLift(source: id, baseOrder: order, sourceIndex: index, originFrame: frame,
                                    slotFrames: cardFrames, targetIndex: index)
                    reorderFocus = id
                    LedgerPlatform.selectionFeedback()
                }
                guard let lift = lift, lift.source == id else { return }
                self.lift?.translation = value.translation
                guard deckViewport.contains(value.location), let target = lift.slot(near: value.location), target != lift.targetIndex else { return }
                withAnimation(reduceMotion ? nil : DeckMotion.movePreview) { self.lift?.targetIndex = target }
                LedgerPlatform.selectionFeedback()
            }
            .onEnded { value in
                guard let lift = lift, lift.source == id, canReorder, cards.map(\.id) == lift.baseOrder,
                      deckViewport.contains(value.location), let index = lift.slot(near: value.location), index != lift.sourceIndex else {
                    cancelLift()
                    return
                }
                move(id, to: lift.baseOrder[index], finishingLift: true)
            }
    }

    private func floatingCard(_ record: Subscription, lift: DeckLift, metrics: DeckMetrics) -> some View {
        let height = metrics.usesProportionalFace ? metrics.faceHeight : lift.originFrame.height
        return cardFace(record, display: presentation(for: record), metrics: metrics, lifted: true)
            .frame(width: lift.originFrame.width, height: height)
            .scaleEffect(reduceMotion ? 1 : 1.02)
            .position(x: lift.originFrame.midX + lift.translation.width,
                      y: lift.originFrame.minY + height / 2 + lift.translation.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func moveFocused(_ id: UUID, by offset: Int) {
        let visible = cards
        guard canReorder, lift == nil, let index = visible.firstIndex(where: { $0.id == id }),
              visible.indices.contains(index + offset) else { return }
        move(id, to: visible[index + offset].id)
    }

    private func cancelLift() {
        if lift != nil {
            withAnimation(transitionAnimation) { lift = nil }
        }
    }

    private func move(_ source: UUID, to target: UUID, finishingLift: Bool = false) {
        guard canReorder, source != target else { return }
        do {
            try withAnimation(transitionAnimation) {
                try onMove(source, target)
                if finishingLift { lift = nil }
            }
            LedgerPlatform.selectionFeedback()
            LedgerPlatform.announce("卡片顺序已更新")
        } catch {
            if finishingLift { cancelLift() }
            alert = .failure("无法移动卡片", error.localizedDescription)
        }
    }

    private func toggleArchive(_ record: Subscription) {
        do {
            try leaveAfterSaving(record.id) { try onArchive(record.id, !record.isArchived) }
            LedgerPlatform.selectionFeedback()
        } catch {
            alert = .failure("无法\(record.isArchived ? "恢复" : "归档")卡片", error.localizedDescription)
        }
    }

    private func delete(_ record: Subscription) {
        do {
            try leaveAfterSaving(record.id) { try onDelete(record.id) }
        } catch {
            alert = .failure("无法删除卡片", error.localizedDescription)
        }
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
                title: Text("删除「\(record.name)」？"),
                message: Text("订阅会移至「最近删除」，30 天内可恢复。已记录的付款和退款会保留。请在商家页面取消实际订阅。"),
                primaryButton: .destructive(Text("删除")) {
                    DispatchQueue.main.async { delete(record) }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        case .failure(let title, let message):
            return Alert(title: Text(title), message: Text(message), dismissButton: .default(Text("好")))
        }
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
    var columns: Int { mode == .grid && usesProportionalFace && contentWidth >= 434 ? 2 : 1 }
    var cardWidth: CGFloat { (contentWidth - CGFloat(columns - 1) * 12) / CGFloat(columns) }
    var stacksHeader: Bool { sizeCategory.isAccessibilityCategory || width < 420 }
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
        case .stack: return "卡片堆叠"
        case .list: return "紧凑列表"
        case .grid: return "卡片网格"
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
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .spacious: return "舒展"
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
}

private enum DeckMotion {
    static let movePreview = Animation.spring(response: 0.23, dampingFraction: 0.86)

    static func shouldDismiss(travel: CGFloat, predicted: CGFloat) -> Bool {
        travel >= 120 || (travel >= 34 && predicted >= 176)
    }
}

private struct DeckLift {
    let source: UUID
    let baseOrder: [UUID]
    let sourceIndex: Int
    let originFrame: CGRect
    let slotFrames: [UUID: CGRect]
    var targetIndex: Int
    var translation: CGSize = .zero
    let token = UUID()

    func preview(_ cards: [Subscription]) -> [Subscription] {
        guard sourceIndex != targetIndex else { return cards }
        var result = cards
        let record = result.remove(at: sourceIndex)
        result.insert(record, at: targetIndex)
        return result
    }

    func slot(near point: CGPoint) -> Int? {
        let slots = baseOrder.enumerated().compactMap { index, id in slotFrames[id].map { (index, $0) } }
        if let hit = slots.first(where: { $0.1.contains(point) }) { return hit.0 }
        return slots.min { left, right in distance(from: point, to: left.1) < distance(from: point, to: right.1) }?.0
    }

    private func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let x = point.x - rect.midX
        let y = point.y - rect.midY
        return x * x + y * y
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
    let content: (Bool) -> Content
    let compact: (Bool) -> Compact
    @State private var position: CGFloat = 0

    init(recordID: UUID, compactAfter: CGFloat, @ViewBuilder content: @escaping (Bool) -> Content,
         @ViewBuilder compact: @escaping (Bool) -> Compact) {
        self.recordID = recordID
        self.compactAfter = compactAfter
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

private struct DeckCardPressStyle: ButtonStyle {
    let enabled: Bool
    let changed: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(enabled && configuration.isPressed ? 0.985 : 1)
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
