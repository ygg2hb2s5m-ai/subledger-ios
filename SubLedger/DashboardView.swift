import Combine
import SwiftUI
import UIKit

enum LedgerPalette {
    static let canvas = adaptive(0xF2F3F6, 0x101115)
    static let panel = adaptive(0xFFFFFF, 0x1C1D23)
    static let ink = adaptive(0x1A1A21, 0xFAFAFA)
    static let divider = Color(UIColor.separator).opacity(0.48)
    static let muted = adaptive(0x62646F, 0xA3A3B2)
    static let accent = adaptive(0x3B4767, 0xD0DBFF)
    static let accentFill = adaptive(0xE7EAF5, 0x303448)
    static let warning = adaptive(0x964520, 0xFFB181)
    static let heroBackground = adaptive(0x212539, 0x47516C)
    static let heroForeground = rgb(0xFAFAFF)

    static func rgb(_ value: UInt32) -> Color {
        let components = channels(value)
        return Color(red: Double(components.0), green: Double(components.1), blue: Double(components.2))
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let (red, green, blue) = channels(traits.userInterfaceStyle == .dark ? dark : light)
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        })
    }

    private static func channels(_ value: UInt32) -> (CGFloat, CGFloat, CGFloat) {
        (
            CGFloat((value >> 16) & 255) / 255,
            CGFloat((value >> 8) & 255) / 255,
            CGFloat(value & 255) / 255
        )
    }
}

extension LayoutDirection {
    var ledgerBackChevron: String { self == .rightToLeft ? "chevron.right" : "chevron.left" }
    var ledgerForwardChevron: String { self == .rightToLeft ? "chevron.left" : "chevron.right" }
}

struct DashboardView: View {
    let snapshot: LedgerSnapshot
    let onAdd: () -> Void
    let onEdit: (Subscription) -> Void
    let onYearOrbit: () -> Void
    let onAnnual: () -> Void
    let onFuture: () -> Void
    var onShowAll: (() -> Void)? = nil

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var today = Date()
    @State private var reportCurrency: String?

    var body: some View {
        dashboard
            .background(LedgerCanvas().ignoresSafeArea())
            .onAppear { today = Date() }
            .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
    }

