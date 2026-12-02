import SwiftUI

struct SubscriptionCardFace: View {
    let subscription: Subscription
    var nextCharge: Date? = nil
    var isOverdue = false

    @Environment(\.sizeCategory) private var sizeCategory
    @ScaledMetric(relativeTo: .title2) private var amountSize: CGFloat = 34

    private var theme: SubscriptionCardTheme { SubscriptionCardTheme(category: subscription.category) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header

            VStack(alignment: .leading, spacing: 4) {
                Text(subscription.currencyCode)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundColor(theme.accent)
                Text(LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode))
                    .font(.system(size: amountSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                    .minimumScaleFactor(0.56)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Rectangle()
                .fill(SubscriptionCardTheme.ink.opacity(0.14))
                .frame(height: 1)
                .accessibilityHidden(true)

            billingFacts
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundColor(SubscriptionCardTheme.ink)
        .background(cardSurface)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 8) {
                    identity
                    statusBadge
                }
            } else {
                HStack(spacing: 10) {
                    identity
                    Spacer(minLength: 0)
                    statusBadge
                }
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 9) {
            Image(systemName: subscription.category.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(theme.accent)
                .frame(width: 33, height: 33)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.accent.opacity(0.12)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                Text(subscription.category.title)
                    .font(.caption)
                    .foregroundColor(SubscriptionCardTheme.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var statusBadge: some View {
        let tint = theme.statusColor(subscription.status)
        return HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(subscription.status.title)
                .font(.caption.weight(.semibold))
        }
        .foregroundColor(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(0.13)))
        .fixedSize(horizontal: !sizeCategory.isAccessibilityCategory, vertical: true)
    }

    private var billingFacts: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 12) {
                    cadence
                    date
                }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    cadence
                    Spacer(minLength: 0)
                    date
                }
            }
        }
    }

    private var cadence: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("扣费周期")
                .font(.caption)
                .foregroundColor(SubscriptionCardTheme.secondary)
            Text(subscription.cycle.title)
                .font(.subheadline.weight(.medium))
        }
        .accessibilityElement(children: .combine)
    }

    private var date: some View {
        VStack(alignment: sizeCategory.isAccessibilityCategory ? .leading : .trailing, spacing: 4) {
            Text(isOverdue ? "已逾期" : nextCharge == nil ? "扣费日期" : "下次扣费")
                .font(.caption)
                .foregroundColor(isOverdue ? SubscriptionCardTheme.overdue : SubscriptionCardTheme.secondary)
            Text(nextCharge ?? subscription.renewalDate, style: .date)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .multilineTextAlignment(sizeCategory.isAccessibilityCategory ? .leading : .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var cardSurface: some View {
        let outline = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return outline
            .fill(LinearGradient(gradient: Gradient(colors: [theme.light, theme.dark]), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                SubscriptionCardContours()
                    .stroke(theme.accent.opacity(0.13), lineWidth: 1)
                    .clipShape(outline)
            )
            .overlay(outline.strokeBorder(theme.accent.opacity(0.18), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

struct SubscriptionCardDetail: View {
    let subscription: Subscription
    var nextCharge: Date? = nil
    var isOverdue = false
    let onEdit: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("订阅详情")
                .font(.headline)
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 12) {
                fact(isOverdue ? "逾期扣费日" : nextCharge == nil ? "扣费日期" : "下次扣费") {
                    Text(nextCharge ?? subscription.renewalDate, style: .date)
                        .foregroundColor(isOverdue ? LedgerPalette.warning : LedgerPalette.ink)
                }
                if let trialEnd = subscription.trialEndDate {
                    fact("试用结束") { Text(trialEnd, style: .date) }
                }
                fact("到期提醒") { Text(reminderDescription) }
                if !subscription.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fact("备注") { Text(subscription.notes) }
                }
                if let url = LedgerValidation.parseManagementURL(subscription.managementURL) {
                    Link(destination: url) {
                        actionLabel("打开管理页面", symbol: "arrow.up.right.square", tint: LedgerPalette.accent, detail: url.host)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Button(action: onEdit) {
                    actionLabel("编辑订阅", symbol: "square.and.pencil", tint: LedgerPalette.accent)
                        .padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 11).fill(LedgerPalette.accentFill))
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: onArchive) {
                    actionLabel(subscription.isArchived ? "恢复卡片" : "归档卡片", symbol: "archivebox", tint: LedgerPalette.ink)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(PlainButtonStyle())
                Text(subscription.isArchived
                    ? "此卡片位于归档。统计和提醒按订阅状态处理。"
                    : "归档会调整卡片的显示位置。统计和提醒按订阅状态处理。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
                    .padding(.horizontal, 10)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: onDelete) {
                    actionLabel("删除订阅", symbol: "trash", tint: LedgerPalette.warning)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(LedgerPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(LedgerPalette.divider, lineWidth: 1).allowsHitTesting(false))
    }

    private var reminderDescription: String {
        guard let lead = subscription.reminderDays else { return "已关闭" }
        let timing = lead == 0 ? "扣费当天" : "提前 \(lead) 天"
        return subscription.status == .active ? "\(timing) · 当地时间 09:00" : "\(timing) · 当前停用"
    }

    private func fact<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundColor(LedgerPalette.muted)
            value()
                .font(.subheadline)
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func actionLabel(_ label: String, symbol: String, tint: Color, detail: String? = nil) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.subheadline.weight(.semibold))
                if let detail = detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundColor(LedgerPalette.muted)
                        .lineLimit(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .foregroundColor(tint)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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

    func statusColor(_ status: SubscriptionStatus) -> Color {
        switch status {
        case .active: return Self.rgb(0xB0E5CC)
        case .paused: return Self.rgb(0xF5D49F)
        case .cancelled: return Self.secondary
        case .completed: return accent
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
        for index in 0..<5 {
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
