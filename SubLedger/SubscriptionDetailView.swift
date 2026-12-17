import SwiftUI

struct SubscriptionDetailView: View {
    let snapshot: LedgerSnapshot
    let subscription: Subscription
    let presentation: SubscriptionPresentation
    let onEdit: () -> Void
    let onCalendar: (Date) -> Void
    let onRecordCharge: (CalendarPaymentDraft) -> Void
    var onPayments: (() -> Void)? = nil
    var onLifecycle: (() -> Void)? = nil
    var canReceiveReminders: Bool? = nil
    var notificationPlan: RenewalNotifications.PlanStatus? = nil
    var reveal: CGFloat = 1
    var coverTint = Color.clear

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let target = DetailCalendarTarget(subscription: subscription, presentation: presentation, in: snapshot)
        let report = SubscriptionDetailReport(
            snapshot: snapshot, subscription: subscription, phase: presentation.state.phase,
            asOf: presentation.today, calendar: presentation.calendar
        )

        return VStack(alignment: .leading, spacing: 16) {
            actions
                .modifier(DetailArrival(progress: reveal, start: 0.04))
            panel(LedgerLocalization.text("扣费与提醒"), symbol: "calendar", accessory: {
                if let draft = target?.draft { recordPaymentButton(draft) }
            }) {
                if let target = target { calendarLink(target) }
                if let warning = presentation.state.warningTitle {
                    Label(warning, systemImage: presentation.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.warning)
                        .accessibilityLabel(Text("时间预警"))
                        .accessibilityValue(Text(warning))
                }
                ForEach(billing(excluding: target?.date)) { fact in
                    DetailFactRow(title: fact.title, value: fact.value)
                }
            }
            .modifier(DetailArrival(progress: reveal, start: 0.14))
            FamilyDetailButton(subscription: subscription)
                .modifier(DetailArrival(progress: reveal, start: 0.28))
            Group {
                if let changes = subscription.priceChanges, !changes.isEmpty {
                    pricePanel(changes)
                }
                panel(LedgerLocalization.text("订阅信息"), symbol: "rectangle.stack") {
                    ForEach(information) { fact in
                        DetailFactRow(title: fact.title, value: fact.value)
                    }
                    if !subscription.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("备注").font(.subheadline).foregroundColor(LedgerPalette.muted)
                            Text(subscription.notes).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                financePanel(report)
                paymentPanel(report.payments)
                timelinePanel(report.activities)
            }
            .modifier(DetailArrival(progress: reveal, start: 0.34))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var actions: some View {
        if sizeCategory.isAccessibilityCategory {
            VStack(spacing: 10) { primaryActions }
        } else if #available(iOS 16, *) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { primaryActions }
                VStack(spacing: 10) { primaryActions }
            }
        } else {
            HStack(spacing: 10) { primaryActions }
        }
    }