    private var dashboard: some View {
        let calendar = LedgerCalendar.current
        let firstDay = calendar.startOfDay(for: today)
        let month = calendar.dateInterval(of: .month, for: firstDay)
        let lastDay = calendar.date(byAdding: .day, value: LedgerForecastCard.longestRange - 1, to: firstDay) ?? firstDay
        // Use the same projected occurrences for this month's categories, budgets and the forward view.
        let charges = LedgerAnalytics.renewals(snapshot, from: month?.start ?? firstDay, through: lastDay, calendar: calendar)
        let monthCharges = charges.filter { $0.date < (month?.end ?? firstDay) }
        let monthForecast = LedgerAnalytics.expenses(for: monthCharges)
        let spending = LedgerAnalytics.totals(snapshot, on: firstDay, calendar: calendar).filter { $0.yearly != 0 }
        let upcoming = Array(LedgerAnalytics.upcoming(snapshot, on: firstDay, calendar: calendar).prefix(6))
        let trials = LedgerTrialEnd.upcoming(in: snapshot, on: firstDay, calendar: calendar)

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LedgerScreenHeader(title: LedgerLocalization.text("支出分析"), onAdd: onAdd, onYearOrbit: onYearOrbit)

                AnalysisDestinations(onAnnual: onAnnual, onFuture: onFuture)
                if snapshot.subscriptions.isEmpty && snapshot.budgets.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        LedgerSectionHeader(title: LedgerLocalization.text("开始记录订阅"),
                                            actionTitle: LedgerLocalization.text("查看全部"), action: onShowAll)
                        Text("添加订阅后，可查看预计扣费和最近的续费安排。")
                            .font(.subheadline)
                            .foregroundColor(LedgerPalette.muted)
                    }
                    .ledgerPanel()
                } else {
                    LedgerForecastCard(snapshot: snapshot, charges: charges.filter { $0.date >= firstDay },
                                       firstDay: firstDay, calendar: calendar, onEdit: onEdit)
                    categoryReport(monthCharges, currencyTotals: monthForecast)
                    budgetCard(monthForecast)
                    spendingCard(spending)
                    upcomingSection(upcoming, today: today)
                    if !trials.isEmpty { trialSection(trials) }
                }
            }
            .frame(maxWidth: 580)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private func spendingCard(_ totals: [CurrencyTotals]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("定期扣费", systemImage: "repeat")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if totals.isEmpty {
                Text("添加定期订阅后，即可查看月均和年均支出。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(totals) { total in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(total.currencyCode)
                            .font(.caption.weight(.bold))
                            .foregroundColor(LedgerPalette.accent)
                        LedgerMetric(label: LedgerLocalization.text("月均支出"),
                                     value: LedgerFormatting.amount(total.monthly, currencyCode: total.currencyCode),
                                     muted: LedgerPalette.muted)
                        LedgerMetric(label: LedgerLocalization.text("年均支出"),
                                     value: LedgerFormatting.amount(total.yearly, currencyCode: total.currencyCode),
                                     muted: LedgerPalette.muted)
                    }
                    .accessibilityElement(children: .combine)
                }

                Text("按有效的定期订阅估算")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
            }
        }
        .ledgerPanel()
    }

    private func budgetCard(_ forecast: [String: Decimal]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("每月预算", systemImage: "target")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if snapshot.budgets.isEmpty {
                Text("可在设置中按币种添加预算。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("本月预计扣费 / 预算")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
            }

            ForEach(snapshot.budgets.keys.sorted(), id: \.self) { code in
                if let limit = snapshot.budgets[code] {
                    LedgerBudgetRow(currencyCode: code, forecast: forecast[code, default: 0], limit: limit)
                }
            }
        }
        .ledgerPanel()
    }

    private func categoryReport(_ charges: [UpcomingRenewal], currencyTotals: [String: Decimal]) -> some View {
        let currencies = currencyTotals.keys.sorted()
        let currency = currencies.first { $0 == reportCurrency }
            ?? currencies.first { $0 == Locale.current.currencyCode }
            ?? currencies.first { $0 == "CNY" }
            ?? currencies.first

        return VStack(alignment: .leading, spacing: 14) {
            Label("本月分类支出", systemImage: "chart.bar")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if let currency = currency {
                if currencies.count > 1 {
                    Menu {
                        ForEach(currencies, id: \.self) { code in
                            Button {
                                reportCurrency = code
                            } label: {
                                if code == currency {
                                    Label(code, systemImage: "checkmark")
                                } else {
                                    Text(code)
                                }
                            }
                        }
                    } label: {
                        LedgerMenuLabel(title: currency)
                    }
                    .accessibilityLabel(Text("分类支出币种"))
                    .accessibilityValue(Text(currency))
                }

                LedgerMetric(
                    label: LedgerLocalization.format("预计扣费合计（%@）", currency),
                    value: LedgerFormatting.amount(currencyTotals[currency, default: 0], currencyCode: currency),
                    muted: LedgerPalette.muted
                )
                categoryRows(charges, currency: currency)
            } else {
                Text("本月没有预计扣费。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
            }
        }
        .ledgerPanel()
    }

    private func categoryRows(_ charges: [UpcomingRenewal], currency: String) -> some View {
        let totals = charges.reduce(into: [SubscriptionCategory: Decimal]()) { totals, charge in
            let subscription = charge.subscription
            if subscription.currencyCode == currency {
                totals[subscription.category, default: 0] += charge.planAmount
            }
        }
        let categories = totals.keys.sorted { first, second in
            let firstAmount = totals[first, default: 0]
            let secondAmount = totals[second, default: 0]
            if firstAmount != secondAmount { return firstAmount > secondAmount }
            return first.title.localizedStandardCompare(second.title) == .orderedAscending
        }

        let total = totals.values.reduce(Decimal.zero, +)
        let percent = NumberFormatter()
        percent.locale = LedgerLocalization.locale
        percent.numberStyle = .percent
        percent.maximumFractionDigits = 1

        return ForEach(categories, id: \.self) { category in
            let amount = totals[category, default: 0]
            let fraction = total > 0 ? amount / total : 0
            let share = percent.string(from: NSDecimalNumber(decimal: fraction)) ?? ""
            VStack(alignment: .leading, spacing: 7) {
                LedgerMetric(label: total > 0 ? "\(category.title) · \(share)" : category.title,
                             value: LedgerFormatting.amount(amount, currencyCode: currency),
                             muted: LedgerPalette.ink)
                if total > 0 {
                    LedgerShareBar(fraction: CGFloat(NSDecimalNumber(decimal: fraction).doubleValue),
                                   color: LedgerPalette.accent)
                }
            }
        }
    }

    private func upcomingSection(_ upcoming: [UpcomingRenewal], today: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LedgerSectionHeader(title: LedgerLocalization.text("即将续费"), actionTitle: LedgerLocalization.text("查看全部"), action: onShowAll)

            if upcoming.isEmpty {
                LedgerEmptyState(symbol: "calendar", title: LedgerLocalization.text("没有待续费的订阅"), message: LedgerLocalization.text("有效订阅的下次扣费会显示在这里。"))
            } else {
                VStack(spacing: 0) {
                    ForEach(upcoming) { renewal in
                        if renewal.id != upcoming.first?.id {
                            Divider()
                                .background(LedgerPalette.divider)
                                .padding(.horizontal, 16)
                        }

                        LedgerSubscriptionRow(subscription: renewal.subscription, renewal: renewal, today: today) {
                            onEdit(renewal.subscription)
                        }
                    }
                }
                .ledgerPanel(padding: 0)
            }
        }
    }

    private func trialSection(_ trials: [LedgerTrialEnd]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("未来 30 天试用到期")
                .font(.title2.weight(.bold))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)

            LazyVStack(spacing: 0) {
                ForEach(trials) { trial in
                    if trial.id != trials.first?.id {
                        Divider()
                            .background(LedgerPalette.divider)
                            .padding(.horizontal, 16)
                    }
                    trialRow(trial)
                }
            }
            .ledgerPanel(padding: 0)
        }
    }

    private func trialRow(_ trial: LedgerTrialEnd) -> some View {
        let date = LedgerLocalization.date(trial.date)

        return Button {
            onEdit(trial.subscription)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(trial.subscription.name)
                        .font(.body.weight(.semibold))
                        .foregroundColor(LedgerPalette.ink)
                    Text(date)
                        .font(.subheadline)
                        .foregroundColor(LedgerPalette.muted)
                }
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(LedgerLocalization.format("%@，%@ 试用到期", trial.subscription.name, date)))
    }
}

