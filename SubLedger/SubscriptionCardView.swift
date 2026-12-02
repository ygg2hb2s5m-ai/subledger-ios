import SwiftUI

struct SubscriptionCardFace: View {
    static let aspectRatio: CGFloat = 1.586
    static let cornerRadius: CGFloat = 22

    let subscription: Subscription
    let presentation: SubscriptionPresentation
    var allowsMotion = false
    var allowsLighting = true
    var lightOffset: CGSize = .zero

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""
    @ScaledMetric(relativeTo: .title2) private var amountSize: CGFloat = 23

    private var preset: CardBackgroundPreset {
        CardBackgroundCatalog.resolved(appearance: subscription.appearance, defaultID: defaultPreset,
                                       category: subscription.cardTheme ?? subscription.category)
    }

    private var ink: CardBackgroundInk {
        CardBackgroundInk(preset: preset, appearance: subscription.appearance)
    }

    private var statusTint: Color {
        switch presentation.tone {
        case .neutral: return ink.accent
        case .muted: return ink.secondary
        case .information: return ink.information
        case .warning: return ink.warning
        case .critical: return ink.critical
        }
    }

    private var stacksText: Bool {
        switch sizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return true
        default: return sizeCategory.isAccessibilityCategory
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            planDetails
            Spacer(minLength: 0)
            footer
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundColor(ink.primary)
        .background(cardSurface)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var header: some View {
        if stacksText {
            VStack(alignment: .leading, spacing: 10) {
                identity
                price(alignment: .leading)
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                identity
                    .frame(minWidth: 108, alignment: .leading)
                Spacer(minLength: 0)
                price(alignment: .trailing)
                    .layoutPriority(1)
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 8) {
            Image(systemName: subscription.category.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(ink.accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(ink.accent.opacity(0.14)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(subscription.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(stacksText ? nil : 1)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: presentation.symbol)
                        .accessibilityHidden(true)
                    Text(presentation.compactSummary)
                        .lineLimit(stacksText ? nil : 1)
                        .minimumScaleFactor(0.76)
                }
                .font(.caption2.weight(.medium))
                .foregroundColor(statusTint)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var planDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let trialPrice = presentation.trialPriceDescription(for: subscription) {
                Text(trialPrice)
                    .font(.caption.weight(.medium))
                    .foregroundColor(ink.accent)
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.76)
            }
            if let plan = subscription.planName {
                Text(plan)
                    .font(.caption)
                    .foregroundColor(ink.secondary)
                    .lineLimit(stacksText ? nil : 1)
            } else if !presentation.isFreeTrial {
                Text(subscription.category.title)
                    .font(.caption)
                    .foregroundColor(ink.secondary)
            }
        }
    }

    private func price(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(presentation.cardPrice(for: subscription))
                .font(.system(size: amountSize, weight: .semibold).monospacedDigit())
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.55)
            Text(presentation.isFreeTrial
                ? LedgerLocalization.format("试用费 · %@ · %@", subscription.currencyCode, subscription.cycle.title)
                : "\(subscription.cycle.title) · \(subscription.currencyCode)")
                .font(.caption2.weight(.medium))
                .foregroundColor(ink.accent)
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.78)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(presentation.priceAccessibilityDescription(for: subscription)))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(ink.primary.opacity(contrast == .increased ? 0.45 : 0.18))
                .frame(height: 1)
                .accessibilityHidden(true)

            if stacksText {
                VStack(alignment: .leading, spacing: 8) {
                    focusDate
                    statusBadge
                }
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    focusDate
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    statusBadge
                }
            }
        }
    }

    @ViewBuilder private var focusDate: some View {
        if let date = presentation.state.focusDate, let kind = presentation.state.focusKind {
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.title)
                    .font(.caption)
                    .foregroundColor(ink.secondary)
                Text(date, style: .date)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var statusBadge: some View {
        let tint = statusTint
        return HStack(spacing: 5) {
            Image(systemName: presentation.symbol)
                .accessibilityHidden(true)
            Text(presentation.status)
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.76)
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(contrast == .increased ? 0.05 : 0.08)))
    }

    private var cardSurface: some View {
        let outline = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        return CardBackgroundView(preset: preset, appearance: subscription.appearance,
                                  allowsMotion: allowsMotion, allowsLighting: allowsLighting,
                                  lightOffset: lightOffset, identitySeed: subscription.id.uuidString,
                                  protectsText: true)
            .clipShape(outline)
            .overlay(outline.strokeBorder(ink.primary.opacity(contrast == .increased ? 0.62 : 0.24), lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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

    func cardPrice(for subscription: Subscription) -> String {
        LedgerFormatting.amount(isFreeTrial ? 0 : subscription.amount, currencyCode: subscription.currencyCode)
    }

    func trialPriceDescription(for subscription: Subscription) -> String? {
        guard isFreeTrial else { return nil }
        let willChargeAfterTrial = state.nextChargeDate.map { charge in
            guard let trialEnd = subscription.trialEndDate else { return false }
            return charge >= trialEnd
        } ?? false
        let label = willChargeAfterTrial ? LedgerLocalization.text("试用后预计费用") : LedgerLocalization.text("付费套餐参考价")
        let amount = LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode)
        return "\(label) \(amount) · \(subscription.cycle.title)"
    }

    func priceAccessibilityDescription(for subscription: Subscription) -> String {
        let amount = "\(subscription.currencyCode) \(cardPrice(for: subscription))"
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

    var summary: String? {
        guard let date = state.focusDate, let kind = state.focusKind else { return nil }
        let title = kind.title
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
        default: shortTitle = kind.title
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