    @ViewBuilder private var primaryActions: some View {
        Button(action: onEdit) {
            actionLabel("编辑订阅", symbol: "square.and.pencil", prominent: true)
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .keyboardShortcut("e", modifiers: [.command])

        if let url = LedgerValidation.parseManagementURL(subscription.managementURL) {
            Link(destination: url) {
                actionLabel("管理订阅", symbol: "arrow.up.right.square", prominent: false)
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityHint(Text("打开服务商的网站"))
        } else if let onPayments = onPayments {
            Button(action: onPayments) {
                actionLabel("支付历史", symbol: "clock", prominent: false)
            }
            .buttonStyle(LedgerCapsulePressStyle())
        }
    }

    @ViewBuilder private func actionLabel(_ title: LocalizedStringKey, symbol: String, prominent: Bool) -> some View {
        let label = Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(prominent ? LedgerPalette.heroForeground : LedgerPalette.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        if prominent {
            label.background(Capsule().fill(LedgerPalette.heroBackground))
        } else {
            label.ledgerCapsuleSurface(interactive: true)
        }
    }

    private var information: [SubscriptionDetailFact] {
        let state = presentation.state
        let phase = state.phase == .expired ? state.primaryTitle : state.phase.title
        let rights = state.entitlement.title == state.verification.title
            ? state.entitlement.title
            : "\(state.entitlement.title) · \(state.verification.title)"
        var facts = [SubscriptionDetailFact("订阅阶段", phase)]
        if let plan = subscription.planName { facts.append(.init("订阅套餐", plan)) }
        facts += [.init("计费周期", subscription.billingCycleTitle), .init("服务权益", rights)]
        if let expiry = subscription.lifecycle?.endsOn {
            facts.append(.init("权益结束", entitlementEnd(expiry)))
        } else if state.renewalMode == .disabled {
            facts.append(.init("权益结束", LedgerLocalization.text("尚未记录")))
        }
        facts.append(.init("账本追踪", trackingDescription))
        return facts
    }

    private func recordPaymentButton(_ draft: CalendarPaymentDraft) -> some View {
        let amount = LedgerFormatting.amount(draft.amount, currencyCode: draft.currencyCode)
        return Button {
            guard draft.date <= LedgerCalendar.current.startOfDay(for: Date()) else { return }
            onRecordCharge(draft)
        } label: {
            Label("记录支付", systemImage: "plus.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.heroForeground)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(LedgerPalette.heroBackground))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityIdentifier("detail-record-payment")
        .accessibilityValue(Text("\(subscription.name) · \(detailDate(draft.date)) · \(draft.currencyCode) \(amount)"))
        .accessibilityHint(Text("按已确认的账单填写实际金额和日期。"))
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--verify-smoke")
                               && LedgerSimulatorSmoke.arguments.contains("--detail-payment-smoke")) {
            guard draft.currencyCode == "USD", draft.amount == Decimal(699) / 100,
                  LedgerCalendar.current.isDate(draft.date, inSameDayAs: presentation.today) else { return }
            LedgerSimulatorSmoke.mark("detail-payment", subscriptionID: subscription.id)
        }
        #endif
    }

    private func calendarLink(_ target: DetailCalendarTarget) -> some View {
        let date = detailDate(target.date)
        return Button { onCalendar(target.date) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(target.title)
                        .font(.subheadline.weight(.semibold))
                    if let amount = target.amount {
                        Text(verbatim: amount)
                            .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                            .modifier(DetailArrival(progress: reveal, start: 0.21))
                    }
                    Text(LedgerLocalization.text("查看日历") + " · " + date)
                        .font(.footnote)
                        .foregroundColor(LedgerPalette.accent)
                        .modifier(DetailArrival(progress: reveal, start: 0.31))
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(gradient: Gradient(colors: [coverTint.opacity(0.14), LedgerPalette.accentFill]),
                                     startPoint: .leading, endPoint: .trailing)))
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityIdentifier("detail-calendar")
    }

    private func billing(excluding linkedDate: Date?) -> [SubscriptionDetailFact] {
        let state = presentation.state
        var facts: [SubscriptionDetailFact] = []
        if let reviewed = presentation.reviewedBillDate, reviewed != linkedDate {
            facts.append(.init("账单日期", detailDate(reviewed)))
        }
        if let date = state.nextChargeDate, date != presentation.reviewedBillDate, date != linkedDate {
            let overdue = date < presentation.calendar.startOfDay(for: presentation.today)
            facts.append(.init(overdue ? "已逾期扣费" : "下次预计扣费日", detailDate(date)))
        }
        if let trialEnd = subscription.trialEndDate, state.phase == .trial, trialEnd != linkedDate {
            facts.append(.init("试用截止", detailDate(trialEnd)))
        }
        if let billing = state.billing {
            if billing.state.title != state.warningTitle {
                // A new charge can be coming up even though the last one was paid.
                let value = billing.dueDate == linkedDate || billing.dueDate == presentation.reviewedBillDate || billing.dueDate == state.nextChargeDate
                    ? billing.state.title : detailDate(billing.dueDate) + " · " + billing.state.title
                facts.append(.init("账单状态", value))
            }
            if let retry = state.retryDate { facts.append(.init("预计重试", detailDate(retry))) }
        }
        if let grace = state.graceEndDate {
            facts.append(.init("宽限期截止", detailDate(grace)))
        }
        facts.append(.init("续费方式", state.renewalMode.title))
        if let method = subscription.paymentMethod { facts.append(.init("支付方式", method)) }
        facts.append(reminderFact)
        return facts
    }

    private var reminderFact: SubscriptionDetailFact {
        func status(_ key: String) -> SubscriptionDetailFact { .init("到期提醒", LedgerLocalization.text(key)) }
        if presentation.state.trackingPaused { return status("已暂停提醒") }
        guard subscription.reminderDays != nil, subscription.status != .cancelled,
              subscription.status != .completed else { return status("未开启") }
        if canReceiveReminders == false {
            return .init("到期提醒", LedgerLocalization.text("系统通知") + " · " + LedgerLocalization.text("未授权"))
        }
        guard canReceiveReminders == true, let plan = notificationPlan else { return status("正在检查") }
        if plan.failedSubscriptions.contains(subscription.id) {
            return status("通知未能安排，请检查系统通知设置后重试。")
        }
        guard let next = plan.nextBySubscription[subscription.id] else { return status("暂无已安排的提醒") }
        return .init("下次提醒", LedgerLocalization.date(next, dateStyle: .medium, timeStyle: .short))
    }

    private var trackingDescription: String {
        let archived = subscription.isArchived
        let paused = presentation.state.trackingPaused
        if archived && paused { return LedgerLocalization.text("已归档 · 暂停提醒") }
        if archived { return LedgerLocalization.text("已归档") }
        return paused ? LedgerLocalization.text("暂停提醒") : LedgerLocalization.text("正常")
    }

    private func entitlementEnd(_ date: Date) -> String {
        let value = detailDate(date)
        let calendar = presentation.calendar
        guard let days = LedgerCalendar.civilDays(from: presentation.today, to: date, calendar: calendar),
              days >= 0 else { return value }
        if presentation.state.verification == .userConfirmed {
            return days == 0 ? LedgerLocalization.format("%@ · 今天结束", value)
                : LedgerLocalization.format("%@ · 剩余 %lld 天", value, days)
        }
        return days == 0 ? LedgerLocalization.format("%@ · 预计今天结束", value)
            : LedgerLocalization.format("%@ · 预计剩余 %lld 天", value, days)
    }

    private func pricePanel(_ changes: [LedgerPriceChange]) -> some View {
        let currency = subscription.currencyCode
        let index = subscription.currentPriceIndex(on: presentation.today, calendar: presentation.calendar)
        let current = index.map { changes[$0] }
        let upcoming = changes.dropFirst(index.map { $0 + 1 } ?? 0)
        return panel(LedgerLocalization.text("调价计划"), symbol: "tag",
                     actionTitle: LedgerLocalization.text("编辑订阅"), action: onEdit) {
            DetailFactRow(title: LedgerLocalization.text("当前价格"),
                          value: detailMoney(current?.amount ?? subscription.amount, currency: currency),
                          subtitle: current.map(priceDate))
            if let next = upcoming.first {
                DetailFactRow(title: LedgerLocalization.text("下次调价"),
                              value: detailMoney(next.amount, currency: currency), subtitle: priceDate(next))
                    .foregroundColor(LedgerPalette.accent)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LedgerPalette.accentFill))
            }
            if upcoming.count > 1 {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(upcoming.dropFirst()) { change in
                            DetailFactRow(title: priceDate(change), value: detailMoney(change.amount, currency: currency))
                        }
                    }
                } label: {
                    Text(LedgerLocalization.format("显示更多 · 还有 %lld 项", upcoming.count - 1))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .frame(minHeight: 44)
                }
            }
        }
        .id("detail-price-\(subscription.id)")
    }

    private func priceDate(_ change: LedgerPriceChange) -> String {
        let day = change.effectiveOn
        let date = day.date(in: presentation.calendar).map(detailDate) ?? day.isoString
        return LedgerLocalization.format("从 %@ 起", date)
    }

    private func financePanel(_ report: SubscriptionDetailReport) -> some View {
        let currency = subscription.currencyCode
        return panel(LedgerLocalization.text("费用分析"), symbol: "chart.bar") {
            if presentation.state.phase == .trial {
                trialCosts(report)
                Divider().accessibilityHidden(true)
            }
            DetailFactRow(title: LedgerLocalization.text("月均订阅成本"), value: subscription.cycle == .once ? LedgerLocalization.text("不适用") : detailMoney(report.normalizedMonthly, currency: currency))
            DetailFactRow(title: LedgerLocalization.text("未来 12 个月预计扣费"), value: detailMoney(report.forecastYear, currency: currency))

            if report.actual.isEmpty {
                DetailFactRow(title: LedgerLocalization.text("历史已确认净支出"), value: LedgerLocalization.text("暂无记录"))
            } else {
                ForEach(report.actual.keys.sorted(), id: \.self) { code in
                    if let amounts = report.actual[code] {
                        DetailFactRow(title: LedgerLocalization.format("历史已确认净支出 · %@", code), value: detailMoney(amounts.net, currency: code))
                    }
                }
            }
        }
    }

    @ViewBuilder private func trialCosts(_ report: SubscriptionDetailReport) -> some View {
        if let actual = report.trialActual {
            if actual.isEmpty {
                DetailFactRow(title: LedgerLocalization.text("试用期间已记录净额"), value: LedgerLocalization.text("暂无付款或退款记录"))
            } else {
                ForEach(actual.keys.sorted(), id: \.self) { code in
                    if let amounts = actual[code] {
                        DetailFactRow(title: LedgerLocalization.format("试用期间已记录净额 · %@", code), value: detailMoney(amounts.net, currency: code))
                    }
                }
            }
        } else {
            DetailFactRow(title: LedgerLocalization.text("试用期间已记录净额"), value: LedgerLocalization.text("未登记试用开始日期"))
        }
        if presentation.state.nextChargeDate == nil {
            DetailFactRow(title: LedgerLocalization.text("试用后下笔待付"), value: LedgerLocalization.text("暂无计划"))
        } else if presentation.state.trialBalancePreview == nil {
            DetailFactRow(title: LedgerLocalization.text("付费套餐参考价"),
                          value: detailMoney(presentation.referencePrice(for: subscription), currency: subscription.currencyCode))
        }
    }

    private func paymentPanel(_ payments: [LedgerPayment]) -> some View {
        panel(LedgerLocalization.text("支付历史"), symbol: "clock", actionTitle: LedgerLocalization.text("查看全部"), action: onPayments) {
            if payments.isEmpty {
                emptyMessage(LedgerLocalization.text("暂无支付或退款记录"))
            } else {
                ForEach(payments.prefix(3)) { payment in
                    let title = "\(payment.kind.title) · \(detailDate(payment.date))"
                    let amount = detailMoney(payment.amount, currency: payment.currencyCode)
                    DetailFactRow(title: title, value: amount)
                }
            }
        }
    }

    private func timelinePanel(_ activities: [SubscriptionDetailActivity]) -> some View {
        panel(LedgerLocalization.text("生命周期记录"), symbol: "list.bullet", actionTitle: LedgerLocalization.text("查看与管理"), action: onLifecycle) {
            if activities.isEmpty {
                emptyMessage(LedgerLocalization.text("暂无生命周期记录"))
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
                            Text(LedgerLocalization.format("生效日 · %@", detailDate(effective)))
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
        _ title: String, symbol: String, actionTitle: String? = nil, action: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        panel(title, symbol: symbol, accessory: {
            if let action = action, let actionTitle = actionTitle { sectionLink(actionTitle, action: action) }
        }, content: content)
    }

    private func panel<Accessory: View, Content: View>(
        _ title: String, symbol: String, @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let heading = HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundColor(LedgerPalette.accent)
                .accessibilityHidden(true)
            Text(title)
        }
        .font(.headline)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 12) {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 2) {
                    heading
                    accessory()
                }
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    accessory()
                }
            }
            content()
        }
        .foregroundColor(LedgerPalette.ink)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LedgerPalette.panel))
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

