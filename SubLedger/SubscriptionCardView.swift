import SwiftUI

struct SubscriptionCardFace: View {
    static let aspectRatio: CGFloat = 1.586
    static let cornerRadius: CGFloat = 22

    let subscription: Subscription
    let presentation: SubscriptionPresentation
    var allowsMotion = false
    var compact = false
    var faceHeight: CGFloat? = nil
    var showsDisclosure = false
    var motionReplay = 0
    var touchTravel: CGSize = .zero
    var coverCue: OrbitCue = .arrive

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""
    @GestureState(resetTransaction: Transaction(animation: .interactiveSpring(response: 0.29, dampingFraction: 0.89)))
    private var localTravel: CGSize = .zero

    // Observe only the exposed pass. Ownership of the scroll, reorder and
    // detail drag gestures stays with the deck. GestureState also resets on
    // cancellation, such as an incoming call halfway through a touch.
    private var reflectionDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($localTravel) { value, travel, transaction in
                transaction.disablesAnimations = true
                travel = CGSize(width: value.translation.width / 124, height: value.translation.height / 78)
            }
    }

    private var stacksText: Bool {
        switch sizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return true
        default: return sizeCategory.isAccessibilityCategory
        }
    }

    var body: some View {
        let preset = CardBackgroundCatalog.resolved(appearance: subscription.appearance, defaultID: defaultPreset,
                                                     category: subscription.cardTheme ?? subscription.category)
        let ink = CardBackgroundInk(preset: preset, appearance: subscription.appearance)
        let observesTouch = showsDisclosure && !compact && allowsMotion && !reduceMotion && preset.orbitAssetName != nil
        let outline = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let surface = CardBackgroundView(preset: preset, appearance: subscription.appearance,
                                         allowsMotion: allowsMotion,
                                         identitySeed: subscription.id.uuidString,
                                         protectsText: true, softensPrint: stacksText || subscription.name.count > 16,
                                         motionReplay: motionReplay,
                                         touchTravel: observesTouch && touchTravel == .zero ? localTravel : touchTravel,
                                         coverCue: coverCue)
        // The print and the live lighting have their own transforms. Clip the
        // complete, sized pass once, inside the shadow and matched transition.
        return SubscriptionPassLabel(subscription: subscription, presentation: presentation,
                                     ink: ink, compact: compact,
                                     stacksText: stacksText, showsDisclosure: showsDisclosure)
            .foregroundColor(ink.primary)
            .frame(height: faceHeight)
            .background(surface)
            .clipShape(outline)
            .overlay(outline.strokeBorder(ink.primary.opacity(contrast == .increased ? 0.62 : 0.16),
                                          lineWidth: contrast == .increased ? 1.5 : 0.75))
            .simultaneousGesture(reflectionDrag, including: observesTouch ? .all : .subviews)
            .accessibilityElement(children: .combine)
    }
}

// Only a detail or editor preview opts in. The deck's button, scrolling and
// page/dismiss drags keep their original gesture ownership.
struct CoverReplayTarget: ViewModifier {
    let enabled: Bool
    @Binding var replay: Int

    func body(content: Content) -> some View {
        if enabled {
            content
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { _ in replay &+= 1 })
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text("重播封面动画"))
                .accessibilityAction { replay &+= 1 }
        } else {
            content
        }
    }
}

private struct SubscriptionPassLabel: View {
    let subscription: Subscription
    let presentation: SubscriptionPresentation
    let ink: CardBackgroundInk
    let compact: Bool
    let stacksText: Bool
    let showsDisclosure: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 33

    private var symbol: String {
        switch subscription.category {
        case .entertainment: return "waveform"
        case .productivity: return "triangle"
        case .storage: return "cloud"
        case .education: return "book"
        case .health: return "heart"
        case .utilities: return "bolt"
        case .other: return "square.grid.2x2"
        }
    }

    private var statusTint: Color {
        if contrast == .increased { return ink.primary }
        return presentation.tone == .critical ? ink.critical : ink.secondary
    }

    var body: some View {
        let price = presentation.priceLabel(for: subscription, compact: compact)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                badge
                VStack(alignment: .leading, spacing: 2) {
                    Text(subscription.name)
                        .font(.headline.weight(.semibold))
                        .lineLimit(stacksText ? nil : 1)
                        .minimumScaleFactor(0.82)
                    subtitle(price: price)
                }
                .shadow(color: textShadow, radius: 3, y: 1)
            }
            if !compact {
                Spacer(minLength: presentation.convertedAmount == nil ? 12 : 6)
                footer(price: price)
                    .transition(.modifier(active: PassFooterTransition(animatableData: 1),
                                          identity: PassFooterTransition(animatableData: 0)))
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, compact ? 6 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
    }