private struct LedgerForecastCard: View {
    static let longestRange = 90

    let snapshot: LedgerSnapshot
    let charges: [UpcomingRenewal]
    let firstDay: Date
    let calendar: Calendar
    let onEdit: (Subscription) -> Void

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var forecastDays = 30
    @State private var selectedCurrency: String?
    @State private var visibleCount = 6
    @State private var showsCharges = false
    @State private var showsSavings = false
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 42

    var body: some View {
        let lastDay = calendar.date(byAdding: .day, value: forecastDays - 1, to: firstDay) ?? firstDay
        let scheduled = charges.filter { $0.date <= lastDay }
        let totals = LedgerAnalytics.expenses(for: scheduled)
        let currencies = Set(charges.map(\.subscription.currencyCode)).sorted()
        let available = totals.keys.sorted()
        let currency = currencies.first { $0 == selectedCurrency }
            ?? available.first { $0 == Locale.current.currencyCode }
            ?? available.first { $0 == "CNY" }
            ?? available.first
            ?? currencies.first
        let selected = scheduled.filter { $0.subscription.currencyCode == currency }

        return VStack(alignment: .leading, spacing: 12) {
            Text("续费预测")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 6) {
                    rangeMenu(currency: currency)
                    currencyControl(currency, currencies: currencies, totals: totals)
                }
            } else {
                HStack(spacing: 8) {
                    rangeMenu(currency: currency)
                    Spacer(minLength: 0)
                    currencyControl(currency, currencies: currencies, totals: totals)
                }
            }

            if let currency = currency, let amount = totals[currency] {
                Text(LedgerFormatting.amount(amount, currencyCode: currency))
                    .font(.system(size: numberSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                    .minimumScaleFactor(0.5)
                    .fixedSize(horizontal: false, vertical: true)

                dailyBars(selected, lastDay: lastDay)
                chargeDetails(selected)
            } else {
                Text("没有计划扣费")
                    .font(.title3.weight(.semibold))
                    .padding(.vertical, 8)
            }

            if snapshot.subscriptions.contains(where: { $0.cycle != .once }) {
                Button { showsSavings = true } label: {
                    Label("节省预览", systemImage: "leaf.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.heroBackground)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Capsule().fill(LedgerPalette.heroForeground))
                }
                .buttonStyle(LedgerCapsulePressStyle())
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundColor(LedgerPalette.heroForeground)
        .accentColor(LedgerPalette.heroForeground)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(LedgerPalette.heroBackground))
        .sheet(isPresented: $showsSavings) {
            LedgerSavingsPreview(
                options: LedgerAnalytics.savingsOptions(snapshot, on: firstDay, calendar: calendar),
                report: LedgerAnalytics.financeOverview(snapshot, on: firstDay, calendar: calendar),
                budgets: snapshot.budgets, preferredCurrency: currency
            )
        }
        #if DEBUG
        .ledgerSmokeVisibility(verifiesSavingsPreview) {
            DispatchQueue.main.async { showsSavings = true }
        }
        #endif
    }

    private func rangeMenu(currency: String?) -> some View {
        let title = LedgerLocalization.format("未来 %lld 天", forecastDays)
        return Menu {
            ForEach([7, 14, 30, Self.longestRange], id: \.self) { days in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        forecastDays = days
                        selectedCurrency = currency
                        visibleCount = 6
                    }
                } label: {
                    if forecastDays == days {
                        Label(LedgerLocalization.format("未来 %lld 天", days), systemImage: "checkmark")
                    } else {
                        Text(LedgerLocalization.format("未来 %lld 天", days))
                    }
                }
            }
        } label: {
            menuLabel(title)
        }
        .accessibilityLabel(Text("预测范围"))
        .accessibilityValue(Text(title))
    }