/// A single animatable timeline drives the details. Reversing it reverses
/// every section in place, without delayed callbacks from the previous card.
private struct DetailArrival: AnimatableModifier {
    var progress: CGFloat
    let start: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let fraction = max(0, min(1, (progress - start) / (1 - start)))
        let reveal = fraction * fraction * (3 - 2 * fraction)
        return content.opacity(Double(reveal))
            .offset(y: 12 * (1 - reveal))
    }
}

struct SubscriptionDetailMenu: View {
    let subscription: Subscription
    let trackingPaused: Bool
    let onArchive: () -> Void
    let onDelete: () -> Void
    let onCopy: (() -> Void)?
    let onTheme: (() -> Void)?
    let onTracking: ((Bool) -> Void)?

    var body: some View {
        Menu {
            if let onCopy = onCopy {
                Button(action: onCopy) { Label("复制为新订阅", systemImage: "doc.on.doc") }
            }
            if let onTheme = onTheme {
                Button(action: onTheme) { Label("修改卡片主题", systemImage: "paintbrush") }
            }
            if let onTracking = onTracking {
                Button {
                    onTracking(!trackingPaused)
                } label: {
                    Label(trackingPaused ? LedgerLocalization.text("恢复追踪提醒") : LedgerLocalization.text("暂停追踪提醒"),
                          systemImage: trackingPaused ? "bell" : "bell.slash")
                }
            }
            Button(action: onArchive) {
                Label(subscription.isArchived ? LedgerLocalization.text("恢复卡片") : LedgerLocalization.text("归档卡片"), systemImage: "archivebox")
            }
            if #available(iOS 15, *) {
                Button(role: .destructive, action: onDelete) { Label("删除订阅", systemImage: "trash") }
            } else {
                Button(action: onDelete) { Label("删除订阅", systemImage: "trash").foregroundColor(.red) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 44, height: 44)
                .ledgerCapsuleSurface(interactive: true)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("更多订阅操作"))
    }
}

