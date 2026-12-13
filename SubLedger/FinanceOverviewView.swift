import Combine
import SwiftUI

struct FinanceOverviewView: View {
    let snapshot: LedgerSnapshot
    let onTimeline: (Date?) -> Void
    let onAdd: () -> Void
    let onBudget: (String) -> Void
    let onPayments: () -> Void
    let onActions: () -> Void
    var actionBackupIssue: String? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Date()
    @State private var selectedCurrency: String?
    @State private var eventLimit = 6
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 47

    var body: some View {
        GeometryReader { geometry in
            content(wide: geometry.size.width >= 740 && !sizeCategory.isAccessibilityCategory)
        }
        .background(LedgerCanvas().ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in
            today = Date()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
    }

    private func currencies(in report: LedgerFinanceOverview?) -> [String] {
        var codes = Set(snapshot.subscriptions.map(\.currencyCode))
        codes.formUnion(snapshot.payments.map(\.currencyCode))
        codes.formUnion(snapshot.budgets.keys)
        if let report = report {
            codes.formUnion(report.remainingMonth.keys)
            codes.formUnion(report.upcomingBalances.values.map { $0.currencyCode })
        }
        return codes.sorted()
    }

    private func content(wide: Bool) -> some View {
        let calendar = LedgerCalendar.current
        let report = LedgerAnalytics.financeOverview(snapshot, on: today, calendar: calendar)
        let options = currencies(in: report)
        let currency = options.first { $0 == selectedCurrency }
            ?? options.first { $0 == Locale.current.currencyCode }
            ?? options.first { $0 == "CNY" }
            ?? options.first
        let actions = LedgerActions.overview(snapshot, settings: snapshot.actionCenter ?? LedgerActionSettings(),
                                             backupIssue: actionBackupIssue, on: today, calendar: calendar)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(currencies: options, currency: currency, actions: actions)

                if let currency = currency, let report = report {
                    overview(report, currency: currency, calendar: calendar, wide: wide)
                } else {
                    welcome
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, wide ? 28 : 18)
            .padding(.top, 22)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LedgerPalette.rgb(0xCF7448)).frame(width: 94, height: 58)
                    .rotationEffect(.degrees(-11)).offset(x: -5, y: -14)
                ForecastPaper().frame(width: 100, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Image(systemName: "calendar").foregroundColor(.white).padding(12)
            }
            .padding(.top, 34).padding(.bottom, 12)
            .accessibilityHidden(true)

            Text("开始记录订阅").font(.title2.bold())
            Text("添加订阅后，可查看预计扣费和最近的续费安排。")
                .foregroundColor(LedgerPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onAdd) {
                Label("添加订阅", systemImage: "plus")
                    .font(.headline)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 48)
                    .foregroundColor(LedgerPalette.heroForeground)
                    .background(Capsule().fill(LedgerPalette.heroBackground))
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .padding(.top, 6)
        }
        .padding(10)
        .financePanel()
        .frame(maxWidth: 520)
    }

    private func header(currencies: [String], currency: String?, actions: LedgerActionOverview) -> some View {
        let title = VStack(alignment: .leading, spacing: 1) {
            Text("概览")
                .font(.largeTitle.bold())
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(LedgerLocalization.date(today, template: "yMMMM"))
                .font(.subheadline.weight(.medium))
                .foregroundColor(LedgerPalette.muted)
        }
        let controls = HStack(spacing: 9) {
            if let currency = currency, currencies.count > 1 {
                Menu {
                    ForEach(currencies, id: \.self) { code in
                        Button {
                            eventLimit = 6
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
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("统计币种"))
                .accessibilityValue(Text(currency))
            }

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
            if sizeCategory.isAccessibilityCategory {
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

    private func overview(_ report: LedgerFinanceOverview, currency: String, calendar: Calendar, wide: Bool) -> some View {
        let summary = monthSummary(report, currency: currency)
        let schedule = scheduleSection(report, currency: currency, calendar: calendar)
        let trend = trendSection(report.recentMonthlyTrend, currency: currency, calendar: calendar)
        let details = moreFigures(report, currency: currency, calendar: calendar)
        return Group {
            if wide {
                HStack(alignment: .top, spacing: 24) {
                    VStack(spacing: 18) {
                        summary
                        details
                        trend
                    }
                    .frame(maxWidth: .infinity)
                    schedule.frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    summary
                    schedule
                    details
                    trend
                }
            }
        }
    }

    private func monthSummary(_ report: LedgerFinanceOverview, currency: String) -> some View {
        let forecast = report.currentMonth.totals[currency, default: 0]
        let previous = report.previousMonth.totals[currency, default: 0]
        let net = report.currentMonthActual[currency].map { money($0.net, currency: currency) }
        let outstanding = report.remainingMonth[currency, default: 0]
        let paid = Button(action: onPayments) {
            metric("本月已确认净支付", amount: net ?? LedgerLocalization.text("暂无记录"), linked: true)
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityHint(Text("支付记录"))
        let remaining = metric("本月从今天起预计扣费", amount: money(outstanding, currency: currency))

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(LedgerLocalization.format("本月预计支出 · %@", currency))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(money(forecast, currency: currency))
                    .font(.system(size: amountSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                    .minimumScaleFactor(0.48)
                    .fixedSize(horizontal: false, vertical: true)
                Text(comparison(forecast, previous: previous, currency: currency))
                    .font(.footnote.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                budgetButton(forecast, currency: currency)
                    .padding(.top, 10)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.heroForeground)
            .background(ForecastPaper())

            Group {
                if sizeCategory.isAccessibilityCategory {
                    VStack(alignment: .leading, spacing: 14) {
                        paid
                        remaining
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        paid
                        remaining
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
        }
        .background(LedgerPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .shadow(color: Color.black.opacity(0.065), radius: 11, y: 5)
    }

    private func metric(_ title: LocalizedStringKey, amount: String, linked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if linked {
                    Image(systemName: layoutDirection.ledgerForwardChevron)
                        .font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundColor(linked ? LedgerPalette.accent : LedgerPalette.muted)
            Text(amount)
                .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundColor(LedgerPalette.ink)
                .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func budgetButton(_ forecast: Decimal, currency: String) -> some View {
        Button {
            onBudget(currency)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let limit = snapshot.budgets[currency], limit > 0 {
                    let isOver = forecast > limit
                    let difference = money(abs(limit - forecast), currency: currency)
                    let ratio = CGFloat(NSDecimalNumber(decimal: forecast / limit).doubleValue)
                    let tint = LedgerPalette.rgb(isOver ? 0xFFC19F : 0xD0DBFF)
                    GeometryReader { bounds in
                        Capsule().fill(Color.white.opacity(0.24))
                            .overlay(Capsule().fill(tint).frame(width: bounds.size.width * min(1, max(0, ratio))),
                                     alignment: .leading)
                    }
                    .frame(height: 5)
                    .accessibilityHidden(true)
                    HStack(spacing: 6) {
                        Text(LedgerLocalization.format(isOver ? "预计超预算 %@" : "预计剩余 %@", difference))
                        Spacer(minLength: 0)
                        Text(money(limit, currency: currency))
                            .font(.footnote.weight(.semibold).monospacedDigit())
                        Image(systemName: layoutDirection.ledgerForwardChevron).accessibilityHidden(true)
                    }
                } else {
                    Label("每月预算", systemImage: "plus.circle")
                }
            }
            .font(.footnote.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityHint(Text("每月预算"))
    }

    private func moreFigures(_ report: LedgerFinanceOverview, currency: String, calendar: Calendar) -> some View {
        let started = snapshot.subscriptions.filter { $0.hasStarted(on: today, calendar: calendar) }
        let normalized = LedgerAnalytics.totals(LedgerSnapshot(subscriptions: started))
            .first { $0.currencyCode == currency }?.monthly ?? 0
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                FinanceMetric(label: LedgerLocalization.text("月均订阅成本"), value: money(normalized, currency: currency))
                FinanceMetric(label: LedgerLocalization.text("未来 12 个月预计扣费"), value: money(report.nextTwelveMonths[currency, default: 0], currency: currency))
                FinanceMetric(label: LedgerLocalization.text("活跃订阅 · 全部币种"), value: LedgerLocalization.format("%lld 项", report.activeCount))
                Text("本月与上月均按当前订阅计划估算。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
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

    private func scheduleSection(_ report: LedgerFinanceOverview, currency: String, calendar: Calendar) -> some View {
        let events = report.upcomingWeek.filter { event in
            (report.upcomingBalances[event.id]?.currencyCode ?? event.subscription.currencyCode) == currency
        }
        let charges = events.filter { $0.kind == .charge }.count
        let trials = events.count - charges
        let byDay = Dictionary(grouping: events) { calendar.startOfDay(for: $0.date) }
        let start = calendar.startOfDay(for: today)
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("未来 7 天")
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if !events.isEmpty {
                        Text(LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", charges, trials))
                            .font(.footnote)
                            .foregroundColor(LedgerPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Button { onTimeline(start) } label: {
                    Image(systemName: "calendar")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .foregroundColor(LedgerPalette.accent)
                        .background(Circle().fill(LedgerPalette.panel))
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityLabel(Text("查看日历"))
            }

            VStack(spacing: 0) {
                if sizeCategory.isAccessibilityCategory {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 0)], spacing: 8) {
                        ForEach(dates, id: \.self) { date in
                            dateLink(date, today: date == start, events: byDay[date] ?? [], calendar: calendar)
                        }
                    }
                } else {
                    HStack(spacing: 0) {
                        ForEach(dates, id: \.self) { date in
                            dateLink(date, today: date == start, events: byDay[date] ?? [], calendar: calendar)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Divider().padding(.vertical, 10).accessibilityHidden(true)
                    if events.isEmpty {
                        Text("没有计划扣费或试用结束。")
                            .font(.subheadline)
                            .foregroundColor(LedgerPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(events.prefix(eventLimit)) { event in
                            scheduleEvent(event, balance: report.upcomingBalances[event.id]?.amount,
                                          currency: currency, calendar: calendar)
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
                }
                .padding(.horizontal, 14)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 23, style: .continuous).fill(LedgerPalette.panel))
        }
    }

    private func dateLink(_ date: Date, today: Bool, events: [LedgerCalendarEvent], calendar: Calendar) -> some View {
        let charges = events.filter { $0.kind == .charge }.count
        let trials = events.count - charges
        let weekday = calendar.component(.weekday, from: date)
        let day = calendar.component(.day, from: date)
        return Button { onTimeline(date) } label: {
            VStack(spacing: 5) {
                Text(calendar.veryShortStandaloneWeekdaySymbols[weekday - 1])
                    .font(.caption.weight(.medium))
                    .foregroundColor(LedgerPalette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text("\(day)")
                    .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundColor(today ? LedgerPalette.heroForeground : LedgerPalette.ink)
                    .frame(minWidth: 33, minHeight: 33)
                    .background(Circle().fill(today ? LedgerPalette.heroBackground : Color.clear))
                HStack(spacing: 3) {
                    if charges > 0 { Circle().fill(LedgerPalette.accent).frame(width: 5, height: 5) }
                    if trials > 0 { Circle().fill(LedgerPalette.warning).frame(width: 5, height: 5) }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(LedgerLocalization.date(date, dateStyle: .full)))
        .accessibilityValue(Text(LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", charges, trials)))
        .accessibilityHint(Text("查看日历"))
    }

    private func scheduleEvent(_ event: LedgerCalendarEvent, balance: Decimal?, currency: String, calendar: Calendar) -> some View {
        let item = event.subscription
        let state = LedgerAnalytics.lifecycleState(for: item, in: snapshot, on: today, calendar: calendar)
        let presentation = SubscriptionPresentation(state: state, today: today, calendar: calendar)
        let isCharge = event.kind == .charge
        let value = Text(isCharge ? money(balance ?? item.amount, currency: currency) : LedgerLocalization.text("试用结束"))
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundColor(isCharge ? LedgerPalette.ink : LedgerPalette.warning)
            .multilineTextAlignment(sizeCategory.isAccessibilityCategory ? .leading : .trailing)

        return Button { onTimeline(event.date) } label: {
            HStack(spacing: 11) {
                if !sizeCategory.isAccessibilityCategory {
                    Image(systemName: item.category.symbol)
                        .foregroundColor(isCharge ? LedgerPalette.accent : LedgerPalette.warning)
                        .frame(width: 38, height: 38)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isCharge ? LedgerPalette.accentFill : LedgerPalette.warning.opacity(0.12)))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
                    Text(dayTitle(event.date, calendar: calendar))
                        .font(.footnote)
                        .foregroundColor(LedgerPalette.muted)
                    if presentation.needsAttention {
                        Label(LedgerLocalization.format("当前 · %@", presentation.status), systemImage: presentation.symbol)
                            .font(.caption)
                            .foregroundColor(presentation.attentionColor)
                    }
                    if sizeCategory.isAccessibilityCategory { value }
                }
                Spacer(minLength: 0)
                if !sizeCategory.isAccessibilityCategory {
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
}

// One static path keeps the fine print independent of the refresh rate.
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
                .accessibilityLabel(Text("\(trendTitle(point.date, calendar: calendar)) · \(trendValue(point, currency: currency))"))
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

private func trendValue(_ point: FinanceTrendPoint, currency: String) -> String {
    point.net.map { money($0, currency: currency) } ?? LedgerLocalization.text("暂无记录")
}

private extension View {
    func financePanel() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.ink)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LedgerPalette.panel))
    }
}