    @ViewBuilder
    private func currencyControl(_ currency: String?, currencies: [String], totals: [String: Decimal]) -> some View {
        if let currency = currency {
            if currencies.count == 1 {
                Text(currency)
                    .font(.subheadline.weight(.semibold))
            } else {
                Menu {
                    ForEach(currencies, id: \.self) { code in
                        let amount = LedgerFormatting.amount(totals[code, default: 0], currencyCode: code)
                        let title = "\(code) · \(amount)"
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                selectedCurrency = code
                                visibleCount = 6
                            }
                        } label: {
                            if code == currency { Label(title, systemImage: "checkmark") }
                            else { Text(title) }
                        }
                    }
                } label: {
                    menuLabel(currency)
                }
                .accessibilityLabel(Text("统计币种"))
                .accessibilityValue(Text(currency))
            }
        }
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 13)
        .frame(minHeight: 44)
        .background(Capsule().fill(LedgerPalette.heroForeground.opacity(0.14)))
    }

    private func dailyBars(_ charges: [UpcomingRenewal], lastDay: Date) -> some View {
        let byDay = charges.reduce(into: [Date: Decimal]()) { sums, charge in
            sums[calendar.startOfDay(for: charge.date), default: 0] += charge.planAmount
        }
        let peak = byDay.values.max() ?? 0
        let days = (0..<forecastDays).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: firstDay).map { calendar.startOfDay(for: $0) }
        }

        return VStack(spacing: 7) {
            HStack(alignment: .bottom, spacing: forecastDays > 30 ? 1 : 3) {
                ForEach(days, id: \.self) { day in
                    let amount = byDay[day, default: 0]
                    let share = peak > 0 ? CGFloat(NSDecimalNumber(decimal: amount / peak).doubleValue) : 0
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(LedgerPalette.heroForeground.opacity(amount > 0 ? 1 : 0.32))
                        .frame(minWidth: 0, maxWidth: 16)
                        .frame(height: amount > 0 ? max(6, 64 * share) : 3)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 64, alignment: .bottom)
            .accessibilityHidden(true)

            HStack {
                Text(LedgerLocalization.date(firstDay, template: "MMMd"))
                Spacer(minLength: 6)
                Text(LedgerLocalization.date(lastDay, template: "MMMd"))
            }
            .font(.caption.weight(.medium))
            .foregroundColor(LedgerPalette.heroForeground.opacity(0.83))
            .accessibilityElement(children: .combine)
        }
    }

    private func chargeDetails(_ charges: [UpcomingRenewal]) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    showsCharges.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(LedgerLocalization.format("预计扣费 %lld 笔", charges.count))
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: showsCharges ? "chevron.down" : layoutDirection.ledgerForwardChevron)
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .foregroundColor(LedgerPalette.heroForeground)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityAddTraits(showsCharges ? .isSelected : [])
            .accessibilityHint(showsCharges ? Text("关闭详情") : Text("查看全部"))

            if showsCharges {
                chargeRows(charges)
            }
        }
    }

    private func chargeRows(_ charges: [UpcomingRenewal]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(charges.prefix(visibleCount)) { charge in
                let subscription = charge.subscription
                Button {
                    onEdit(subscription)
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            LedgerMetric(label: subscription.name,
                                         value: LedgerFormatting.amount(charge.planAmount, currencyCode: subscription.currencyCode),
                                         muted: LedgerPalette.heroForeground)
                            Text(LedgerLocalization.date(charge.date, template: "EEEMMMd"))
                                .font(.caption)
                                .foregroundColor(LedgerPalette.heroForeground.opacity(0.82))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: layoutDirection.ledgerForwardChevron)
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityHint(Text("编辑订阅"))
            }
            if charges.count > visibleCount {
                Button {
                    visibleCount += 6
                } label: {
                    Text(LedgerLocalization.format("显示更多 · 还有 %lld 项", charges.count - visibleCount))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.heroForeground)
                        .frame(minHeight: 44)
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }
}

#if DEBUG
private var verifiesSavingsPreview: Bool {
    LedgerSimulatorSmoke.arguments.contains("--verify-smoke") && LedgerSimulatorSmoke.arguments.contains("--savings-smoke")
}
#endif

private struct LedgerSavingsPreview: View {
    let options: [LedgerSavingsOption]
    let report: LedgerFinanceOverview?
    let budgets: [String: Decimal]
    let preferredCurrency: String?

    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 38
    @State private var selectedCurrency: String?
    @State private var selectedIDs = Set<String>()