    private var textShadow: Color {
        ink.isDark ? .clear : .black.opacity(0.55)
    }

    // Bind the price to the cover itself, including when the matched face
    // moves out of a button. Light covers keep their intentional dark ink.
    private func priceText(_ amount: String) -> some View {
        Text(verbatim: amount)
            .foregroundColor(ink.isDark ? ink.primary : .white)
            .transaction { $0.animation = nil }
    }

    private var badge: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundColor(ink.stamp)
            .frame(width: 38, height: 38)
            .background(shape.fill(ink.seal))
            .overlay(shape.strokeBorder(ink.primary.opacity(0.14), lineWidth: 0.75))
            .accessibilityHidden(true)
    }

    @ViewBuilder private func subtitle(price: (amount: String, caption: String)) -> some View {
        if compact, let deadline = presentation.trialDeadline(compact: true) {
            // The date on the rail is the deadline, not necessarily the debit.
            // Keep both labels visible even in the shortest density.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                priceText(price.amount).font(.footnote.weight(.semibold))
                conversion
            }
            .lineLimit(1).minimumScaleFactor(0.78)
            Text(presentation.state.trialBalancePreview == nil ? deadline : deadline + " · " + price.caption)
                .font(.caption.weight(.medium))
                .foregroundColor(statusTint)
                .lineLimit(1).allowsTightening(true).minimumScaleFactor(0.75)
        } else {
            let note = compact ? "\(price.amount) · \(price.caption)" : (presentation.trialDeadline() ?? presentation.compactSummary)
            statusLine(note)
            if compact { conversion }
        }
    }

    private func statusLine(_ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if presentation.tone == .critical || presentation.state.primary == .renewalUnconfirmed {
                Image(systemName: presentation.symbol).accessibilityHidden(true)
            }
            // Swap only this line, without cross-fading two strings in the
            // same space. The containing header still travels with the pass.
            Group {
                if compact { priceText(note) } else { Text(note) }
            }
            .lineLimit(stacksText ? nil : 1)
            .allowsTightening(true)
            .minimumScaleFactor(0.78)
            .id(note)
            .transition(.identity)
        }
        .font(.footnote.weight(.medium))
        .foregroundColor(compact && presentation.tone != .critical ? ink.primary : statusTint)
    }

    @ViewBuilder private var conversion: some View {
        if let amount = presentation.convertedAmount {
            Text(verbatim: amount)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundColor(contrast == .increased ? ink.primary : ink.secondary)
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.78)
                .transition(.identity)
        }
    }

    @ViewBuilder private func footer(price: (amount: String, caption: String)) -> some View {
        if stacksText {
            VStack(alignment: .leading, spacing: 10) {
                amount(price: price)
                accessory
            }
        } else {
            HStack(alignment: .bottom, spacing: 8) {
                amount(price: price)
                Spacer(minLength: 0)
                accessory
            }
        }
    }

    private func amount(price: (amount: String, caption: String)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let note = presentation.trialCardNote(for: subscription) {
                Text(note)
                    .font(.caption.weight(.medium))
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.76)
            }
            if stacksText {
                priceText(price.amount)
                    .font(.system(size: amountSize, weight: .semibold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(price.caption).font(.footnote)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    priceText(price.amount)
                        .font(.system(size: amountSize, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.46)
                    Text(price.caption)
                        .font(.footnote.weight(.medium))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            conversion
        }
        .shadow(color: textShadow, radius: 3, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(presentation.priceAccessibilityDescription(for: subscription)))
    }

    @ViewBuilder private var accessory: some View {
        if showsDisclosure {
            Image(systemName: direction == .rightToLeft ? "arrow.up.left" : "arrow.up.right")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.black.opacity(0.42)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.36), lineWidth: 0.75))
                .accessibilityHidden(true)
        } else if let date = presentation.state.focusDate, let kind = presentation.state.focusKind {
            HStack(spacing: 5) {
                Image(systemName: "calendar").accessibilityHidden(true)
                Text(presentation.focusTitle(for: kind, on: date) + " · " + presentation.shortDate(date))
                    .lineLimit(stacksText ? nil : 2)
                    .minimumScaleFactor(0.78)
            }
            .font(.caption.weight(.medium))
            .foregroundColor(.white)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.66)))
        }
    }
}

// The compact header already takes over the price. Move the footer clear of
// the shrinking edge and fade it within the first eighth of the height change.
// Following the pass spring also handles interrupted or reversed swipes.
private struct PassFooterTransition: AnimatableModifier {
    var animatableData: CGFloat