struct SubscriptionDetailCompactHeader: View {
    let subscription: Subscription
    let price: String

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        let identity = Label(subscription.name, systemImage: subscription.category.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.ink)
            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
        let amount = Text(price)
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

private struct DetailCalendarTarget {
    let date: Date
    let title: String
    let amount: String?
    let draft: CalendarPaymentDraft?

    init?(subscription: Subscription, presentation: SubscriptionPresentation, in snapshot: LedgerSnapshot) {
        guard !presentation.isHistorical else { return nil }
        let state = presentation.state
        let calendar = presentation.calendar
        let trialEnd = subscription.trialEnding(in: calendar)
        let due = state.phase == .trial ? state.trialBalancePreview?.date
            : presentation.reviewedBillDate ?? state.nextChargeDate

        // A historical review can survive a change of billing cycle. Link
        // only to a day that still contains this subscription in Calendar.
        if let day = due, subscription.nextRenewal(on: day, calendar: calendar) == day {
            let bill = LedgerAnalytics.billingSummary(for: subscription, dueOn: day, in: snapshot,
                                                        on: presentation.today, calendar: calendar)
            // Both buttons refer to the same occurrence. A trial ending today
            // can still show a calendar preview without suggesting a payment.
            let proposal = state.phase == .active
                ? CalendarPaymentDraft(subscription: subscription, billing: bill, in: snapshot, on: presentation.today,
                                       useToday: true)
                : nil
            if let balance = proposal?.amount ?? CalendarPaymentDraft.unambiguousBalance(
                for: subscription, billing: bill, in: snapshot, on: presentation.today
            ) {
                let caption: String
                if state.phase == .trial { caption = LedgerLocalization.text("试用后下笔待付") }
                else if bill.state == .partiallyPaid { caption = LedgerLocalization.text("尚待支付") }
                else if bill.state == .unconfirmed { caption = LedgerLocalization.text("账单待核对") }
                else { caption = LedgerLocalization.text("下次计划扣费") }
                date = day
                title = caption
                amount = detailMoney(balance, currency: bill.currencyCode)
                draft = proposal
                return
            }
        }

        guard state.phase == .trial, let end = trialEnd,
              subscription.shouldProjectTrial(end, calendar: calendar) else { return nil }
        date = end
        title = LedgerLocalization.text("试用截止")
        amount = nil
        draft = nil
    }
}

private struct SubscriptionDetailFact: Identifiable {
    private let titleKey: String
    let value: String
    var id: String { titleKey }
    var title: String { LedgerLocalization.text(titleKey) }

    init(_ titleKey: String, _ value: String) {
        self.titleKey = titleKey
        self.value = value
    }
}

private struct DetailFactRow: View {
    let title: String
    let value: String
    var subtitle: String? = nil

    @Environment(\.sizeCategory) private var sizeCategory

    @ViewBuilder private var heading: some View {
        if let subtitle = subtitle {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(subtitle).font(.caption).foregroundColor(LedgerPalette.muted)
            }
        } else {
            Text(title).foregroundColor(LedgerPalette.muted)
        }
    }

    var body: some View {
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
        .font(.subheadline.monospacedDigit())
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
        } else {
            trialActual = nil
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
    LedgerLocalization.date(date)
}

private func detailMoney(_ amount: Decimal, currency: String) -> String {
    LedgerFormatting.amount(amount, currencyCode: currency)
}