    var body: some View {
        let currencies = Set(options.map(\.currencyCode)).sorted()
        let currency = currencies.first { $0 == selectedCurrency }
            ?? currencies.first { $0 == preferredCurrency }
            ?? currencies.first { $0 == Locale.current.currencyCode }
            ?? currencies.first
        let rows = options.filter { $0.currencyCode == currency }
        let selected = rows.filter { selectedIDs.contains($0.id) }

        return LedgerSheetNavigation {
            Group {
                if let currency = currency {
                    worksheet(rows, selected: selected, currency: currency, currencies: currencies)
                } else {
                    LedgerEmptyState(symbol: "leaf", title: LedgerLocalization.text("暂无定期支出"),
                                     message: LedgerLocalization.text("没有计划扣费"))
                        .padding(20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LedgerPalette.canvas.ignoresSafeArea())
            .navigationTitle("节省预览")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            selectedIDs.subtract(rows.map(\.id))
                        }
                    }
                    .disabled(selected.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { presentationMode.wrappedValue.dismiss() }
                }
            }
            #if DEBUG
            .ledgerSmokeVisibility(verifiesSavingsPreview) {
                selectedIDs = Set(rows.prefix(2).map(\.id))
                DispatchQueue.main.async { LedgerSimulatorSmoke.mark("savings") }
            }
            #endif
        }
        .accentColor(LedgerPalette.accent)
    }

    private func worksheet(_ rows: [LedgerSavingsOption], selected: [LedgerSavingsOption],
                           currency: String, currencies: [String]) -> some View {
        let savings = selected.reduce(Decimal.zero) { $0 + $1.nextTwelveMonths }
        let thisMonth = selected.reduce(Decimal.zero) { $0 + $1.remainingMonth }
        return GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14,
                           pinnedViews: geometry.size.height > 530 && !sizeCategory.isAccessibilityCategory ? [.sectionHeaders] : []) {
                    Section(header: savingsHeader(savings, currency: currency, currencies: currencies)) {
                        if let report = report {
                            monthImpact(report, reduction: thisMonth,
                                        forecast: report.monthlyPlan(in: currency, excluding: selected), currency: currency)
                        }
                        Text("选择要停用的定期订阅，看看能省多少。不会更改订阅或取消续费。")
                            .font(.subheadline)
                            .foregroundColor(LedgerPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { option in
                                if option.id != rows.first?.id {
                                    Divider().padding(.horizontal, 16)
                                }
                                optionButton(option)
                            }
                        }
                        .ledgerPanel(padding: 0)
                    }
                }
                .frame(maxWidth: 580)
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func savingsHeader(_ savings: Decimal, currency: String, currencies: [String]) -> some View {
        let title = Text("未来 12 个月可节省")
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        let amount = Text(LedgerFormatting.amount(savings, currencyCode: currency))
            .font(.system(size: amountSize, weight: .semibold, design: .rounded).monospacedDigit())
            .minimumScaleFactor(0.45)
            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
            .fixedSize(horizontal: false, vertical: true)
        return VStack(alignment: .leading, spacing: 6) {
            if sizeCategory.isAccessibilityCategory {
                title
                currencyMenu(currency, currencies: currencies)
            } else {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 0)
                    currencyMenu(currency, currencies: currencies)
                }
            }
            if #available(iOS 17.0, *), !reduceMotion {
                amount.contentTransition(.numericText(value: NSDecimalNumber(decimal: savings).doubleValue))
            } else {
                amount
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .foregroundColor(LedgerPalette.heroForeground)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(LedgerPalette.heroBackground))
        .padding(.top, 12)
        .background(LedgerPalette.canvas)
        .onChange(of: savings) { value in
            let label = LedgerLocalization.text("未来 12 个月可节省")
            LedgerPlatform.announce("\(label) · \(LedgerFormatting.amount(value, currencyCode: currency))")
        }
    }

    @ViewBuilder
    private func currencyMenu(_ currency: String, currencies: [String]) -> some View {
        if currencies.count > 1 {
            Menu {
                ForEach(currencies, id: \.self) { code in
                    Button { selectedCurrency = code } label: {
                        if code == currency { Label(code, systemImage: "checkmark") }
                        else { Text(code) }
                    }
                }
            } label: {
                LedgerMenuLabel(title: currency)
            }
            .accessibilityLabel(Text("统计币种"))
            .accessibilityValue(Text(currency))
        } else {
            Text(currency).font(.caption.weight(.bold))
        }
    }

    private func monthImpact(_ report: LedgerFinanceOverview, reduction: Decimal, forecast: Decimal, currency: String) -> some View {
        let before = report.remainingMonth[currency, default: 0]
        let after = max(0, before - reduction)

        return VStack(alignment: .leading, spacing: 10) {
            LedgerMetric(label: LedgerLocalization.text("本月从今天起预计扣费"),
                         value: LedgerFormatting.amount(before, currencyCode: currency), muted: LedgerPalette.muted)
            LedgerMetric(label: LedgerLocalization.text("调整后本月待付"),
                         value: LedgerFormatting.amount(after, currencyCode: currency), muted: LedgerPalette.accent)
                .foregroundColor(LedgerPalette.accent)
            if let limit = budgets[currency] {
                Divider()
                Text("本月预计扣费 / 预算")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                LedgerBudgetRow(currencyCode: currency, forecast: forecast, limit: limit)
            }
        }
        .ledgerPanel()
    }

    private func optionButton(_ option: LedgerSavingsOption) -> some View {
        let isSelected = selectedIDs.contains(option.id)
        let amount = LedgerFormatting.amount(option.nextTwelveMonths, currencyCode: option.currencyCode)
        let date = LedgerLocalization.date(option.firstChargeDate, template: "MMMd")
        let count = LedgerLocalization.format("预计扣费 %lld 笔", option.chargeCount)
        return Button {
            if haptics { LedgerPlatform.selectionFeedback() }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                if isSelected { selectedIDs.remove(option.id) }
                else { selectedIDs.insert(option.id) }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundColor(isSelected ? LedgerPalette.accent : LedgerPalette.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    LedgerMetric(label: option.subscription.name, value: amount, muted: LedgerPalette.ink)
                    Text("\(date) · \(count)")
                        .font(.caption)
                        .foregroundColor(LedgerPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("\(option.subscription.name) · \(amount) · \(date) · \(count)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LedgerTrialEnd: Identifiable {
    var id: UUID { subscription.id }
    let subscription: Subscription
    let date: Date

    static func upcoming(in snapshot: LedgerSnapshot, on date: Date, calendar: Calendar) -> [LedgerTrialEnd] {
        let firstDay = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 30, to: firstDay) else { return [] }

        return snapshot.subscriptions.compactMap { subscription -> LedgerTrialEnd? in
            guard let trial = subscription.trialEnding(in: calendar), trial >= firstDay, trial < end,
                  subscription.shouldProjectTrial(trial, calendar: calendar) else { return nil }
            return LedgerTrialEnd(subscription: subscription, date: trial)
        }
        .sorted { first, second in
            if first.date != second.date { return first.date < second.date }
            let names = first.subscription.name.localizedStandardCompare(second.subscription.name)
            if names != .orderedSame { return names == .orderedAscending }
            return first.id.uuidString < second.id.uuidString
        }
    }
}

struct SubscriptionListView: View {
    let snapshot: LedgerSnapshot
    let onAdd: () -> Void
    let onEdit: (Subscription) -> Void

    @Environment(\.sizeCategory) private var sizeCategory
    @State private var query = ""
    @State private var status: SubscriptionStatus?
    @State private var category: SubscriptionCategory?
    @State private var cycle: BillingCycle?
    @State private var currency: String?
    @State private var kind: LedgerSubscriptionKind?
    @State private var sort = LedgerSubscriptionOrder.nextCharge
    @State private var today = Date()

    var body: some View {
        let renewals = Dictionary(uniqueKeysWithValues: LedgerAnalytics.upcoming(snapshot, on: today).map { ($0.subscription.id, $0) })
        let subscriptions = matchingSubscriptions(renewals: renewals)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LedgerScreenHeader(title: LedgerLocalization.text("全部订阅"), onAdd: onAdd)
                searchField
                filters
                resultControls(count: subscriptions.count)

                if subscriptions.isEmpty {
                    if snapshot.subscriptions.isEmpty {
                        LedgerEmptyState(symbol: "tray", title: LedgerLocalization.text("还没有订阅"), message: LedgerLocalization.text("添加第一个订阅，记录价格和下次扣费日期。"))
                    } else {
                        LedgerEmptyState(symbol: "magnifyingglass", title: LedgerLocalization.text("没有匹配的订阅"), message: LedgerLocalization.text("试试其他关键词，或清除筛选条件。"))
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(grouped(subscriptions)) { group in
                            if let currency = group.currency {
                                Text(currency)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(LedgerPalette.accent)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                                    .padding(.top, 12)
                                    .accessibilityAddTraits(.isHeader)
                            }

                            ForEach(group.subscriptions) { subscription in
                                if subscription.id != group.subscriptions.first?.id {
                                    Divider()
                                        .background(LedgerPalette.divider)
                                        .padding(.horizontal, 16)
                                }

                                LedgerSubscriptionRow(subscription: subscription, renewal: renewals[subscription.id], today: today) {
                                    onEdit(subscription)
                                }
                            }
                        }
                    }
                    .ledgerPanel(padding: 0)
                }
            }
            .frame(maxWidth: 580)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerCanvas().ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in
            today = Date()
        }
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(LedgerPalette.muted)
                .accessibilityHidden(true)

            TextField("搜索订阅", text: $query)
                .disableAutocorrection(true)
                .foregroundColor(LedgerPalette.ink)
                .accessibilityLabel(Text("搜索订阅"))
                .accessibilityHint(Text("可按名称、备注、分类、状态、周期、币种或管理网址查找。"))

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(LedgerPalette.muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("清除搜索"))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(minHeight: 48)
        .ledgerPanel(padding: 0)
    }

    private var filters: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 8) {
                    filterMenus
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterMenus
                    }
                }
            }
        }
    }

    @ViewBuilder private var filterMenus: some View {
        LedgerFilterMenu(title: LedgerLocalization.text("状态"), values: SubscriptionStatus.allCases, selected: $status, titleForValue: { $0.title })
        LedgerFilterMenu(title: LedgerLocalization.text("分类"), values: SubscriptionCategory.allCases, selected: $category, titleForValue: { $0.title })
        LedgerFilterMenu(title: LedgerLocalization.text("类型"), values: LedgerSubscriptionKind.allCases, selected: $kind, titleForValue: { $0.title })
        LedgerFilterMenu(title: LedgerLocalization.text("周期"), values: BillingCycle.allCases, selected: $cycle, titleForValue: { $0.title })
        LedgerFilterMenu(title: LedgerLocalization.text("币种"), values: currencies, selected: $currency, titleForValue: { $0 })
    }

    private func resultControls(count: Int) -> some View {
        let countLabel = Text(LedgerLocalization.format("共 %lld 项订阅", count))
            .font(.subheadline)
            .foregroundColor(LedgerPalette.muted)

        return VStack(alignment: .leading, spacing: 4) {
            if sizeCategory.isAccessibilityCategory {
                countLabel
                sortMenu
            } else {
                HStack(spacing: 10) {
                    countLabel
                    Spacer(minLength: 0)
                    sortMenu
                }
            }

            if !query.isEmpty || status != nil || category != nil || cycle != nil || currency != nil || kind != nil {
                Button("清除搜索和筛选", action: resetSearchAndFilters)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(minHeight: 44)
            }
        }
    }

    private func resetSearchAndFilters() {
        query = ""
        status = nil
        category = nil
        cycle = nil
        currency = nil
        kind = nil
    }

    private var currencies: [String] {
        Set(snapshot.subscriptions.map(\.currencyCode)).sorted()
    }

    private var sortMenu: some View {
        Menu {
            ForEach(LedgerSubscriptionOrder.allCases, id: \.self) { order in
                Button {
                    sort = order
                } label: {
                    if sort == order {
                        Label(order.title, systemImage: "checkmark")
                    } else {
                        Text(order.title)
                    }
                }
            }
        } label: {
            LedgerMenuLabel(title: sort.title)
        }
        .accessibilityLabel(Text("排序"))
        .accessibilityValue(Text(sort.title))
    }

    private func grouped(_ subscriptions: [Subscription]) -> [LedgerSubscriptionGroup] {
        guard sort == .amount else { return [LedgerSubscriptionGroup(currency: nil, subscriptions: subscriptions)] }
        let groups = Dictionary(grouping: subscriptions, by: \.currencyCode)
        return groups.keys.sorted().map { currency in
            LedgerSubscriptionGroup(currency: currency, subscriptions: groups[currency, default: []])
        }
    }

    private func matchingSubscriptions(renewals: [UUID: UpcomingRenewal]) -> [Subscription] {
        let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        return snapshot.subscriptions.filter { subscription in
            (status == nil || subscription.status == status)
                && (category == nil || subscription.category == category)
                && (cycle == nil || subscription.effectiveBillingCycle(on: today) == cycle)
                && (currency == nil || subscription.currencyCode == currency)
                && (kind?.matches(subscription) ?? true)
                && matchesSearch(subscription, tokens: tokens)
        }
        .sorted { first, second in
            sort.precedes(first, second, renewals: renewals, today: today)
        }
    }

    private func matchesSearch(_ subscription: Subscription, tokens: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }

        let fields = [
            subscription.name, subscription.notes, subscription.currencyCode, subscription.managementURL,
            subscription.planName ?? "", subscription.paymentMethod ?? "",
            subscription.category.title, subscription.category.rawValue,
            subscription.status.title, subscription.status.rawValue,
            subscription.billingCycleTitle, subscription.effectiveBillingCycle(on: today)?.rawValue ?? featureText("Custom schedule", "自定义周期"),
        ]
        return tokens.allSatisfy { token in
            fields.contains { $0.localizedStandardContains(token) }
        }
    }
}

