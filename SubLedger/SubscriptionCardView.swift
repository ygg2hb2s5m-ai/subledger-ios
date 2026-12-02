import SwiftUI

struct SubscriptionCardFace: View {
    let subscription: Subscription
    var nextCharge: Date? = nil
    var isOverdue = false
    var referenceDate = Date()

    @Environment(\.sizeCategory) private var sizeCategory
    @ScaledMetric(relativeTo: .title3) private var amountSize: CGFloat = 24

    private var theme: SubscriptionCardTheme { SubscriptionCardTheme(category: subscription.category) }
    private var presentation: SubscriptionPresentation {
        SubscriptionPresentation(subscription: subscription, nextCharge: nextCharge, isOverdue: isOverdue, today: referenceDate)
    }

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

            VStack(alignment: .leading, spacing: 3) {
                if presentation.status != presentation.summary {
                    Text(presentation.status)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(presentation.needsAttention ? SubscriptionCardTheme.overdue : theme.accent)
                }
                Text(subscription.planName ?? subscription.category.title)
                    .font(.caption)
                    .foregroundColor(SubscriptionCardTheme.secondary)
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
            }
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

            VStack(alignment: .leading, spacing: 3) {
                Text(subscription.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                Text(presentation.summary)
                    .font(.caption)
                    .foregroundColor(presentation.needsAttention ? SubscriptionCardTheme.overdue : SubscriptionCardTheme.secondary)
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                    .minimumScaleFactor(0.72)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func price(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode))
                .font(.system(size: amountSize, weight: .semibold).monospacedDigit())
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                .minimumScaleFactor(0.54)
            Text("\(subscription.cycle.title) · \(subscription.currencyCode)")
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
            .accessibilityHidden(true)
    }
}

struct SubscriptionPresentation {
    let subscription: Subscription
    let nextCharge: Date?
    let isOverdue: Bool
    let today: Date
    var calendar = LedgerCalendar.current

    private var currentDay: Date { calendar.startOfDay(for: today) }

    private var futureStart: Date? {
        guard let start = subscription.startsOn, start > currentDay else { return nil }
        return start
    }

    private var activeTrialEnd: Date? {
        guard let end = subscription.trialEndDate, end >= currentDay else { return nil }
        return end
    }

    var status: String {
        guard subscription.status == .active else { return subscription.status.title }
        if futureStart != nil { return "待生效" }
        if activeTrialEnd != nil { return "免费试用" }
        if subscription.autoRenew == false && subscription.cycle != .once { return "自动续费已关闭" }
        if isOverdue { return "计划扣费已逾期" }
        if needsAttention { return subscription.cycle == .once ? "即将扣费" : "即将续费" }
        return subscription.status.title
    }

    var needsAttention: Bool {
        if isOverdue { return true }
        guard subscription.status == .active, futureStart == nil,
              let next = activeTrialEnd ?? nextCharge else { return false }
        let days = calendar.dateComponents([.day], from: currentDay, to: next).day ?? 0
        return days >= 0 && days <= (subscription.reminderDays ?? 0)
    }

    var summary: String {
        guard subscription.status == .active else { return status }
        if let start = futureStart { return "\(shortDate(start)) 生效" }
        if let trial = activeTrialEnd { return eventSummary(trial, title: "试用结束") }
        if isOverdue, let nextCharge = nextCharge { return "逾期 · \(shortDate(nextCharge))" }
        if let nextCharge = nextCharge { return eventSummary(nextCharge, title: "扣费") }
        return subscription.autoRenew == false ? "自动续费已关闭" : "暂无计划扣费"
    }

    private func eventSummary(_ date: Date, title: String) -> String {
        let days = calendar.dateComponents([.day], from: currentDay, to: date).day ?? 0
        switch days {
        case 0: return "今天\(title)"
        case 1: return "明天\(title)"
        default:
            if title == "试用结束" { return "\(shortDate(date)) 试用结束" }
            return "\(shortDate(date)) · \(days) 天后"
        }
    }

    private func shortDate(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let suffix = "\(components.month ?? 0) 月 \(components.day ?? 0) 日"
        if let year = components.year, year != calendar.component(.year, from: currentDay) {
            return "\(year) 年 \(suffix)"
        }
        return suffix
    }
}

struct SubscriptionCardDetail: View {
    let subscription: Subscription
    let onEdit: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void
    var onPayments: (() -> Void)? = nil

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

            VStack(alignment: .leading, spacing: 12) {
                if let paymentMethod = subscription.paymentMethod {
                    fact("支付方式", value: paymentMethod)
                }
                fact("到期提醒", value: reminderDescription)
                if !subscription.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fact("备注", value: subscription.notes)
                }
                if subscription.isArchived {
                    Text("已归档，统计和提醒仍按订阅状态处理。")
                        .font(.footnote)
                        .foregroundColor(LedgerPalette.muted)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                Button(action: onEdit) {
                    actionLabel("编辑订阅", symbol: "square.and.pencil")
                }
                .buttonStyle(PlainButtonStyle())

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
        guard let lead = subscription.reminderDays else { return "已关闭" }
        let timing = lead == 0 ? "扣费当天" : "提前 \(lead) 天"
        return subscription.status == .active ? "\(timing) · 当地时间 09:00" : "\(timing) · 当前停用"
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
    static let overdue = rgb(0xFFC5AD)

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
