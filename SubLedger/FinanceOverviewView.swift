import Combine
import SwiftUI

struct FinanceOverviewView: View {
    let snapshot: LedgerSnapshot
    let onTimeline: () -> Void
    let onAdd: () -> Void
    var onPayments: (() -> Void)? = nil
    var onActions: (() -> Void)? = nil
    var actionBackupIssue: String? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Date()
    @State private var selectedCurrency: String?
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 43

    var body: some View {
        GeometryReader { geometry in
            content(wide: geometry.size.width >= 740 && !sizeCategory.isAccessibilityCategory)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in
            today = Date()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
    }

    private var currencies: [String] {
        Set(snapshot.subscriptions.map(\.currencyCode))
            .union(snapshot.payments.map(\.currencyCode))
            .union(snapshot.budgets.keys)
            .sorted()
    }

    private func content(wide: Bool) -> some View {
        let calendar = LedgerCalendar.current
        let options = currencies
        let currency = options.first { $0 == selectedCurrency }
            ?? options.first { $0 == Locale.current.currencyCode }
            ?? options.first { $0 == "CNY" }
            ?? options.first

        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header(currencies: options, currency: currency)

                if let onActions = onActions {
                    actionLink(calendar: calendar, action: onActions)
                }

                if let currency = currency,
                   let report = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: calendar) {
                    overview(report, currency: currency, calendar: calendar, wide: wide)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("开始记录订阅", systemImage: "chart.bar")
                            .font(.headline)
                        Text("添加订阅后，可查看预计扣费和最近的续费安排。")
                            .font(.subheadline)
                            .foregroundColor(LedgerPalette.muted)
                    }
                    .financePanel()
                }
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, wide ? 28 : 19)
            .padding(.top, 24)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
    }

    private func actionLink(calendar: Calendar, action: @escaping () -> Void) -> some View {
        let overview = LedgerActions.overview(snapshot, settings: snapshot.actionCenter ?? LedgerActionSettings(),
                                             backupIssue: actionBackupIssue, on: today, calendar: calendar)
        return Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.body.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("待办中心").font(.headline)
                    Text(overview.visibleCount == 0 ? LedgerLocalization.text("暂无未处理事项") : LedgerLocalization.format("待处理 %lld 项 · 即将发生 %lld 项", overview.pendingCount, overview.upcoming.count))
                        .font(.subheadline)
                        .foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .financePanel()
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func header(currencies: [String], currency: String?) -> some View {
        let title = Text("财务概览")
            .font(.largeTitle.weight(.bold))
            .foregroundColor(LedgerPalette.ink)
            .accessibilityAddTraits(.isHeader)

        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    headerActions(currencies: currencies, currency: currency)
                }
            } else {
                HStack(spacing: 10) {
                    title
                    Spacer(minLength: 0)
                    headerActions(currencies: currencies, currency: currency)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headerActions(currencies: [String], currency: String?) -> some View {
        HStack(spacing: 8) {
            if let currency = currency, currencies.count > 1 {
                Menu {
                    ForEach(currencies, id: \.self) { code in
                        Button {
                            selectedCurrency = code
                        } label: {
                            if code == currency { Label(code, systemImage: "checkmark") }
                            else { Text(code) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(currency)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("统计币种"))
                .accessibilityValue(Text(currency))
            }

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(LedgerPalette.accentFill))
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(Text("添加订阅"))
        }
    }

    private func overview(_ report: LedgerFinanceOverview, currency: String, calendar: Calendar, wide: Bool) -> some View {
        let upcoming = report.upcomingWeek.filter { $0.subscription.currencyCode == currency }
        let charges = upcoming.filter { $0.kind == .charge }.count
        let trials = upcoming.filter { $0.kind == .trialEnd }.count

        return VStack(alignment: .leading, spacing: 24) {
            monthSummary(report, currency: currency, calendar: calendar)

            if wide {
                HStack(alignment: .top, spacing: 24) {
                    scheduleSection(upcoming, charges: charges, trials: trials, calendar: calendar)
                        .frame(maxWidth: .infinity)
                    trendSection(report.recentMonthlyTrend, currency: currency, calendar: calendar)
                        .frame(maxWidth: .infinity)
                }
            } else {
                scheduleSection(upcoming, charges: charges, trials: trials, calendar: calendar)
                trendSection(report.recentMonthlyTrend, currency: currency, calendar: calendar)
            }
        }
    }

    private func monthSummary(_ report: LedgerFinanceOverview, currency: String, calendar: Calendar) -> some View {
        let forecast = report.currentMonth.totals[currency, default: 0]
        let previous = report.previousMonth.totals[currency, default: 0]
        let actual = report.currentMonthActual[currency]
        let started = snapshot.subscriptions.filter { $0.hasStarted(on: today, calendar: calendar) }
        let normalized = LedgerAnalytics.totals(LedgerSnapshot(subscriptions: started))
            .first { $0.currencyCode == currency }?.monthly ?? 0
        let firstDay = calendar.startOfDay(for: today)
        let remaining = report.currentMonth.events.reduce(into: Decimal.zero) { total, event in
            if event.kind == .charge, event.date >= firstDay, event.subscription.currencyCode == currency {
                total += event.subscription.amount
            }
        }

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(LedgerLocalization.format("本月预计支出 · %@", currency))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(money(forecast, currency: currency))
                    .font(.system(size: amountSize, weight: .semibold).monospacedDigit())
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                    .minimumScaleFactor(0.55)
                    .foregroundColor(LedgerPalette.ink)
                Text(comparison(forecast, previous: previous, currency: currency))
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                Text("本月与上月均按当前订阅计划估算。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
            }

            Divider().accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                FinanceMetric(label: LedgerLocalization.text("本月已确认净支付"), value: actual.map { money($0.net, currency: currency) } ?? LedgerLocalization.text("暂无记录"))
                FinanceMetric(label: LedgerLocalization.text("本月从今天起预计扣费"), value: money(remaining, currency: currency))
                FinanceMetric(label: LedgerLocalization.text("月均订阅成本"), value: money(normalized, currency: currency))
                FinanceMetric(label: LedgerLocalization.text("未来 12 个月预计扣费"), value: money(report.nextTwelveMonths[currency, default: 0], currency: currency))
                FinanceMetric(label: LedgerLocalization.text("活跃订阅 · 全部币种"), value: LedgerLocalization.format("%lld 项", report.activeCount))
            }
            if let onPayments = onPayments {
                linkButton("支付记录", symbol: "list.bullet.rectangle", action: onPayments)
            }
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
        return "\(differenceText)（\(percent)）"
    }

    private func scheduleSection(_ events: [LedgerCalendarEvent], charges: Int, trials: Int, calendar: Calendar) -> some View {
        let days = Dictionary(grouping: events.prefix(6)) { calendar.startOfDay(for: $0.date) }

        return VStack(alignment: .leading, spacing: 12) {
            Text("未来 7 天")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", charges, trials))
                .font(.subheadline)
                .foregroundColor(LedgerPalette.muted)
            if events.count > 6 {
                Text("显示最近 6 项。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
            }

            if days.isEmpty {
                Text("没有计划扣费或试用结束。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
            } else {
                ForEach(days.keys.sorted(), id: \.self) { date in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(dayTitle(date, calendar: calendar))
                            .font(.subheadline.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(days[date] ?? []) { event in
                            scheduleEvent(event, calendar: calendar)
                        }
                    }
                    .financePanel()
                }
            }

            linkButton("查看日历", symbol: "calendar", action: onTimeline)
        }
    }

    private func scheduleEvent(_ event: LedgerCalendarEvent, calendar: Calendar) -> some View {
        let state = LedgerAnalytics.lifecycleState(for: event.subscription, in: snapshot, on: today, calendar: calendar)
        let presentation = SubscriptionPresentation(state: state, today: today, calendar: calendar)

        return VStack(alignment: .leading, spacing: 4) {
            FinanceMetric(
                label: event.subscription.name,
                value: event.kind == .charge
                    ? money(event.subscription.amount, currency: event.subscription.currencyCode)
                    : LedgerLocalization.text("试用结束")
            )
            if presentation.needsAttention {
                Label(LedgerLocalization.format("当前 · %@", presentation.status), systemImage: presentation.symbol)
                    .font(.caption)
                    .foregroundColor(presentation.attentionColor)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func dayTitle(_ date: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: today) { return LedgerLocalization.text("今天") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(date, inSameDayAs: tomorrow) { return LedgerLocalization.text("明天") }
        return LedgerLocalization.date(date, template: "MMMd")
    }

    private func trendSection(_ months: [LedgerMonthlyActual], currency: String, calendar: Calendar) -> some View {
        let points = months.map { month in
            FinanceTrendPoint(date: month.interval.start, net: month.amounts[currency]?.net)
        }

        return VStack(alignment: .leading, spacing: 12) {
            Text("近 6 个月确认净支出")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if points.contains(where: { $0.net != nil }) {
                if sizeCategory.isAccessibilityCategory {
                    ForEach(points) { point in
                        FinanceMetric(label: trendTitle(point.date, calendar: calendar), value: trendValue(point, currency: currency))
                    }
                } else {
                    FinanceTrend(points: points, currency: currency, calendar: calendar)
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
        .financePanel()
    }

    private func linkButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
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

private struct FinanceTrendPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let net: Decimal?
}

private struct FinanceTrend: View {
    let points: [FinanceTrendPoint]
    let currency: String
    let calendar: Calendar

    var body: some View {
        let amounts = points.compactMap(\.net)
        let maxMagnitude = amounts.map { $0 < 0 ? -$0 : $0 }.max() ?? 0
        let hasNegative = amounts.contains { $0 < 0 }

        HStack(alignment: .top, spacing: 6) {
            ForEach(points) { point in
                VStack(spacing: 6) {
                    column(point, maxMagnitude: maxMagnitude, hasNegative: hasNegative)
                    Text(LedgerLocalization.date(point.date, template: "MMM"))
                        .font(.caption)
                        .foregroundColor(LedgerPalette.muted)
                    Text(point.net.map { money($0, currency: currency) } ?? "—")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(LedgerPalette.muted)
                        .minimumScaleFactor(0.65)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(trendTitle(point.date, calendar: calendar))，\(trendValue(point, currency: currency))"))
            }
        }
    }

    private func column(_ point: FinanceTrendPoint, maxMagnitude: Decimal, hasNegative: Bool) -> some View {
        let positiveHeight: CGFloat = hasNegative ? 42 : 62
        let negativeHeight: CGFloat = hasNegative ? 42 : 0
        let net = point.net ?? 0
        let magnitude = net < 0 ? -net : net
        let fraction = maxMagnitude > 0 ? CGFloat(NSDecimalNumber(decimal: magnitude / maxMagnitude).doubleValue) : 0

        return VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                Color.clear.frame(height: positiveHeight)
                if net > 0 {
                    RoundedRectangle(cornerRadius: 3)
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
                        RoundedRectangle(cornerRadius: 3)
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

private func trendValue(_ point: FinanceTrendPoint, currency: String) -> String {
    point.net.map { money($0, currency: currency) } ?? LedgerLocalization.text("暂无记录")
}

private extension View {
    func financePanel() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.ink)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LedgerPalette.panel))
    }
}