private enum LedgerSubscriptionKind: CaseIterable {
    case trial, oneTime, recurring

    var title: String {
        switch self {
        case .trial: return LedgerLocalization.text("有试用日期")
        case .oneTime: return LedgerLocalization.text("一次性扣费")
        case .recurring: return LedgerLocalization.text("定期扣费")
        }
    }

    func matches(_ subscription: Subscription) -> Bool {
        switch self {
        case .trial: return subscription.trialEndDate != nil
        case .oneTime: return subscription.cycle == .once
        case .recurring: return subscription.cycle != .once
        }
    }
}

private struct LedgerSubscriptionGroup: Identifiable {
    let currency: String?
    let subscriptions: [Subscription]

    var id: String { currency ?? "" }
}

private enum LedgerSubscriptionOrder: CaseIterable {
    case nextCharge, name, amount

    var title: String {
        switch self {
        case .nextCharge: return LedgerLocalization.text("按下次扣费排序")
        case .name: return LedgerLocalization.text("按名称排序")
        case .amount: return LedgerLocalization.text("同币种金额从高到低")
        }
    }

    func precedes(_ first: Subscription, _ second: Subscription, renewals: [UUID: UpcomingRenewal], today: Date) -> Bool {
        switch self {
        case .nextCharge:
            let firstDate = renewals[first.id]?.date ?? .distantFuture
            let secondDate = renewals[second.id]?.date ?? .distantFuture
            if firstDate != secondDate { return firstDate < secondDate }
        case .name:
            break
        case .amount:
            if first.currencyCode != second.currencyCode { return first.currencyCode < second.currencyCode }
            let firstAmount = renewals[first.id]?.planAmount ?? first.price(on: today)
            let secondAmount = renewals[second.id]?.planAmount ?? second.price(on: today)
            if firstAmount != secondAmount { return firstAmount > secondAmount }
        }
        let names = first.name.localizedStandardCompare(second.name)
        if names != .orderedSame { return names == .orderedAscending }
        return first.id.uuidString < second.id.uuidString
    }
}

