import Combine
import SwiftUI

struct FinanceOverviewView: View {
    let snapshot: LedgerSnapshot
    let onTimeline: (Date?) -> Void
    let onAdd: () -> Void
    let onAddCover: (String) -> Void
    let onRestoreBackup: () -> Void
    let onServices: () -> Void
    let onBudget: (String) -> Void
    let onPayments: (Date) -> Void
    let onActions: () -> Void
    let onRenewalMap: () -> Void
    let onSpendOrbit: (Bool) -> Void
    var actionBackupIssue: String? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Date()
    @Environment(\.overviewCurrency) private var currency
    @EnvironmentObject private var rateBook: LedgerRateBook
    @State private var showingRates = false
    @State private var eventLimit = 3
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 47

    var body: some View {
        GeometryReader { geometry in
            content(width: geometry.size.width)
        }
        .background(LedgerCanvas().ignoresSafeArea())
        .onAppear { today = Date() }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--large-smoke")) {
            if sizeCategory.isAccessibilityCategory {
                LedgerSimulatorSmoke.mark("finance", presentation: "large")
            }
        }
        #endif
        .onReceive(LedgerPlatform.dateChanges) { _ in
            today = Date()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
    }

    private func content(width: CGFloat) -> some View {
        let wide = width >= 740 && !stacked
        let calendar = LedgerCalendar.current
        let report = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: calendar)
        let actions = LedgerActions.overview(snapshot, settings: snapshot.actionCenter ?? LedgerActionSettings(),
                                             backupIssue: actionBackupIssue, on: today, calendar: calendar)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(actions: actions, compact: width < 365)

