import Combine
import SwiftUI
import UIKit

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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sizeCategory) private var sizeCategory
    @Namespace private var faceGeometry
    @State private var today = Date()
    @State private var query = ""
    @State private var showsSearch = false
    @State private var showsArchive = false
    @State private var expandedID: UUID?
    @State private var dragSession: CardDrag?
    @State private var dropTarget: UUID?
    @State private var alert: DeckAlert?
    @GestureState(resetTransaction: Transaction(animation: .interactiveSpring(response: 0.30, dampingFraction: 0.86)))
    private var dismissalOffset: CGFloat = 0

    private static let spring = Animation.spring(response: 0.38, dampingFraction: 0.87)
    private static let cardDragType = "com.subledger.card-order"

    var body: some View {
        GeometryReader { proxy in
            content(width: proxy.size.width)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Date()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
        .onChange(of: cards.map(\.id)) { ids in
            if let expandedID = expandedID, !ids.contains(expandedID) { setExpanded(nil) }
        }
        .onChange(of: query) { _ in finishDrag() }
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
        let visible = cards
        let expanded = visible.first { $0.id == expandedID }
        let hasInspector = width >= 760 && !sizeCategory.isAccessibilityCategory
        let deckWidth = hasInspector ? min(570, width * 0.47) : width
        let deckMetrics = DeckMetrics(width: deckWidth, sizeCategory: sizeCategory, hasInspector: hasInspector)
        let inspectorMetrics = DeckMetrics(width: max(0, width - deckWidth - 1), sizeCategory: sizeCategory)

        return ZStack(alignment: .top) {
            HStack(spacing: 0) {
                deckPage(visible, metrics: deckMetrics)
                    .frame(width: hasInspector ? deckWidth : nil)
                    .opacity(hasInspector || expanded == nil ? 1 : 0.32)
                    .allowsHitTesting(hasInspector || expanded == nil)
                    .accessibilityHidden(!hasInspector && expanded != nil)

                if hasInspector {
                    Rectangle()
                        .fill(LedgerPalette.divider)
                        .frame(width: 1)
                        .accessibilityHidden(true)
                    if let expanded = expanded {
                        detailPage(expanded, metrics: inspectorMetrics, allowsPullToClose: false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(reduceMotion ? .identity : .asymmetric(insertion: .identity, removal: .opacity))
                    } else {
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
                }
            }

            if !hasInspector, let expanded = expanded {
                detailPage(expanded, metrics: deckMetrics, allowsPullToClose: true)
                    .offset(y: reduceMotion ? 0 : dismissalOffset)
                    .zIndex(1)
                    .transition(reduceMotion ? .identity : .asymmetric(insertion: .identity, removal: .opacity))
            }
        }
    }

    private func deckPage(_ visible: [Subscription], metrics: DeckMetrics) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(count: visible.count, metrics: metrics)
                if showsSearch { searchField }

                if visible.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: metrics.overlaps ? 0 : 12) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, record in
                            deckCard(record, index: index, in: visible, metrics: metrics)
                                .zIndex(Double(index))
                        }
                    }
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(count: Int, metrics: DeckMetrics) -> some View {
        let heading = VStack(alignment: .leading, spacing: 5) {
            Text(showsArchive ? "已归档" : "订阅卡片")
                .font(.largeTitle.weight(.bold))
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("\(count) 张卡片")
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

    private var controls: some View {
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
            } else if let onFilters = onFilters {
                Menu {
                    Button { switchArchive(true) } label: { Label("归档", systemImage: "archivebox") }
                    Button(action: onFilters) { Label("高级筛选", systemImage: "line.horizontal.3.decrease.circle") }
                } label: {
                    controlIcon("ellipsis", filled: false)
                }
                .accessibilityLabel(Text("更多操作"))
            } else {
                Button {
                    switchArchive(true)
                } label: {
                    controlIcon("archivebox", filled: false)
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("归档"))
            }

            if !showsArchive {
                Button(action: onAdd) {
                    controlIcon("plus", filled: true)
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("添加订阅"))
            }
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

    @ViewBuilder private func deckCard(_ record: Subscription, index: Int, in visible: [Subscription], metrics: DeckMetrics) -> some View {
        let clipped = metrics.overlaps && index < visible.count - 1

        if expandedID == record.id {
            if metrics.hasInspector {
                selectionSlot(record, clipped: clipped, metrics: metrics)
            } else if metrics.overlaps {
                Color.clear.frame(height: clipped ? metrics.stripHeight : metrics.faceHeight)
            } else {
                cardFace(record, display: presentation(for: record), metrics: metrics)
                    .hidden()
            }
        } else {
            let up = canReorder && index > 0 ? visible[index - 1].id : nil
            let down = canReorder && index + 1 < visible.count ? visible[index + 1].id : nil
            let button = cardButton(record, clipped: clipped, metrics: metrics, moveUp: up, moveDown: down)

            if canReorder && visible.count > 1 {
                button
                    .onDrag { beginDrag(record.id) }
                    .onDrop(of: [Self.cardDragType], isTargeted: targetBinding(for: record.id)) { providers in
                        acceptDrop(providers, on: record.id)
                    }
            } else {
                button
            }
        }
    }

    private func selectionSlot(_ record: Subscription, clipped: Bool, metrics: DeckMetrics) -> some View {
        Button {
            setExpanded(nil)
        } label: {
            HStack(spacing: 8) {
                Text(record.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "checkmark.circle.fill")
                    .accessibilityHidden(true)
            }
            .foregroundColor(LedgerPalette.accent)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: clipped ? metrics.stripHeight : metrics.faceHeight)
            .background(RoundedRectangle(cornerRadius: 20).fill(LedgerPalette.accentFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(.isSelected)
        .accessibilityHint(Text("关闭所选卡片详情"))
    }

    private func cardButton(_ record: Subscription, clipped: Bool, metrics: DeckMetrics, moveUp: UUID?, moveDown: UUID?) -> some View {
        let amount = LedgerFormatting.amount(record.amount, currencyCode: record.currencyCode)
        let display = presentation(for: record)
        let accessParts: [String?] = [display.status, "\(record.currencyCode) \(amount)", record.cycle.title, display.summary]
        let accessValue = accessParts.compactMap { $0 }.joined(separator: "，")
        return Button {
            setExpanded(record.id)
        } label: {
            tappableFace(record, display: display, clipped: clipped, metrics: metrics)
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(dropTarget == record.id ? LedgerPalette.accent : Color.clear, lineWidth: 2)
                        .allowsHitTesting(false)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(record.name))
        .accessibilityValue(Text(accessValue))
        .accessibilityHint(Text(moveUp == nil && moveDown == nil ? "打开卡片详情" : "打开卡片详情。按住可拖动排序。"))
        .modifier(DeckMoveAction(title: "上移卡片", target: moveUp) { move(record.id, to: $0) })
        .modifier(DeckMoveAction(title: "下移卡片", target: moveDown) { move(record.id, to: $0) })
    }

    @ViewBuilder private func tappableFace(_ record: Subscription, display: SubscriptionPresentation, clipped: Bool, metrics: DeckMetrics) -> some View {
        if clipped {
            Color.clear
                .frame(height: metrics.stripHeight)
                .frame(maxWidth: .infinity)
                .background(
                    matchedFace(record, display: display, metrics: metrics)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false),
                    alignment: .top
                )
        } else {
            matchedFace(record, display: display, metrics: metrics)
        }
    }

    @ViewBuilder private func matchedFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics) -> some View {
        if reduceMotion {
            cardFace(record, display: display, metrics: metrics)
        } else {
            cardFace(record, display: display, metrics: metrics)
                .matchedGeometryEffect(id: record.id, in: faceGeometry, properties: .frame, anchor: .top)
        }
    }

    @ViewBuilder private func cardFace(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics) -> some View {
        let face = SubscriptionCardFace(subscription: record, presentation: display)
        if metrics.overlaps {
            face.frame(height: metrics.faceHeight)
                .shadow(color: Color.black.opacity(0.16), radius: 5, x: 0, y: 3)
        } else {
            face.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presentation(for record: Subscription) -> SubscriptionPresentation {
        let state = LedgerAnalytics.lifecycleState(for: record, in: snapshot, on: today)
        return SubscriptionPresentation(state: state, today: today)
    }

    private func detailPage(_ record: Subscription, metrics: DeckMetrics, allowsPullToClose: Bool) -> some View {
        let display = presentation(for: record)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                detailHeader(record, display: display, metrics: metrics, allowsPullToClose: allowsPullToClose)
                SubscriptionCardDetail(
                    subscription: record,
                    presentation: display,
                    onEdit: { onEdit(record) },
                    onArchive: { toggleArchive(record) },
                    onDelete: { alert = .delete(record) },
                    onPayments: onPayments.map { action in { action(record) } },
                    onLifecycle: onLifecycle.map { action in { action(record) } }
                )
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, 16)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas)
        .accessibilityAction(.escape) { setExpanded(nil) }
    }

    @ViewBuilder private func detailHeader(_ record: Subscription, display: SubscriptionPresentation, metrics: DeckMetrics, allowsPullToClose: Bool) -> some View {
        let header = VStack(alignment: .leading, spacing: 10) {
            closeButton
            matchedFace(record, display: display, metrics: metrics)
        }
        if allowsPullToClose {
            header.contentShape(Rectangle()).highPriorityGesture(dismissGesture)
        } else {
            header
        }
    }

    private var closeButton: some View {
        Button {
            setExpanded(nil)
        } label: {
            Label(showsArchive ? "返回归档" : "返回卡片", systemImage: "chevron.down")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dismissalOffset) { value, travel, transaction in
                let vertical = value.translation.height
                transaction.animation = nil
                travel = !reduceMotion && vertical > abs(value.translation.width) ? vertical * 0.88 : 0
            }
            .onEnded { value in
                let vertical = value.translation.height
                guard vertical > abs(value.translation.width), vertical > 0 else { return }
                if vertical >= 112 || (vertical >= 36 && value.predictedEndTranslation.height >= 176) {
                    setExpanded(nil)
                }
            }
    }

    private func setExpanded(_ id: UUID?) {
        finishDrag()
        withAnimation(reduceMotion ? nil : Self.spring) { expandedID = id }
        if id != nil { UISelectionFeedbackGenerator().selectionChanged() }
        resetAccessibilityFocus()
    }

    private func switchArchive(_ enabled: Bool) {
        finishDrag()
        query = ""
        showsSearch = false
        withAnimation(reduceMotion ? nil : Self.spring) { showsArchive = enabled }
        resetAccessibilityFocus()
    }

    private func resetAccessibilityFocus() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        DispatchQueue.main.async {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    private func beginDrag(_ id: UUID) -> NSItemProvider {
        let session = CardDrag(source: id)
        dragSession = session
        dropTarget = nil
        UISelectionFeedbackGenerator().selectionChanged()
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.cardDragType, visibility: .ownProcess) { completion in
            completion(Data(session.token.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    private func targetBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { dropTarget == id },
            set: { targeted in
                if targeted && dragSession?.source != nil && dragSession?.source != id {
                    dropTarget = id
                } else if dropTarget == id {
                    dropTarget = nil
                }
            }
        )
    }

    private func acceptDrop(_ providers: [NSItemProvider], on target: UUID) -> Bool {
        guard canReorder, let drag = dragSession, drag.source != target,
              let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(Self.cardDragType) }) else { return false }

        provider.loadDataRepresentation(forTypeIdentifier: Self.cardDragType) { payload, _ in
            DispatchQueue.main.async {
                guard dragSession?.token == drag.token else { return }
                defer { finishDrag() }
                guard canReorder, payload == Data(drag.token.uuidString.utf8) else { return }
                move(drag.source, to: target)
            }
        }
        return true
    }

    private func finishDrag() {
        dragSession = nil
        dropTarget = nil
    }

    private func move(_ source: UUID, to target: UUID) {
        guard source != target else { return }
        do {
            try withAnimation(reduceMotion ? nil : Self.spring) { try onMove(source, target) }
            UISelectionFeedbackGenerator().selectionChanged()
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: "卡片顺序已更新")
            }
        } catch {
            alert = .failure("无法移动卡片", error.localizedDescription)
        }
    }

    private func toggleArchive(_ record: Subscription) {
        do {
            try leaveAfterSaving { try onArchive(record.id, !record.isArchived) }
            UISelectionFeedbackGenerator().selectionChanged()
        } catch {
            alert = .failure("无法\(record.isArchived ? "恢复" : "归档")卡片", error.localizedDescription)
        }
    }

    private func delete(_ record: Subscription) {
        do {
            try leaveAfterSaving { try onDelete(record.id) }
        } catch {
            alert = .failure("无法删除卡片", error.localizedDescription)
        }
    }

    private func leaveAfterSaving(_ save: () throws -> Void) throws {
        try withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            try save()
            expandedID = nil
        }
        finishDrag()
        resetAccessibilityFocus()
    }

    private func makeAlert(_ item: DeckAlert) -> Alert {
        switch item {
        case .delete(let record):
            return Alert(
                title: Text("删除「\(record.name)」？"),
                message: Text("账本会移除这张卡片及其提醒，已记录的付款和退款会保留。请到商家处取消实际订阅。"),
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
    var hasInspector = false

    var overlaps: Bool {
        switch sizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return false
        default: return !sizeCategory.isAccessibilityCategory
        }
    }

    var stacksHeader: Bool { sizeCategory.isAccessibilityCategory || width < (overlaps ? 338 : 450) }
    var faceHeight: CGFloat { width >= 560 ? 145 : 140 }
    var stripHeight: CGFloat { 72 }
    var gutter: CGFloat { width < 360 ? 16 : 20 }
}

private struct CardDrag {
    let source: UUID
    let token = UUID()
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