private struct LedgerScreenHeader: View {
    let title: String
    let onAdd: () -> Void
    var onYearOrbit: (() -> Void)? = nil

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 12) {
                    heading
                    tools
                }
            } else {
                HStack(spacing: 12) {
                    heading
                    Spacer(minLength: 0)
                    tools
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tools: some View {
        HStack(spacing: 9) {
            if let open = onYearOrbit {
                Button(action: open) {
                    Label("年轮", systemImage: "circle.grid.cross")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(LedgerPalette.accentFill))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(LedgerCapsulePressStyle())
            }
            addButton
        }
    }

    private var heading: some View {
        Text(title)
            .font(.largeTitle.weight(.bold))
            .foregroundColor(LedgerPalette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var addButton: some View {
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
}

private struct LedgerSectionHeader: View {
    let title: String
    let actionTitle: String
    let action: (() -> Void)?

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    actionButton
                }
            } else {
                HStack {
                    heading
                    Spacer(minLength: 10)
                    actionButton
                }
            }
        }
    }

    private var heading: some View {
        Text(title)
            .font(.title2.weight(.bold))
            .foregroundColor(LedgerPalette.ink)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var actionButton: some View {
        if let action = action {
            Button(action: action) {
                HStack(spacing: 5) {
                    Text(actionTitle)
                    Image(systemName: layoutDirection.ledgerForwardChevron)
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
        }
    }
}

private struct LedgerMenuLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundColor(LedgerPalette.accent)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Capsule().fill(LedgerPalette.accentFill))
    }
}