                if let report = report, !snapshot.subscriptions.isEmpty || !snapshot.payments.isEmpty || !snapshot.budgets.isEmpty {
                    overview(report, actions: actions, calendar: calendar, wide: wide, compact: width < 365)
                } else {
                    OrbitCoverGallery(onAdd: onAddCover, onRestore: onRestoreBackup, onServices: onServices)
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, wide ? 28 : 18)
            .padding(.top, 22)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(actions: LedgerActionOverview, compact: Bool) -> some View {
        let title = VStack(alignment: .leading, spacing: 1) {
            Text("概览")
                .font(.largeTitle.bold())
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(LedgerLocalization.date(today, template: "yMMMM"))
                .font(.subheadline.weight(.medium))
                .foregroundColor(LedgerPalette.muted)
        }
        let controls = HStack(spacing: 8) {
            Button(action: onRenewalMap) {
                Image(systemName: "map")
                    .font(.body.weight(.medium))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(LedgerPalette.panel))
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text("续费星图"))
            .accessibilityValue(Text("未来 7 天"))

            Button(action: onActions) {
                Image(systemName: "bell")
                    .font(.body.weight(.medium))
                    .foregroundColor(LedgerPalette.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(LedgerPalette.panel))
                    .overlay(Group {
                        if actions.pendingCount > 0 {
                            Circle().fill(LedgerPalette.warning).frame(width: 9, height: 9)
                                .padding(4)
                        }
                    }, alignment: .topTrailing)
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text("待办中心"))
            .accessibilityValue(Text(actions.visibleCount == 0 ? LedgerLocalization.text("暂无未处理事项") :
                LedgerLocalization.format("待处理 %lld 项 · 即将发生 %lld 项", actions.pendingCount, actions.upcoming.count)))

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundColor(LedgerPalette.heroForeground)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(LedgerPalette.heroBackground))
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text("添加订阅"))
        }
        return Group {
            if stacked || compact {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    controls
                }
            } else {
                HStack(spacing: 6) {
                    title
                    Spacer(minLength: 0)
                    controls.fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stacked: Bool {
        sizeCategory.isAccessibilityCategory || sizeCategory == .extraExtraLarge || sizeCategory == .extraExtraExtraLarge
    }

    private func overview(_ report: LedgerFinanceOverview, actions: LedgerActionOverview, calendar: Calendar,
                          wide: Bool, compact: Bool) -> some View {
        let totals = LedgerCombinedOverview(report: report, snapshot: snapshot, on: today, calendar: calendar,
                                            rates: rateBook.rates, currency: currency)
        let summary = monthSummary(totals, hasPayments: !report.currentMonthActual.isEmpty, compact: compact)
        let details = moreFigures(totals, activeCount: report.activeCount, calendar: calendar)
        let task = actions.priority.first ?? actions.bills.first
        let updates = VStack(alignment: .leading, spacing: 18) {
            if let task = task { priorityLink(task) }
            if !report.upcomingWeek.isEmpty { scheduleSection(report, calendar: calendar) }
        }
        return Group {
            if wide && (task != nil || !report.upcomingWeek.isEmpty) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 16) {
                        summary
                        details
                    }
                    .frame(maxWidth: .infinity)
                    updates.frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    summary
                    if task != nil || !report.upcomingWeek.isEmpty { updates }
                    details
                }
            }
        }
        .sheet(isPresented: $showingRates) {
            ExchangeRateSheet(book: rateBook, sources: totals.sources, currency: currency)
        }
    }

    // Mirror Action Center's priorities, including snoozes, dismissals and disabled categories.
    private func priorityLink(_ task: LedgerActionTask) -> some View {
        let title = task.kind == .budgetExceeded || task.kind == .backupIssue
            ? task.title : task.kind.title + " · " + task.title
        return Button(action: onActions) {
            HStack(alignment: .center, spacing: 12) {
                if !stacked {
                    Image(systemName: task.kind.symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundColor(LedgerPalette.warning)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(LedgerPalette.warning.opacity(0.12)))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.ink)
                    Text(task.detail)
                        .font(.footnote)
                        .foregroundColor(LedgerPalette.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.caption.weight(.bold)).foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .financePanel()
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityHint(Text("待办中心"))
    }

    private func formatted(_ value: Decimal?) -> String {
        value.map { money($0, currency: currency) } ?? LedgerLocalization.text("总额暂不可用")
    }

    private func monthSummary(_ totals: LedgerCombinedOverview, hasPayments: Bool, compact: Bool) -> some View {
        let net = hasPayments ? formatted(totals.paid) : LedgerLocalization.text("暂无记录")
        let due = formatted(totals.remaining)
        let paid = Button { onPayments(today) } label: {
            metric("本月已确认净支付", amount: net)
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityHint(Text("月度账单"))
        let remaining = Button { onSpendOrbit(true) } label: {
            metric("本月剩余应付", amount: due)
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityHint(Text("从今天到月底，仅计入扣除预付款后的未付余额。"))

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                forecastLink(totals.forecast, compact: compact)
                if !totals.missing.isEmpty { ratesButton(totals) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.heroForeground)
            .background(ForecastPaper())

            Group {
                if stacked || compact || max(net.count, due.count) > 12 {
                    VStack(alignment: .leading, spacing: 10) {
                        paid
                        Divider().accessibilityHidden(true)
                        remaining
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        paid
                        Divider().accessibilityHidden(true)
                        remaining
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(LedgerPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: Color.black.opacity(0.065), radius: 12, y: 5)
    }

    private func forecastLink(_ amount: Decimal?, compact: Bool) -> some View {
        let title = Text(LedgerLocalization.format("本月预计总支出 · %@", currency))
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
        let link = HStack(spacing: 5) {
            SpendOrbitMark().frame(width: 19, height: 19)
            Text("支出星图").font(.footnote.weight(.semibold))
            Image(systemName: layoutDirection.ledgerForwardChevron).font(.caption2.bold())
        }
        .foregroundColor(LedgerPalette.rgb(0xFFE5BE))
        // Keep a localized price together at accessibility sizes. A line break
        // inside a digit group (e.g. Rp723.824,88) changes how the value reads.
        // Let unavailable-rate messages and exceptional totals flow freely.
        let value = formatted(amount)
        let price = Text(value)
            .font(.system(size: amountSize, weight: .semibold, design: .rounded).monospacedDigit())
            .lineLimit(amount != nil && value.count <= 16 ? 1 : nil)
            .minimumScaleFactor(min(1, 20 / amountSize))
            .fixedSize(horizontal: false, vertical: true)
        return Button { onSpendOrbit(false) } label: {
            VStack(alignment: .leading, spacing: 9) {
                if stacked || compact {
                    title
                    price
                    link
                } else {
                    HStack(spacing: 10) {
                        title
                        Spacer(minLength: 0)
                        link.fixedSize(horizontal: false, vertical: true)
                    }
                    price
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(LedgerLocalization.format("本月预计总支出 · %@", currency)))
        .accessibilityValue(Text(value))
        .accessibilityHint(Text("按分类查看本月支出"))
    }

    private func metric(_ title: LocalizedStringKey, amount: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundColor(LedgerPalette.accent)
            Text(amount)
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundColor(LedgerPalette.ink)
                .lineLimit(amount.count <= 12 && amount.contains(where: { $0.isNumber }) ? 1 : nil)
                .minimumScaleFactor(0.50)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func ratesButton(_ totals: LedgerCombinedOverview) -> some View {
        let label: String
        if totals.sources.isEmpty {
            label = featureText("Saved settlements", "已锁定结算")
        } else if totals.missing.isEmpty {
            label = LedgerLocalization.format("参考汇率 · %@", rateBook.rates.date)
        } else {
            label = LedgerLocalization.format("缺少汇率 · %@", totals.missing.joined(separator: ", "))
        }
        return Button { showingRates = true } label: {
            HStack(spacing: 5) {
                Image(systemName: totals.missing.isEmpty ? "info.circle" : "exclamationmark.triangle")
                Text(label).fixedSize(horizontal: false, vertical: true)
                if totals.hasLockedPayments {
                    Image(systemName: "lock.fill").accessibilityLabel(Text(featureText("Includes saved settlements", "含已锁定结算")))
                }
            }
            .font(.footnote)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityHint(Text("汇率与换算"))
    }

    private func budgetButton(_ totals: LedgerCombinedOverview) -> some View {
        let codes = snapshot.budgets.keys.sorted()
        let label = VStack(alignment: .leading, spacing: 8) {
            if let limit = totals.budget, limit > 0, let forecast = totals.forecast {
                let isOver = forecast > limit
                let difference = money(abs(limit - forecast), currency: currency)
                let ratio = CGFloat(NSDecimalNumber(decimal: forecast / limit).doubleValue)
                let tint = isOver ? LedgerPalette.warning : LedgerPalette.accent
                GeometryReader { bounds in
                    Capsule().fill(LedgerPalette.accentFill)
                        .overlay(Capsule().fill(tint).frame(width: bounds.size.width * min(1, max(0, ratio))),
                                 alignment: .leading)
                }
                .frame(height: 5)
                let explanation = Text(LedgerLocalization.format(isOver ? "预计超预算 %@" : "预计剩余 %@", difference))
                let limitTitle = Label(money(limit, currency: currency), systemImage: "target")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .accessibilityLabel(Text("合计预算") + Text(verbatim: " " + money(limit, currency: currency)))
                if stacked {
                    explanation
                    limitTitle
                } else {
                    HStack(spacing: 6) {
                        explanation
                        Spacer(minLength: 0)
                        limitTitle
                        Image(systemName: layoutDirection.ledgerForwardChevron).accessibilityHidden(true)
                    }
                }
            } else if !codes.isEmpty {
                Label("合计预算", systemImage: "pencil")
            } else {
                Label("每月预算", systemImage: "plus.circle")
            }
        }
        .font(.footnote.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        return Group {
            if codes.count > 1 {
                Menu {
                    ForEach(codes, id: \.self) { code in
                        Button(code) { onBudget(code) }
                    }
                    Button("设置币种预算") { onBudget(currency) }
                } label: { label }
            } else {
                Button { onBudget(codes.first ?? currency) } label: { label }
                    .buttonStyle(LedgerCapsulePressStyle())
            }
        }
        .accessibilityHint(Text("每月预算"))
    }

    private func moreFigures(_ totals: LedgerCombinedOverview, activeCount: Int, calendar: Calendar) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                if let forecast = totals.forecast, let previous = totals.previous {
                    Text(comparison(forecast, previous: previous, currency: currency))
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                budgetButton(totals)
                if totals.missing.isEmpty && (!totals.sources.isEmpty || totals.hasLockedPayments) {
                    ratesButton(totals)
                }
                Divider().accessibilityHidden(true)
                FinanceMetric(label: LedgerLocalization.text("月均订阅成本"), value: formatted(totals.monthlyCost))
                FinanceMetric(label: LedgerLocalization.text("未来 12 个月预计扣费"), value: formatted(totals.nextYear))
                FinanceMetric(label: LedgerLocalization.text("活跃订阅 · 全部币种"), value: LedgerLocalization.format("%lld 项", activeCount))
                Text("本月与上月均按当前订阅计划估算。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
                if snapshot.budgets.count > 1 {
                    Text("概览将各币种的预算换算后相加。分析仍按原币种比较。")
                        .font(.footnote).foregroundColor(LedgerPalette.muted)
                }
                if totals.trend.contains(where: { $0.hasRecords }) {
                    Divider().accessibilityHidden(true)
                    trendSection(totals.trend, calendar: calendar)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("费用分析", systemImage: "chart.bar")
                .font(.headline)
        }
        .financePanel()
    }

    private func comparison(_ amount: Decimal, previous: Decimal, currency: String) -> String {
        let difference = amount - previous
        guard difference != 0 else { return LedgerLocalization.text("与上月计划持平") }
        let magnitude = difference < 0 ? -difference : difference
        let direction = difference > 0 ? LedgerLocalization.text("较上月计划增加") : LedgerLocalization.text("较上月计划减少")
        let differenceText = "\(direction) \(money(magnitude, currency: currency))"
        guard previous > 0 else { return differenceText }
        let formatter = NumberFormatter()
        formatter.locale = LedgerLocalization.locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 1
        guard let percent = formatter.string(from: NSDecimalNumber(decimal: magnitude / previous)) else { return differenceText }
        return "\(differenceText) · \(percent)"
    }

    private func scheduleSection(_ report: LedgerFinanceOverview, calendar: Calendar) -> some View {
        let events = report.upcomingWeek
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 10) {
                Text("未来 7 天")
                    .font(.title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { onTimeline(calendar.startOfDay(for: today)) } label: {
                    Image(systemName: "calendar")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .foregroundColor(LedgerPalette.accent)
                        .background(Circle().fill(LedgerPalette.panel))
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityLabel(Text("查看日历"))
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(events.prefix(eventLimit)) { event in
                    let balance = report.upcomingBalances[event.id]
                    scheduleEvent(event, balance: balance?.amount,
                                  currency: balance?.currencyCode ?? event.subscription.currencyCode, calendar: calendar)
                }
                if events.count > eventLimit {
                    Button { eventLimit += 6 } label: {
                        Text(LedgerLocalization.format("显示更多 · 还有 %lld 项", events.count - eventLimit))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(LedgerPalette.accent)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(LedgerCapsulePressStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
        }
    }

    private func scheduleEvent(_ event: LedgerCalendarEvent, balance: Decimal?, currency: String, calendar: Calendar) -> some View {
        let item = event.subscription
        let state = LedgerAnalytics.lifecycleState(for: item, in: snapshot, on: today, calendar: calendar)
        let presentation = SubscriptionPresentation(state: state, today: today, calendar: calendar)
        let isCharge = event.kind == .charge
        let value = Text(isCharge ? money(balance ?? event.planAmount, currency: currency) : LedgerLocalization.text("试用结束"))
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundColor(isCharge ? LedgerPalette.ink : LedgerPalette.warning)
            .multilineTextAlignment(stacked ? .leading : .trailing)

        return Button { onTimeline(event.date) } label: {
            HStack(spacing: 11) {
                if !stacked {
                    Image(systemName: ServiceCatalog.match(item.name)?.symbol ?? item.category.symbol)
                        .foregroundColor(isCharge ? LedgerPalette.accent : LedgerPalette.warning)
                        .frame(width: 38, height: 38)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isCharge ? LedgerPalette.accentFill : LedgerPalette.warning.opacity(0.12)))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(stacked ? nil : 2)
                    Text(dayTitle(event.date, calendar: calendar))
                        .font(.footnote)
                        .foregroundColor(LedgerPalette.muted)
                    if presentation.needsAttention {
                        Label(LedgerLocalization.format("当前 · %@", presentation.status), systemImage: presentation.symbol)
                            .font(.caption)
                            .foregroundColor(presentation.attentionColor)
                    }
                    if stacked { value }
                }
                Spacer(minLength: 0)
                if !stacked {
                    value.lineLimit(2).minimumScaleFactor(0.75).layoutPriority(1)
                }
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityHint(Text("查看日历"))
    }

    private func dayTitle(_ date: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: today) { return LedgerLocalization.text("今天") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(date, inSameDayAs: tomorrow) { return LedgerLocalization.text("明天") }
        return LedgerLocalization.date(date, template: "MMMd")
    }

    private func trendSection(_ points: [LedgerCombinedOverview.Month], calendar: Calendar) -> some View {
        return VStack(alignment: .leading, spacing: 12) {
            Text("近 6 个月确认净支出")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if points.contains(where: { $0.hasRecords && $0.net == nil }) {
                Text("总额暂不可用").foregroundColor(LedgerPalette.muted)
            }
            if points.contains(where: { $0.hasRecords }) {
                if stacked || points.contains(where: { trendValue($0, currency: currency).count > 9 }) {
                    ForEach(points) { point in
                        Button { onPayments(point.date) } label: {
                            FinanceMetric(label: trendTitle(point.date, calendar: calendar), value: trendValue(point, currency: currency))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LedgerCapsulePressStyle())
                        .accessibilityHint(Text("月度账单"))
                    }
                } else {
                    FinanceTrend(points: points, currency: currency, calendar: calendar, onSelect: onPayments)
                }
                Text("按录入的付款减去退款。— 表示没有记录。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
            } else {
                Text("录入付款或退款后，可按月查看净支出。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
            }
        }
    }
}

// One static path keeps the fine print independent of the refresh rate.
private struct SpendOrbitMark: View {
    var body: some View {
        ZStack {
            Circle().trim(from: 0.02, to: 0.42).stroke(SubscriptionCategory.entertainment.orbitInk, lineWidth: 3)
            Circle().trim(from: 0.48, to: 0.71).stroke(SubscriptionCategory.storage.orbitInk, lineWidth: 3)
            Circle().trim(from: 0.77, to: 0.97).stroke(SubscriptionCategory.productivity.orbitInk, lineWidth: 3)
        }
        .padding(1.5)
        .rotationEffect(.degrees(-90))
        .accessibilityHidden(true)
    }
}

private struct ForecastPaper: View {
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            LedgerPalette.heroBackground
            if contrast != .increased && !reduceTransparency {
                LinearGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x151830), LedgerPalette.rgb(0x343C65)]),
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                ForecastEngraving()
                    .stroke(LinearGradient(gradient: Gradient(colors: [Color.clear,
                                LedgerPalette.rgb(0xB8CCFF).opacity(0.14),
                                LedgerPalette.rgb(0xFFDAA5).opacity(0.58)]),
                               startPoint: UnitPoint(x: 0.34, y: 0.65),
                               endPoint: UnitPoint(x: 1, y: 0.26)), lineWidth: 0.7)
                    .environment(\.layoutDirection, .leftToRight)
                    .scaleEffect(x: direction == .rightToLeft ? -1 : 1, y: 1)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ForecastEngraving: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        for index in 0..<38 {
            let t = CGFloat(index) / 37
            path.move(to: point(0.18, 0.55 + t * 0.62))
            path.addCurve(to: point(0.81 + t * 0.34, -0.10),
                          control1: point(0.98 - t * 0.7, 1.02 - t * 0.37),
                          control2: point(0.50 + t * 0.82, 0.28 + t * 0.64))
        }
        return path
    }
}

private struct FinanceMetric: View {
    let label: String
    let value: String

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 4) {
                    title
                    amount
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 0)
                    amount.multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(label).font(.subheadline).foregroundColor(LedgerPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var amount: some View {
        Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FinanceTrend: View {
    let points: [LedgerCombinedOverview.Month]
    let currency: String
    let calendar: Calendar
    let onSelect: (Date) -> Void

    var body: some View {
        let amounts = points.compactMap(\.net)
        let maxMagnitude = amounts.map { $0 < 0 ? -$0 : $0 }.max() ?? 0
        let hasNegative = amounts.contains { $0 < 0 }

        HStack(alignment: .top, spacing: 6) {
            ForEach(points) { point in
                Button { onSelect(point.date) } label: {
                    VStack(spacing: 6) {
                        column(point, maxMagnitude: maxMagnitude, hasNegative: hasNegative)
                        Text(LedgerLocalization.date(point.date, template: "MMM"))
                            .font(.caption)
                            .foregroundColor(LedgerPalette.muted)
                        Text(point.net.map { money($0, currency: currency) } ?? (point.hasRecords ? "···" : "—"))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(LedgerPalette.muted)
                            .minimumScaleFactor(0.65)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityHint(Text("月度账单"))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(trendTitle(point.date, calendar: calendar)) · \(trendValue(point, currency: currency))"))
            }
        }
    }

    private func column(_ point: LedgerCombinedOverview.Month, maxMagnitude: Decimal, hasNegative: Bool) -> some View {
        let positiveHeight: CGFloat = hasNegative ? 42 : 62
        let negativeHeight: CGFloat = hasNegative ? 42 : 0
        let net = point.net ?? 0
        let magnitude = net < 0 ? -net : net
        let fraction = maxMagnitude > 0 ? CGFloat(NSDecimalNumber(decimal: magnitude / maxMagnitude).doubleValue) : 0

        return VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                Color.clear.frame(height: positiveHeight)
                if net > 0 {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LedgerPalette.accent)
                        .frame(height: max(2, positiveHeight * fraction))
                }
            }
            Rectangle()
                .fill(LedgerPalette.divider)
                .frame(height: 1)
            if hasNegative {
                ZStack(alignment: .top) {
                    Color.clear.frame(height: negativeHeight)
                    if net < 0 {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(LedgerPalette.warning)
                            .frame(height: max(2, negativeHeight * fraction))
                    }
                }
            }
        }
        .frame(maxWidth: 34)
        .accessibilityHidden(true)
    }
}

private func money(_ amount: Decimal, currency: String) -> String {
    LedgerFormatting.amount(amount, currencyCode: currency)
}

private func trendTitle(_ date: Date, calendar: Calendar) -> String {
    LedgerLocalization.date(date, template: "yMMMM")
}

private func trendValue(_ point: LedgerCombinedOverview.Month, currency: String) -> String {
    point.net.map { money($0, currency: currency) } ?? LedgerLocalization.text(point.hasRecords ? "总额暂不可用" : "暂无记录")
}

private extension View {
    func financePanel() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.ink)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
    }
}

// The application only refreshes on request or with an explicit daily opt-in.
// Neither the request nor the cache includes any ledger or language fields.
final class LedgerRateBook: ObservableObject {
    private static let cacheKey = "overviewUSDQuotes.v1"
    private static let archiveKey = "earlierOverviewQuotes.v1"
    private static let capacity = 30
    @Published private(set) var rates: LedgerExchangeRates
    @Published private(set) var updating = false
    @Published private(set) var result: String?

    // Defer decoding up to thirty tables until a transaction needs them.
    // The wallet's cold launch only needs the latest reference table.
    private var alternateAtLaunch: LedgerExchangeRates?
    private lazy var earlier: [LedgerExchangeRates] = {
        let data = UserDefaults.standard.array(forKey: Self.archiveKey) as? [Data] ?? []
        var rows = data.prefix(Self.capacity).compactMap(LedgerExchangeRates.decode).filter { $0.date < rates.date }
        if let older = alternateAtLaunch, !rows.contains(where: { $0.date == older.date }) {
            rows.append(older)
            rows.sort { $0.date > $1.date }
        }
        return Array(rows.prefix(Self.capacity))
    }()

    var history: LedgerRateHistory { LedgerRateHistory(current: rates, earlier: earlier) }
    var savedDates: [String] { earlier.map(\.date) }

    init() {
        let bundled = Bundle.main.url(forResource: "ExchangeRates", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }.flatMap(LedgerExchangeRates.decode)
        let initial = bundled ?? LedgerExchangeRates(date: "", unitsPerUSD: ["USD": 1])
        let previous = UserDefaults.standard.data(forKey: Self.cacheKey).flatMap(LedgerExchangeRates.decode)
        rates = previous.flatMap { initial.accepts($0) ? $0 : nil } ?? initial
        if let old = previous, old.date < rates.date {
            alternateAtLaunch = old
        } else if initial.date < rates.date && !initial.date.isEmpty {
            alternateAtLaunch = initial
        }
    }

    private func archive(_ table: LedgerExchangeRates) {
        guard !table.date.isEmpty, !earlier.contains(where: { $0.date == table.date }) else { return }
        earlier.append(table)
        earlier.sort { $0.date > $1.date }
        earlier = Array(earlier.prefix(Self.capacity))
        UserDefaults.standard.set(earlier.compactMap(\.archiveData), forKey: Self.archiveKey)
    }

    func refreshIfNeeded() {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: LedgerRatePolicy.lastAttemptKey) as? Date
        if LedgerRatePolicy.shouldRefresh(enabled: defaults.bool(forKey: LedgerRatePolicy.automaticKey),
                                          last: last, now: Date(), calendar: LedgerCalendar.current) {
            refresh()
        }
    }

    func refresh() {
        guard !updating,
              let url = URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json")
        else { return }
        UserDefaults.standard.set(Date(), forKey: LedgerRatePolicy.lastAttemptKey)
        updating = true
        result = nil
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("CurrencyConverter", forHTTPHeaderField: "User-Agent")
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { [weak self] data, response, error in
            let ok = error == nil && (response as? HTTPURLResponse)?.statusCode == 200
            let next = ok ? data.flatMap(LedgerExchangeRates.decode) : nil
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.updating = false
                guard let data = data, let next = next, self.rates.accepts(next) else {
                    self.result = "未能更新，已保留原汇率。"
                    return
                }
                if self.rates.date == next.date && self.rates.unitsPerUSD == next.unitsPerUSD {
                    self.result = "汇率已是最新。"
                    return
                }
                UserDefaults.standard.set(data, forKey: Self.cacheKey)
                if self.rates.date != next.date { self.archive(self.rates) }
                self.rates = next
                self.result = "汇率已更新。"
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }
}

private struct ExchangeRateSheet: View {
    @ObservedObject var book: LedgerRateBook
    let sources: [String]
    let currency: String
    @Environment(\.presentationMode) private var presentationMode

    var body: some View {
        LedgerSheetNavigation {
            Form {
                RatePreferences(book: book, currency: currency)
                if !sources.isEmpty {
                    Section(header: Text(featureText("Current reference rates", "当前参考汇率"))) {
                        ForEach(sources, id: \.self) { code in
                            Text(verbatim: line(for: code))
                                .font(.body.monospacedDigit())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .navigationTitle("汇率与换算")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
    }

    private func line(for code: String) -> String {
        guard let value = book.rates.quote(from: code, to: currency) else {
            return LedgerLocalization.format("缺少汇率 · %@", code)
        }
        let formatter = NumberFormatter()
        formatter.locale = LedgerLocalization.locale
        formatter.numberStyle = .decimal
        formatter.usesSignificantDigits = true
        formatter.maximumSignificantDigits = 6
        let amount = formatter.string(from: NSDecimalNumber(decimal: value)) ?? "\(value)"
        return "\u{2066}1 \(code) ≈ \(amount) \(currency)\u{2069}"
    }
}
