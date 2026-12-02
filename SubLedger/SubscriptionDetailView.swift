import SwiftUI

struct SubscriptionDetailView: View {
    let snapshot: LedgerSnapshot
    let subscription: Subscription
    let presentation: SubscriptionPresentation
    let onEdit: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void
    var onPayments: (() -> Void)? = nil
    var onLifecycle: (() -> Void)? = nil
    var onCopy: (() -> Void)? = nil
    var onTheme: (() -> Void)? = nil
    var onTracking: ((Bool) -> Void)? = nil

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        let report = SubscriptionDetailReport(
            snapshot: snapshot, subscription: subscription, phase: presentation.state.phase,
            asOf: presentation.today, calendar: presentation.calendar
        )

        return VStack(alignment: .leading, spacing: 16) {
            actions
            panel("订阅信息") {
                ForEach(information) { fact in
                    DetailFactRow(title: fact.title, value: fact.value)
                }
            }
            financePanel(report)
            paymentPanel(report.payments)
            timelinePanel(report.activities)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if sizeCategory.isAccessibilityCategory {
                    VStack(alignment: .leading, spacing: 8) { primaryActions }
                } else {
                    HStack(spacing: 8) { primaryActions }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            moreActions
        }
    }

    @ViewBuilder private var primaryActions: some View {
        Button(action: onEdit) {
            actionLabel("编辑订阅", symbol: "square.and.pencil", prominent: true)
        }
        .buttonStyle(PlainButtonStyle())
        .keyboardShortcut("e", modifiers: [.command])

        if let url = LedgerValidation.parseManagementURL(subscription.managementURL) {
            Link(destination: url) {
                actionLabel("管理订阅", symbol: "arrow.up.right.square", prominent: false)
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityHint(Text("打开服务商的网站"))
        }
    }

    private func actionLabel(_ title: String, symbol: String, prominent: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(prominent ? LedgerPalette.accent : LedgerPalette.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(prominent ? LedgerPalette.accentFill : LedgerPalette.panel))
            .contentShape(Rectangle())
    }

    private var moreActions: some View {
        Menu {
            if let onCopy = onCopy {
                Button(action: onCopy) { Label("复制为新订阅", systemImage: "doc.on.doc") }
            }
            if let onTheme = onTheme {
                Button(action: onTheme) { Label("修改卡片主题", systemImage: "paintbrush") }
            }
            if let onTracking = onTracking {
                Button {
                    onTracking(!presentation.state.trackingPaused)
                } label: {
                    Label(presentation.state.trackingPaused ? "恢复追踪提醒" : "暂停追踪提醒",
                          systemImage: presentation.state.trackingPaused ? "bell" : "bell.slash")
                }
            }
            Button(action: onArchive) {
                Label(subscription.isArchived ? "恢复卡片" : "归档卡片", systemImage: "archivebox")
            }
            if #available(iOS 15, macOS 12, *) {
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

    private var information: [SubscriptionDetailFact] {
        let state = presentation.state
        let phase = state.phase == .expired ? state.primaryTitle : state.phase.title
        let rights = state.entitlement.title == state.verification.title
            ? state.entitlement.title
            : "\(state.entitlement.title) · \(state.verification.title)"
        var facts = [SubscriptionDetailFact("订阅阶段", phase)]
        if let plan = subscription.planName { facts.append(.init("订阅套餐", plan)) }
        facts += [.init("计费周期", subscription.cycle.title),
                  .init("续费方式", state.renewalMode.title),
                  .init("服务权益", rights)]

        if let date = state.nextChargeDate, date >= presentation.calendar.startOfDay(for: presentation.today) {
            facts.append(.init("下次预计扣费日", detailDate(date)))
        }
        if let expiry = subscription.lifecycle?.endsOn {
            facts.append(.init("权益结束", entitlementEnd(expiry)))
        } else if state.renewalMode == .disabled {
            facts.append(.init("权益结束", "尚未记录"))
        }
        if let trialEnd = subscription.trialEndDate, state.phase == .trial {
            facts.append(.init("试用截止", detailDate(trialEnd)))
        }
        if let billing = state.billing {
            facts.append(.init("账单状态", billing.state.title))
            if let retry = billing.review?.retryOn { facts.append(.init("预计重试", detailDate(retry))) }
        }
        if let grace = state.billing?.review?.graceEndsOn ?? subscription.lifecycle?.graceEndsOn {
            facts.append(.init("宽限期截止", detailDate(grace)))
        }
        if let warning = state.warningTitle { facts.append(.init("时间预警", warning)) }
        if let method = subscription.paymentMethod { facts.append(.init("支付方式", method)) }
        facts += [.init("账本追踪", trackingDescription), .init("到期提醒", reminderDescription)]
        if !subscription.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            facts.append(.init("备注", subscription.notes))
        }
        return facts
    }

    private var reminderDescription: String {
        if presentation.state.trackingPaused { return "已暂停提醒" }
        guard let lead = subscription.reminderDays else { return "未开启" }
        return lead == 0 ? "到期当天 · 当地时间 09:00" : "提前 \(lead) 天 · 当地时间 09:00"
    }

    private var trackingDescription: String {
        let archived = subscription.isArchived
        let paused = presentation.state.trackingPaused
        if archived && paused { return "已归档 · 暂停提醒" }
        if archived { return "已归档" }
        return paused ? "暂停提醒" : "正常"
    }

    private func entitlementEnd(_ date: Date) -> String {
        let value = detailDate(date)
        let calendar = presentation.calendar
        let from = calendar.startOfDay(for: presentation.today)
        guard let days = calendar.dateComponents([.day], from: from, to: date).day, days >= 0 else { return value }
        let prefix = presentation.state.verification == .userConfirmed ? "" : "预计"
        return days == 0 ? "\(value) · \(prefix)今天结束" : "\(value) · \(prefix)剩余 \(days) 天"
    }

    private func financePanel(_ report: SubscriptionDetailReport) -> some View {
        let currency = subscription.currencyCode
        return panel("费用分析") {
            if presentation.state.phase == .trial {
                trialCosts(report)
                Divider().accessibilityHidden(true)
            }
            DetailFactRow(title: "月均订阅成本", value: subscription.cycle == .once ? "不适用" : detailMoney(report.normalizedMonthly, currency: currency))
            DetailFactRow(title: "未来 12 个月预计扣费", value: detailMoney(report.forecastYear, currency: currency))

            if report.actual.isEmpty {
                DetailFactRow(title: "历史已确认净支出", value: "暂无记录")
            } else {
                ForEach(report.actual.keys.sorted(), id: \.self) { code in
                    if let amounts = report.actual[code] {
                        DetailFactRow(title: "历史已确认净支出 · \(code)", value: detailMoney(amounts.net, currency: code))
                    }
                }
            }
        }
    }

    @ViewBuilder private func trialCosts(_ report: SubscriptionDetailReport) -> some View {
        if let actual = report.trialActual {
            if actual.isEmpty {
                DetailFactRow(title: "试用期间已记录净额", value: "暂无付款或退款记录")
            } else {
                ForEach(actual.keys.sorted(), id: \.self) { code in
                    if let amounts = actual[code] {
                        DetailFactRow(title: "试用期间已记录净额 · \(code)", value: detailMoney(amounts.net, currency: code))
                    }
                }
            }
        } else {
            DetailFactRow(title: "试用期间已记录净额", value: "未登记试用开始日期")
        }
        if let charge = report.afterTrial {
            DetailFactRow(title: "试用后预计首笔扣费", value: detailMoney(charge.subscription.amount, currency: charge.subscription.currencyCode))
            DetailFactRow(title: "预计扣费日", value: detailDate(charge.date))
        } else {
            DetailFactRow(title: "试用后预计首笔扣费", value: "暂无计划")
        }
    }

    private func paymentPanel(_ payments: [LedgerPayment]) -> some View {
        panel("支付历史", actionTitle: "查看全部", action: onPayments) {
            if payments.isEmpty {
                emptyMessage("暂无支付或退款记录")
            } else {
                ForEach(payments.prefix(3)) { payment in
                    let title = "\(payment.kind.title) · \(detailDate(payment.date))"
                    let amount = "\(payment.currencyCode) \(detailMoney(payment.amount, currency: payment.currencyCode))"
                    DetailFactRow(title: title, value: amount)
                }
            }
        }
    }

    private func timelinePanel(_ activities: [SubscriptionDetailActivity]) -> some View {
        panel("生命周期记录", actionTitle: "查看与管理", action: onLifecycle) {
            if activities.isEmpty {
                emptyMessage("暂无生命周期记录")
            } else {
                ForEach(activities.prefix(4)) { activity in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activity.event.kind.title)
                            .font(.subheadline.weight(.semibold))
                        if let date = activity.recordedOn {
                            Text("\(detailDate(date)) · \(activity.event.source.title)")
                                .font(.caption)
                                .foregroundColor(LedgerPalette.muted)
                        }
                        if let effective = activity.event.effectiveOn {
                            Text("生效日 · \(detailDate(effective))")
                                .font(.caption)
                                .foregroundColor(LedgerPalette.muted)
                        }
                        if let note = activity.event.note, !note.isEmpty {
                            Text(note)
                                .font(.footnote)
                                .foregroundColor(LedgerPalette.muted)
                                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func panel<Content: View>(
        _ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let heading = Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 12) {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 2) {
                    heading
                    if let action = action, let actionTitle = actionTitle { sectionLink(actionTitle, action: action) }
                }
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    if let action = action, let actionTitle = actionTitle { sectionLink(actionTitle, action: action) }
                }
            }
            content()
        }
        .foregroundColor(LedgerPalette.ink)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(LedgerPalette.panel))
    }

    private func sectionLink(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func emptyMessage(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundColor(LedgerPalette.muted)
    }
}

struct SubscriptionDetailCompactHeader: View {
    let subscription: Subscription
    var isTrialing = false

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        let identity = Label(subscription.name, systemImage: subscription.category.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.ink)
            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
        let currency = subscription.currencyCode
        let amount = Text("\(isTrialing ? "试用后 · " : "")\(detailMoney(subscription.amount, currency: currency))")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundColor(LedgerPalette.muted)

        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 3) {
                    identity
                    amount
                }
            } else {
                HStack(spacing: 8) {
                    identity
                    Spacer(minLength: 0)
                    amount
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SubscriptionDetailFact: Identifiable {
    let title: String
    let value: String
    var id: String { title }

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }
}

private struct DetailFactRow: View {
    let title: String
    let value: String

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        let heading = Text(title).foregroundColor(LedgerPalette.muted)
        let content = Text(value).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    content
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    heading.fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    content.multilineTextAlignment(.trailing)
                }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct SubscriptionDetailActivity: Identifiable {
    var id: UUID { event.id }
    let event: LedgerLifecycleEvent
    let recordedOn: Date?
}

private struct SubscriptionDetailReport {
    let normalizedMonthly: Decimal
    let forecastYear: Decimal
    let actual: [String: LedgerActualAmounts]
    let trialActual: [String: LedgerActualAmounts]?
    let afterTrial: UpcomingRenewal?
    let payments: [LedgerPayment]
    let activities: [SubscriptionDetailActivity]

    init(snapshot: LedgerSnapshot, subscription: Subscription, phase: SubscriptionLifecycleState.Phase, asOf: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: asOf)
        let matchingPayments = snapshot.payments.filter { $0.subscriptionID == subscription.id && $0.date <= today }
        let scoped = LedgerSnapshot(
            subscriptions: [subscription], payments: matchingPayments,
            billingReviews: snapshot.billingReviews.filter { $0.subscriptionID == subscription.id }
        )

        payments = matchingPayments.sorted { lhs, rhs in
            if lhs.dateText != rhs.dateText { return lhs.dateText > rhs.dateText }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        normalizedMonthly = LedgerAnalytics.totals(scoped, on: today, calendar: calendar).first?.monthly ?? 0
        if let nextYear = calendar.date(byAdding: .month, value: 12, to: today) {
            let last = calendar.startOfDay(for: nextYear).addingTimeInterval(-1)
            let charges = LedgerAnalytics.renewals(scoped, from: today, through: last, calendar: calendar)
            forecastYear = LedgerAnalytics.expenses(for: charges)[subscription.currencyCode, default: 0]
        } else {
            forecastYear = 0
        }
        if let earliest = matchingPayments.map(\.date).min() {
            actual = LedgerAnalytics.actualExpenses(scoped, from: earliest, through: today, calendar: calendar)
        } else {
            actual = [:]
        }

        if phase == .trial, let end = subscription.trialEndDate {
            if let start = subscription.lifecycle?.trialStartsOn ?? subscription.startsOn {
                trialActual = LedgerAnalytics.actualExpenses(scoped, from: start, through: min(end, today), calendar: calendar)
            } else {
                trialActual = nil
            }
            let after = calendar.startOfDay(for: end)
            afterTrial = LedgerAnalytics.upcoming(scoped, on: after, calendar: calendar).first { $0.date >= after }
        } else {
            trialActual = nil
            afterTrial = nil
        }

        let formatter = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        activities = snapshot.lifecycleEvents.filter { $0.subscriptionID == subscription.id }.map { event in
            let date = formatter.date(from: event.recordedAt) ?? fractional.date(from: event.recordedAt)
            return SubscriptionDetailActivity(event: event, recordedOn: date)
        }.sorted { lhs, rhs in
            let left = lhs.recordedOn ?? .distantPast
            let right = rhs.recordedOn ?? .distantPast
            if left != right { return left > right }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

private func detailDate(_ date: Date) -> String {
    DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)
}

private func detailMoney(_ amount: Decimal, currency: String) -> String {
    LedgerFormatting.amount(amount, currencyCode: currency)
}