private struct LedgerMetric: View {
    let label: String
    let value: String
    let muted: Color

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 4) {
                    labelView
                    valueView
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    labelView
                    Spacer(minLength: 0)
                    valueView
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var labelView: some View {
        Text(label)
            .font(.subheadline)
            .foregroundColor(muted)
    }

    private var valueView: some View {
        Text(value)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct LedgerShareBar: View {
    let fraction: CGFloat
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(LedgerPalette.divider)
                if fraction > 0 && width > 0 {
                    Capsule()
                        .fill(color)
                        .frame(width: min(width, max(1, width * fraction)))
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct LedgerBudgetRow: View {
    let currencyCode: String
    let forecast: Decimal
    let limit: Decimal

    private var fraction: CGFloat {
        guard forecast > 0 else { return 0 }
        guard forecast < limit else { return 1 }
        return CGFloat(NSDecimalNumber(decimal: forecast / limit).doubleValue)
    }

    var body: some View {
        let estimated = LedgerFormatting.amount(forecast, currencyCode: currencyCode)
        let budget = LedgerFormatting.amount(limit, currencyCode: currencyCode)
        let balance = limit - forecast
        let isOver = balance < 0
        let difference = LedgerFormatting.amount(isOver ? -balance : balance, currencyCode: currencyCode)
        let balanceLabel = isOver ? LedgerLocalization.format("预计超预算 %@", difference) : LedgerLocalization.format("预计剩余 %@", difference)
        return VStack(alignment: .leading, spacing: 8) {
            LedgerMetric(label: currencyCode, value: "\(estimated) / \(budget)", muted: LedgerPalette.muted)

            LedgerShareBar(fraction: fraction, color: isOver ? LedgerPalette.warning : LedgerPalette.accent)

            Text(balanceLabel)
                .font(.footnote.weight(.semibold))
                .foregroundColor(isOver ? LedgerPalette.warning : LedgerPalette.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LedgerLocalization.format("%@，本月预计扣费 %@，预算 %@，%@", currencyCode, estimated, budget, balanceLabel)))
    }
}

private struct LedgerEmptyState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundColor(LedgerPalette.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundColor(LedgerPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .ledgerPanel()
    }
}

struct LedgerFilterMenu<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selected: Value?
    let titleForValue: (Value) -> String

    var body: some View {
        Menu {
            Button {
                selected = nil
            } label: {
                option(LedgerLocalization.text("全部"), isSelected: selected == nil)
            }

            ForEach(values, id: \.self) { value in
                Button {
                    selected = value
                } label: {
                    option(titleForValue(value), isSelected: selected == value)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selected.map(titleForValue) ?? title)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundColor(selected == nil ? LedgerPalette.muted : LedgerPalette.accent)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Capsule().fill(selected == nil ? LedgerPalette.panel : LedgerPalette.accentFill))
            .overlay(Capsule().strokeBorder(LedgerPalette.divider, lineWidth: 1))
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(selected.map(titleForValue) ?? LedgerLocalization.text("全部")))
    }

    @ViewBuilder private func option(_ name: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(name, systemImage: "checkmark")
        } else {
            Text(name)
        }
    }
}

private struct LedgerSubscriptionRow: View {
    let subscription: Subscription
    let renewal: UpcomingRenewal?
    let today: Date
    let onEdit: () -> Void

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 42

    var body: some View {
        let amount = LedgerFormatting.amount(renewal?.planAmount ?? subscription.price(on: today),
                                             currencyCode: subscription.currencyCode)

        return Button(action: onEdit) {
            Group {
                if sizeCategory.isAccessibilityCategory {
                    VStack(alignment: .leading, spacing: 10) {
                        identity
                        cost(amount, trailing: false)
                    }
                } else {
                    HStack(spacing: 12) {
                        identity
                        Spacer(minLength: 0)
                        cost(amount, trailing: true)
                            .layoutPriority(1)
                        Image(systemName: layoutDirection.ledgerForwardChevron)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LedgerPalette.muted)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("\(subscription.name)，\(classification)，\(amount)，\(dateLabel)"))
    }

    private var identity: some View {
        HStack(spacing: 12) {
            Image(systemName: subscription.category.symbol)
                .font(.body.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(width: min(iconSize, 64), height: min(iconSize, 64))
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LedgerPalette.accentFill))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(subscription.name)
                    .font(.body.weight(.semibold))
                    .foregroundColor(LedgerPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(classification)
                    .font(.caption)
                    .foregroundColor(LedgerPalette.muted)
            }
        }
    }

    private var classification: String {
        let details = "\(subscription.category.title) · \(subscription.billingCycleTitle) · \(subscription.currencyCode)"
        return subscription.isArchived ? LedgerLocalization.format("%@ · 已归档", details) : details
    }

    private func cost(_ amount: String, trailing: Bool) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 3) {
            Text(amount)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(LedgerPalette.ink)
                .multilineTextAlignment(trailing ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(dateLabel)
                .font(.caption)
                .foregroundColor(renewal?.isOverdue == true ? LedgerPalette.warning : LedgerPalette.muted)
                .multilineTextAlignment(trailing ? .trailing : .leading)
        }
    }

    private var dateLabel: String {
        guard let renewal = renewal else { return subscription.status.title }
        let calendar = LedgerCalendar.current
        guard let days = LedgerCalendar.civilDays(from: today, to: renewal.date, calendar: calendar) else {
            return LedgerLocalization.date(renewal.date)
        }

        if renewal.isOverdue { return LedgerLocalization.format("逾期 %lld 天", max(1, -days)) }
        if days == 0 { return LedgerLocalization.text("今天扣费") }
        if days == 1 { return LedgerLocalization.text("明天扣费") }
        if (2...6).contains(days) { return LedgerLocalization.format("%lld 天后扣费", days) }
        return LedgerLocalization.date(renewal.date)
    }
}

private extension View {
    func ledgerPanel(padding: CGFloat = 18) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.ink)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LedgerPalette.panel))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(LedgerPalette.divider, lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}