    func body(content: Content) -> some View {
        let hidden = min(1, max(0, animatableData * 8))
        return content.opacity(1 - Double(hidden)).offset(y: -22 * hidden)
    }
}

struct SubscriptionPresentation {
    enum Tone {
        case neutral, muted, information, warning, critical
    }

    let state: SubscriptionLifecycleState
    let today: Date
    var calendar = LedgerCalendar.current
    var convertedAmount: String?

    var status: String { state.primaryTitle }

    // A retry for a past bill can remain in focus after a new trial starts.
    private var showsTrialPrice: Bool { state.phase == .trial && reviewedBillDate == nil }

    func trialDeadline(compact: Bool = false) -> String? {
        guard state.focusKind == .trialEnd, let day = state.focusDate else { return nil }
        return LedgerLocalization.format("试用结束 %@", shortDate(day, numeric: compact))
    }

    // The trial end on the date rail may precede the first bill. Keep the
    // quoted balance and its own billing date together on either size of pass.
    private func firstBalance(compact: Bool = false) -> (amount: String, caption: String)? {
        guard let preview = state.trialBalancePreview else { return nil }
        return (LedgerFormatting.amount(preview.amount, currencyCode: preview.currencyCode),
                LedgerLocalization.format("扣费 %@", shortDate(preview.date, numeric: compact)))
    }

    func referencePrice(for subscription: Subscription) -> Decimal {
        subscription.price(on: state.nextChargeDate ?? today, calendar: calendar)
    }

    // Keep the amount, currency and caption on the same bill. A retry after a
    // price change still belongs to the original bill, even on a compact pass.
    private func originalPrice(for subscription: Subscription) -> (amount: Decimal, currency: String, caption: String) {
        if showsTrialPrice {
            return (0, subscription.currencyCode, state.phase.title)
        }
        let quote: (amount: Decimal, currencyCode: String)
        let planPrice: Decimal
        if let bill = state.billing, bill.dueDate == reviewedBillDate {
            quote = (bill.quotedAmount, bill.currencyCode)
            planPrice = subscription.price(on: bill.dueDate, calendar: calendar)
        } else {
            planPrice = referencePrice(for: subscription)
            quote = state.nextBillQuote ?? (planPrice, subscription.currencyCode)
        }
        let differs = quote.currencyCode != subscription.currencyCode || quote.amount != planPrice
        return (quote.amount, quote.currencyCode,
                differs ? LedgerLocalization.text("账单报价") : subscription.billingCycleTitle)
    }

    private func displayedPrice(for subscription: Subscription) -> (amount: String, currency: String, caption: String) {
        let quote = originalPrice(for: subscription)
        return (LedgerFormatting.amount(quote.amount, currencyCode: quote.currency), quote.currency, quote.caption)
    }

    // Resolve this before rendering. Detached dissolve snapshots and VoiceOver
    // must use the same quote as the face, including any prepaid trial balance.
    func priced(for subscription: Subscription, in target: String?, rates: LedgerExchangeRates) -> Self {
        var result = self
        result.convertedAmount = nil
        guard let target = target else { return result }
        let source: String
        let amount: Decimal
        if let trial = state.trialBalancePreview {
            source = trial.currencyCode
            amount = trial.amount
        } else {
            let price = originalPrice(for: subscription)
            source = price.currency
            amount = price.amount
        }
        guard source != target, amount > 0, let converted = rates.total([source: amount], in: target) else { return result }
        result.convertedAmount = "≈ " + LedgerFormatting.amount(converted, currencyCode: target)
        return result
    }

    func priceLabel(for subscription: Subscription, compact: Bool) -> (amount: String, caption: String) {
        if let balance = firstBalance(compact: compact) { return balance }
        let price = displayedPrice(for: subscription)
        if compact {
            switch state.primary {
            case .paymentIssue, .renewalUnconfirmed, .paused, .expired, .terminated, .cancelled, .completed, .autoRenewOff:
                return (price.amount, status)
            default: break
            }
        }
        return (price.amount, price.caption)
    }

    func trialCardNote(for subscription: Subscription) -> String? {
        guard showsTrialPrice, state.trialBalancePreview == nil else { return nil }
        let label = LedgerLocalization.text("付费套餐参考价")
        let amount = LedgerFormatting.amount(referencePrice(for: subscription), currencyCode: subscription.currencyCode)
        return "\(label) \(amount) · \(subscription.billingCycleTitle)"
    }

    func compactDetailPrice(for subscription: Subscription) -> String {
        guard showsTrialPrice else { return displayedPrice(for: subscription).amount }
        guard let balance = firstBalance() else { return state.phase.title }
        return LedgerLocalization.format("试用后 · %@", balance.amount)
    }

