import SwiftUI

struct SubscriptionCardFace: View {
    static let aspectRatio: CGFloat = 1.586
    static let cornerRadius: CGFloat = 22

    let subscription: Subscription
    let presentation: SubscriptionPresentation
    var allowsMotion = false
    var exposedHeight: CGFloat? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""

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
        let outline = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let surface = CardBackgroundView(preset: preset, appearance: subscription.appearance,
                                         allowsMotion: allowsMotion,
                                         identitySeed: subscription.id.uuidString,
                                         protectsText: true, softensPrint: stacksText || presentation.isFreeTrial)
            .clipShape(outline)
            .overlay(outline.strokeBorder(ink.primary.opacity(contrast == .increased ? 0.62 : 0.21),
                                          lineWidth: contrast == .increased ? 1.5 : 0.75))
        return SubscriptionPassLabel(subscription: subscription, presentation: presentation,
                                     ink: ink, exposedHeight: exposedHeight, stacksText: stacksText)
            .foregroundColor(ink.primary)
            .background(surface)
            .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionPassLabel: View {
    let subscription: Subscription
    let presentation: SubscriptionPresentation
    let ink: CardBackgroundInk
    let exposedHeight: CGFloat?
    let stacksText: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .title2) private var amountSize: CGFloat = 22

    private var statusTint: Color {
        if contrast == .increased { return ink.primary }
        switch presentation.tone {
        case .neutral: return ink.accent
        case .muted: return ink.secondary
        case .information: return ink.information
        case .warning: return ink.warning
        case .critical: return ink.critical
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Spacer(minLength: 0)
            if exposedHeight == nil {
                footer
            }
        }
        .padding(.horizontal, 16)
        // Keep the actual card at full size for the matched transition. Only the
        // exposed header moves to the optical center of the chosen stack strip.
        .padding(.top, exposedHeight.map { max(8, ($0 - 44) / 2) } ?? 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var header: some View {
        if stacksText {
            VStack(alignment: .leading, spacing: 10) {
                identity
                price(alignment: .leading)
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                identity
                    .frame(minWidth: 98, maxWidth: .infinity, alignment: .leading)
                price(alignment: .trailing)
                    .layoutPriority(1)
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 10) {
            Image(systemName: subscription.category.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(ink.stamp)
                .frame(width: 38, height: 38)
                .background(Circle().fill(ink.seal))
                .overlay(Circle().inset(by: 2.5).stroke(ink.stamp.opacity(0.34), lineWidth: 0.65))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(subscription.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.85)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if presentation.needsAttention {
                        Image(systemName: presentation.symbol)
                            .accessibilityHidden(true)
                    }
                    Text(presentation.compactSummary)
                        .lineLimit(stacksText ? nil : 1)
                        .minimumScaleFactor(0.8)
                }
                .font(.caption.weight(.medium))
                .foregroundColor(statusTint)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func price(alignment: HorizontalAlignment) -> some View {
        let label = presentation.priceLabel(for: subscription, compact: exposedHeight != nil)
        return VStack(alignment: alignment, spacing: 1) {
            Text(label.amount)
                .font(.system(size: amountSize, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.55)
            Text(label.caption)
                .font(.caption.weight(.medium))
                .foregroundColor(ink.secondary)
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.78)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(presentation.priceAccessibilityDescription(for: subscription)))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let trialPrice = presentation.trialPriceDescription(for: subscription) {
                Text(trialPrice)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(ink.accent)
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.76)
            }
            if stacksText {
                focusDate
                planDetails(alignment: .leading)
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    focusDate
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    planDetails(alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder private var focusDate: some View {
        if let date = presentation.state.focusDate, let kind = presentation.state.focusKind {
            VStack(alignment: .leading, spacing: 4) {
                Text(presentation.focusTitle(for: kind, on: date))
                    .font(.caption)
                    .foregroundColor(ink.secondary)
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.8)
                Text(date, style: .date)
                    .font(.headline.monospacedDigit())
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func planDetails(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(subscription.planName ?? subscription.category.title)
                .font(.caption)
                .foregroundColor(ink.secondary)
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 5) {
                Image(systemName: presentation.symbol)
                    .accessibilityHidden(true)
                Text(presentation.status)
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.76)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(statusTint)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SubscriptionPresentation {
    enum Tone {
        case neutral, muted, information, warning, critical
    }

    let state: SubscriptionLifecycleState
    let today: Date
    var calendar = LedgerCalendar.current

    var status: String { state.primaryTitle }

    var isFreeTrial: Bool { state.phase == .trial }

    func priceLabel(for subscription: Subscription, compact: Bool) -> (amount: String, caption: String) {
        // In a stack the footer with the paid plan is hidden. Use the existing
        // price slot for the next bill, leaving the trial countdown on the left.
        if compact, let preview = state.trialBalancePreview {
            return (LedgerFormatting.amount(preview.amount, currencyCode: preview.currencyCode),
                    LedgerLocalization.format("试用后 · %@", shortDate(preview.date)))
        }
        let amount = LedgerFormatting.amount(isFreeTrial ? 0 : subscription.amount, currencyCode: subscription.currencyCode)
        let caption = isFreeTrial
            ? LedgerLocalization.format("试用费 · %@ · %@", subscription.currencyCode, subscription.cycle.title)
            : "\(subscription.cycle.title) · \(subscription.currencyCode)"
        return (amount, caption)
    }

    func trialPriceDescription(for subscription: Subscription) -> String? {
        guard isFreeTrial else { return nil }
        if state.trialBalancePreview != nil {
            let next = priceLabel(for: subscription, compact: true)
            return "\(next.caption) · \(next.amount)"
        }
        let label = LedgerLocalization.text("付费套餐参考价")
        let amount = LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode)
        return "\(label) \(amount) · \(subscription.cycle.title)"
    }

    func compactDetailPrice(for subscription: Subscription) -> String {
        guard isFreeTrial else { return LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode) }
        guard let preview = state.trialBalancePreview else { return state.phase.title }
        let amount = LedgerFormatting.amount(preview.amount, currencyCode: preview.currencyCode)
        return LedgerLocalization.format("试用后 · %@", amount)
    }

    func priceAccessibilityDescription(for subscription: Subscription) -> String {
        let amount = "\(subscription.currencyCode) \(priceLabel(for: subscription, compact: false).amount)"
        if let preview = state.trialBalancePreview {
            let label = priceLabel(for: subscription, compact: true)
            let next = [label.caption, preview.currencyCode, label.amount].joined(separator: " · ")
            return LedgerLocalization.format("试用费用，%@，%@", amount, next)
        }
        if let trial = trialPriceDescription(for: subscription) {
            return LedgerLocalization.format("试用费用，%@，%@", amount, trial)
        }
        return "\(amount)，\(subscription.cycle.title)"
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

    private func shortDate(_ date: Date) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: today)
        return LedgerLocalization.date(date, template: sameYear ? "MMMd" : "yMMMd")
    }
}
