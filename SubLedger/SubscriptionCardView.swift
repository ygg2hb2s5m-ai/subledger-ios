import SwiftUI

struct SubscriptionCardFace: View {
    let subscription: Subscription
    let presentation: SubscriptionPresentation

    @Environment(\.sizeCategory) private var sizeCategory
    @ScaledMetric(relativeTo: .title3) private var amountSize: CGFloat = 24

    private var theme: SubscriptionCardTheme { SubscriptionCardTheme(category: subscription.category) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 8) {
                    identity
                    price(alignment: .leading)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    identity
                        .frame(minWidth: 80, alignment: .leading)
                    Spacer(minLength: 0)
                    price(alignment: .trailing)
                        .layoutPriority(1)
                }
            }

            Rectangle()
                .fill(SubscriptionCardTheme.ink.opacity(0.16))
                .frame(height: 1)
                .accessibilityHidden(true)

            Text(subscription.planName ?? subscription.category.title)
                .font(.subheadline)
                .foregroundColor(SubscriptionCardTheme.secondary)
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundColor(SubscriptionCardTheme.ink)
        .background(cardSurface)
        .accessibilityElement(children: .combine)
    }

    private var identity: some View {
        HStack(spacing: 8) {
            Image(systemName: subscription.category.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(theme.accent)
                .frame(width: 33, height: 33)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.accent.opacity(0.13)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                primaryBadge
                if let summary = presentation.summary {
                    Text(summary)
                        .font(.caption2)
                        .foregroundColor(SubscriptionCardTheme.secondary)
                        .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                        .minimumScaleFactor(0.72)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var primaryBadge: some View {
        let tint = theme.tint(for: presentation.tone)
        return HStack(spacing: 4) {
            Image(systemName: presentation.symbol)
                .accessibilityHidden(true)
            Text(presentation.status)
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                .minimumScaleFactor(0.8)
        }
        .font(.caption2.weight(.semibold))
        .foregroundColor(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.14)))
    }

    private func price(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode))
                .font(.system(size: amountSize, weight: .semibold).monospacedDigit())
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                .minimumScaleFactor(0.54)
            Text("\(presentation.state.phase == .trial ? "试用后 · " : "")\(subscription.cycle.title) · \(subscription.currencyCode)")
                .font(.caption.weight(.medium))
                .foregroundColor(theme.accent)
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var cardSurface: some View {
        let outline = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return outline
            .fill(LinearGradient(gradient: Gradient(colors: [theme.light, theme.dark]), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                SubscriptionCardContours()
                    .stroke(theme.accent.opacity(0.10), lineWidth: 1)
                    .clipShape(outline)
            )
            .overlay(outline.strokeBorder(theme.accent.opacity(0.16), lineWidth: 1))
            .saturation(presentation.isHistorical ? 0.55 : 1)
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

    private func shortDate(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let suffix = "\(components.month ?? 0) 月 \(components.day ?? 0) 日"
        if let year = components.year, year != calendar.component(.year, from: today) {
            return "\(year) 年 \(suffix)"
        }
        return suffix
    }
}

struct SubscriptionCardDetail: View {
    let subscription: Subscription
    let presentation: SubscriptionPresentation
    let onEdit: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void
    var onPayments: (() -> Void)? = nil
    var onLifecycle: (() -> Void)? = nil

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("订阅详情")
                    .font(.headline)
                    .foregroundColor(LedgerPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                moreActions
            }

            lifecycleRows

            Divider().accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                if let paymentMethod = subscription.paymentMethod {
                    fact("支付方式", value: paymentMethod)
                }
                fact("到期提醒", value: reminderDescription)
                if !subscription.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fact("备注", value: subscription.notes)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                Button(action: onEdit) {
                    actionLabel("编辑订阅", symbol: "square.and.pencil")
                }
                .buttonStyle(PlainButtonStyle())

                if let onLifecycle = onLifecycle {
                    Button(action: onLifecycle) {
                        actionLabel("生命周期管理", symbol: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(PlainButtonStyle())
                }

                if let url = LedgerValidation.parseManagementURL(subscription.managementURL) {
                    Link(destination: url) {
                        actionLabel("管理订阅", symbol: "arrow.up.right.square")
                    }
                }

                if let onPayments = onPayments {
                    Button(action: onPayments) {
                        actionLabel("支付记录", symbol: "list.bullet.rectangle")
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(LedgerPalette.panel))
    }

    private var trackingDescription: String {
        let flags = [subscription.isArchived ? "已归档" : nil, presentation.state.trackingPaused ? "已暂停追踪" : nil]
            .compactMap { $0 }
        return flags.isEmpty ? "正常" : flags.joined(separator: " · ")
    }

    private var lifecycleRows: some View {
        let state = presentation.state
        let phase = state.phase == .expired ? state.primaryTitle : state.phase.title
        let entitlement = state.entitlement.title == state.verification.title
            ? state.entitlement.title
            : "\(state.entitlement.title) · \(state.verification.title)"

        return VStack(alignment: .leading, spacing: 10) {
            stateRow("订阅阶段", value: phase)
            stateRow("续费方式", value: state.renewalMode.title)
            stateRow("账单状态", value: state.billing?.state.title ?? "尚无确认")
            stateRow("服务权益", value: entitlement)
            stateRow("时间预警", value: state.warningTitle ?? "暂无预警")
            stateRow("账本追踪", value: trackingDescription)
            if let end = subscription.lifecycle?.endsOn {
                stateRow("权益截止", value: dateLabel(end))
            }
            if let retry = state.billing?.review?.retryOn {
                stateRow("预计重试", value: dateLabel(retry))
            }
            if let grace = state.billing?.review?.graceEndsOn ?? subscription.lifecycle?.graceEndsOn {
                stateRow("宽限期截止", value: dateLabel(grace))
            }
        }
    }

    private func dateLabel(_ date: Date) -> String {
        DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
    }

    private func stateRow(_ title: String, value: String) -> some View {
        let heading = Text(title).font(.subheadline).foregroundColor(LedgerPalette.muted)
        let content = Text(value).font(.subheadline.weight(.medium)).foregroundColor(LedgerPalette.ink)
            .fixedSize(horizontal: false, vertical: true)

        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 3) {
                    heading
                    content
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    heading
                    Spacer(minLength: 0)
                    content.multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var moreActions: some View {
        Menu {
            Button(action: onArchive) {
                Label(subscription.isArchived ? "恢复卡片" : "归档卡片", systemImage: subscription.isArchived ? "tray.and.arrow.up" : "archivebox")
            }
            if #available(iOS 15, *) {
                Button(role: .destructive, action: onDelete) { Label("删除订阅", systemImage: "trash") }
            } else {
                Button(action: onDelete) { Label("删除订阅", systemImage: "trash").foregroundColor(.red) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("更多订阅操作"))
    }

    private var reminderDescription: String {
        if presentation.state.trackingPaused { return "追踪暂停" }
        guard let lead = subscription.reminderDays else { return "已关闭" }
        let timing = lead == 0 ? "扣费当天" : "提前 \(lead) 天"
        return "\(timing) · 当地时间 09:00"
    }

    private func fact(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundColor(LedgerPalette.muted)
            Text(value)
                .font(.subheadline)
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func actionLabel(_ label: String, symbol: String) -> some View {
        Label(label, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.accent)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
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
        case .productivity, .health, .utilities:
            light = Self.rgb(0x264A47)
            dark = Self.rgb(0x172F33)
            accent = Self.rgb(0xAADECD)
        case .storage, .other:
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