    func priceAccessibilityDescription(for subscription: Subscription) -> String {
        let price = displayedPrice(for: subscription)
        let amount = "\(price.currency) \(price.amount)"
        let estimate = convertedAmount.map { " · " + $0 } ?? ""
        if let preview = state.trialBalancePreview, let balance = firstBalance() {
            let next = [balance.caption, preview.currencyCode, balance.amount].joined(separator: " · ")
            return LedgerLocalization.format("试用费用，%@，%@", amount, next) + estimate
        }
        if let trial = trialCardNote(for: subscription) {
            return LedgerLocalization.format("试用费用，%@，%@", amount, trial)
        }
        return "\(amount)，\(price.caption)" + estimate
    }

    var tone: Tone {
        switch state.primary {
        case .paymentIssue, .graceEnding: return .critical
        case .trialEnding, .renewalUnconfirmed, .renewalToday, .expiring, .renewalSoon: return .warning
        case .trial, .scheduled: return .information
        case .paused, .expired, .terminated, .cancelled, .completed, .autoRenewOff: return .muted
        case .active: return .neutral
        }
    }

    var symbol: String {
        switch state.primary {
        case .paymentIssue: return "exclamationmark.triangle.fill"
        case .graceEnding, .expiring, .trialEnding: return "hourglass"
        case .renewalUnconfirmed: return "questionmark.circle"
        case .renewalToday, .renewalSoon: return "clock"
        case .trial: return "hourglass"
        case .scheduled: return "calendar"
        case .paused: return "pause.circle"
        case .autoRenewOff: return "minus.circle"
        case .expired, .terminated, .cancelled: return "xmark.circle"
        case .active, .completed: return "checkmark.circle"
        }
    }

    var isHistorical: Bool {
        switch state.primary {
        case .expired, .terminated, .cancelled, .completed: return true
        default: return false
        }
    }

    var needsAttention: Bool { tone == .warning || tone == .critical }

    var attentionColor: Color {
        tone == .critical ? .red : LedgerPalette.warning
    }

    // The bill under review can be months older than the next projected charge.
    var reviewedBillDate: Date? {
        switch state.primary {
        case .paymentIssue, .renewalUnconfirmed: return state.billing?.dueDate
        default: return nil
        }
    }

    func focusTitle(for kind: SubscriptionLifecycleState.FocusKind, on date: Date) -> String {
        if kind == .charge && (date == reviewedBillDate || date < calendar.startOfDay(for: today)) {
            return LedgerLocalization.text("账单日期")
        }
        return kind.title
    }

    var summary: String? {
        guard let date = state.focusDate, let kind = state.focusKind else { return nil }
        let title = focusTitle(for: kind, on: date)
        let days = state.daysRemaining ?? 0
        switch days {
        case 0: return LedgerLocalization.format("今天 · %@", title)
        case 1: return LedgerLocalization.format("明天 · %@", title)
        case 2...: return LedgerLocalization.format("%@ %@ · %lld 天后", shortDate(date), title, days)
        default: return "\(shortDate(date)) \(title)"
        }
    }

    var compactSummary: String {
        switch state.primary {
        case .paymentIssue, .renewalUnconfirmed, .expired, .cancelled, .completed: return status
        default: break
        }
        guard let date = state.focusDate, let kind = state.focusKind else { return status }
        let days = state.daysRemaining ?? calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: date)
        ).day ?? 0
        if kind == .rightsEnd && days >= 0 && state.renewalMode == .disabled && state.isActive {
            return days == 0 ? LedgerLocalization.text("权益今天结束") : LedgerLocalization.format("权益还剩 %lld 天", days)
        }
        let shortTitle: String
        switch kind {
        case .start: shortTitle = LedgerLocalization.text("生效")
        case .terminated: shortTitle = LedgerLocalization.text("终止")
        default: shortTitle = focusTitle(for: kind, on: date)
        }
        switch days {
        case 0: return LedgerLocalization.format("今日%@", shortTitle)
        case 1: return LedgerLocalization.format("明日%@", shortTitle)
        case 2...: return LedgerLocalization.format("%lld 天后%@", days, shortTitle)
        default: return "\(shortDate(date)) \(shortTitle)"
        }
    }

    fileprivate func shortDate(_ date: Date, numeric: Bool = false) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: today)
        if numeric { return LedgerLocalization.date(date, template: sameYear ? "Md" : "yMd") }
        return LedgerLocalization.date(date, template: sameYear ? "MMMd" : "yMMMd")
    }
}
