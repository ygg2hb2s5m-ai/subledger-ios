import SwiftUI

struct SubscriptionCardFace: View {
    static let aspectRatio: CGFloat = 1.586
    static let cornerRadius: CGFloat = 22

    let subscription: Subscription
    let presentation: SubscriptionPresentation

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .title2) private var amountSize: CGFloat = 23

    private var theme: SubscriptionCardTheme {
        SubscriptionCardTheme(category: subscription.cardTheme ?? subscription.category)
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
        .foregroundColor(SubscriptionCardTheme.ink)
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
                .foregroundColor(theme.accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.accent.opacity(0.14)))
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
                .foregroundColor(theme.tint(for: presentation.tone))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var planDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let trialPrice = presentation.trialPriceDescription(for: subscription) {
                Text(trialPrice)
                    .font(.caption.weight(.medium))
                    .foregroundColor(theme.accent)
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.76)
            }
            if let plan = subscription.planName {
                Text(plan)
                    .font(.caption)
                    .foregroundColor(SubscriptionCardTheme.secondary)
                    .lineLimit(stacksText ? nil : 1)
            } else if !presentation.isFreeTrial {
                Text(subscription.category.title)
                    .font(.caption)
                    .foregroundColor(SubscriptionCardTheme.secondary)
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
                ? "试用费 · \(subscription.currencyCode) · \(subscription.cycle.title)"
                : "\(subscription.cycle.title) · \(subscription.currencyCode)")
                .font(.caption2.weight(.medium))
                .foregroundColor(theme.accent)
                .lineLimit(stacksText ? nil : 1)
                .minimumScaleFactor(0.78)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(presentation.priceAccessibilityDescription(for: subscription)))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(SubscriptionCardTheme.ink.opacity(contrast == .increased ? 0.45 : 0.18))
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
                    .foregroundColor(SubscriptionCardTheme.secondary)
                Text(date, style: .date)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .lineLimit(stacksText ? nil : 1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var statusBadge: some View {
        let tint = theme.tint(for: presentation.tone)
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
        let increasedContrast = contrast == .increased
        return outline
            .fill(LinearGradient(gradient: Gradient(colors: [increasedContrast ? theme.dark : theme.light, theme.dark]),
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                SubscriptionCardContours()
                    .stroke(theme.accent.opacity(increasedContrast ? 0 : 0.08), lineWidth: 1)
                    .clipShape(outline)
            )
            .overlay(outline.strokeBorder(theme.accent.opacity(increasedContrast ? 0.60 : 0.18), lineWidth: 1))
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
        let label = willChargeAfterTrial ? "试用后预计费用" : "付费套餐参考价"
        let amount = LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode)
        return "\(label) \(amount) · \(subscription.cycle.title)"
    }

    func priceAccessibilityDescription(for subscription: Subscription) -> String {
        let amount = "\(subscription.currencyCode) \(cardPrice(for: subscription))"
        if let trial = trialPriceDescription(for: subscription) {
            return "试用费用，\(amount)，\(trial)"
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
        case 0: return "今天 · \(title)"
        case 1: return "明天 · \(title)"
        case 2...: return "\(shortDate(date)) \(title) · \(days) 天后"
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
            return days == 0 ? "权益今天结束" : "权益还剩 \(days) 天"
        }
        let shortTitle: String
        switch kind {
        case .start: shortTitle = "生效"
        case .trialEnd: shortTitle = "试用结束"
        case .retry: shortTitle = "预计重试"
        case .graceEnd: shortTitle = "宽限期结束"
        case .charge: shortTitle = "预计扣费"
        case .rightsEnd: shortTitle = "权益结束"
        case .terminated: shortTitle = "终止"
        case .resume: shortTitle = "预计恢复"
        }
        switch days {
        case 0: return "今日\(shortTitle)"
        case 1: return "明日\(shortTitle)"
        case 2...: return "\(days) 天后\(shortTitle)"
        default: return "\(shortDate(date)) \(shortTitle)"
        }
    }

    private func shortDate(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let suffix = "\(components.month ?? 0) 月 \(components.day ?? 0) 日"
        if let year = components.year, year != calendar.component(.year, from: today) {
            return "\(year) 年 \(suffix)"
        }
        return suffix
    }
}

private struct SubscriptionCardTheme {
    let light: Color
    let dark: Color
    let accent: Color

    static let ink = rgb(0xF5F4EF)
    static let secondary = rgb(0xD0D5D8)
    private static let caution = rgb(0xFFDBAE)
    private static let critical = rgb(0xFFB9B1)
    private static let informational = rgb(0xB9D8FF)

    init(category: SubscriptionCategory) {
        switch category {
        case .entertainment:
            light = Self.rgb(0x4F3732)
            dark = Self.rgb(0x292328)
            accent = Self.rgb(0xF2C1A2)
        case .education:
            light = Self.rgb(0x353858)
            dark = Self.rgb(0x1D2539)
            accent = Self.rgb(0xC8CDF1)
        case .productivity:
            light = Self.rgb(0x24453C)
            dark = Self.rgb(0x16312D)
            accent = Self.rgb(0xB2DBC5)
        case .health:
            light = Self.rgb(0x443451)
            dark = Self.rgb(0x2E253F)
            accent = Self.rgb(0xE5C7EC)
        case .utilities:
            light = Self.rgb(0x203F3C)
            dark = Self.rgb(0x172F33)
            accent = Self.rgb(0xAADECD)
        case .storage:
            light = Self.rgb(0x263B50)
            dark = Self.rgb(0x182937)
            accent = Self.rgb(0xC6E0F0)
        case .other:
            light = Self.rgb(0x343B43)
            dark = Self.rgb(0x202832)
            accent = Self.rgb(0xCBD7DD)
        }
    }

    func tint(for tone: SubscriptionPresentation.Tone) -> Color {
        switch tone {
        case .neutral: return accent
        case .muted: return Self.secondary
        case .information: return Self.informational
        case .warning: return Self.caution
        case .critical: return Self.critical
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }
}

private struct SubscriptionCardContours: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 0..<2 {
            let inset = CGFloat(index) * 11
            path.move(to: CGPoint(x: rect.width * 0.59 + inset, y: rect.maxY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX + 3, y: rect.height * 0.37 + inset),
                control: CGPoint(x: rect.width * 0.75 + inset, y: rect.height * 0.60 + inset)
            )
        }
        return path
    }
}
