import Combine
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum LedgerPalette {
    #if os(macOS)
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let ink = Color(nsColor: .labelColor)
    static let muted = Color(nsColor: .secondaryLabelColor)
    static let accent = Color.accentColor
    static let divider = Color(nsColor: .separatorColor).opacity(0.65)
    #else
    static let canvas = Color(UIColor.systemGroupedBackground)
    static let panel = Color(UIColor.secondarySystemGroupedBackground)
    static let ink = Color(UIColor.label)
    static let muted = Color(UIColor.secondaryLabel)
    static let accent = Color(UIColor.systemIndigo)
    static let divider = Color(UIColor.separator).opacity(0.48)
    #endif
    static let accentFill = adaptive(0xEEEFFA, 0x2D2C43)
    static let warning = adaptive(0x9A3B23, 0xFFB49E)
    static let heroBackground = adaptive(0x303358, 0x393B66)
    static let heroForeground = rgb(0xF7F7FF)

    static func rgb(_ value: UInt32) -> Color {
        let components = channels(value)
        return Color(red: Double(components.0), green: Double(components.1), blue: Double(components.2))
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let useDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let (red, green, blue) = channels(useDark ? dark : light)
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        })
        #else
        Color(UIColor { traits in
            let (red, green, blue) = channels(traits.userInterfaceStyle == .dark ? dark : light)
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        })
        #endif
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
    var onShowAll: (() -> Void)? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var today = Date()
    @State private var forecastDays = 30
    @State private var reportCurrency: String?
    @ScaledMetric(relativeTo: .largeTitle) private var heroNumberSize: CGFloat = 43

    var body: some View {
        GeometryReader { geometry in
            dashboard(wide: geometry.size.width >= 760 && !sizeCategory.isAccessibilityCategory)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in
            today = Date()
        }
    }

    private func dashboard(wide: Bool) -> some View {
        let calendar = LedgerCalendar.current
        let forecastEnd = calendar.date(byAdding: .day, value: forecastDays - 1, to: today) ?? today
        let totals = LedgerAnalytics.totals(snapshot)
        let spending = totals.filter { $0.monthly != 0 || $0.yearly != 0 }
        let charges = LedgerAnalytics.renewals(snapshot, from: today, through: forecastEnd, calendar: calendar)
        let forecast = LedgerAnalytics.expenses(for: charges)
        let monthCharges = currentMonthCharges(on: today, calendar: calendar)
        let monthForecast = LedgerAnalytics.expenses(for: monthCharges)
        let upcoming = Array(LedgerAnalytics.upcoming(snapshot, on: today, calendar: calendar).prefix(6))
        let trials = LedgerTrialEnd.upcoming(in: snapshot, on: today, calendar: calendar)

        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                LedgerScreenHeader(title: LedgerLocalization.text("支出分析"), onAdd: onAdd)

                if wide {
                    HStack(alignment: .top, spacing: 18) {
                        spendingCard(spending)
                            .frame(maxWidth: .infinity)
                        VStack(spacing: 18) {
                            forecastCard(forecast, count: charges.count)
                            budgetCard(monthForecast)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    spendingCard(spending)
                    forecastCard(forecast, count: charges.count)
                }

                upcomingSection(upcoming, today: today)
                trialSection(trials)

                if !wide {
                    budgetCard(monthForecast)
                }

                categoryReport(monthCharges, currencyTotals: monthForecast)
            }
            .frame(maxWidth: 1040)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private func currentMonthCharges(on date: Date, calendar: Calendar) -> [UpcomingRenewal] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end) else { return [] }

        return LedgerAnalytics.renewals(snapshot, from: month.start, through: lastDay, calendar: calendar)
    }

    private func spendingCard(_ totals: [CurrencyTotals]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("月均支出", systemImage: "creditcard")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if let featured = totals.first(where: { $0.currencyCode == "CNY" }) ?? totals.first {
                VStack(alignment: .leading, spacing: 6) {
                    Text(featured.currencyCode)
                        .font(.caption.weight(.semibold))
                        .tracking(1.2)
                    Text(LedgerFormatting.amount(featured.monthly, currencyCode: featured.currencyCode))
                        .font(.system(size: heroNumberSize, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.5)
                        .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
                }
                .accessibilityElement(children: .combine)

                Rectangle()
                    .fill(LedgerPalette.heroForeground.opacity(0.23))
                    .frame(height: 1)
                    .accessibilityHidden(true)

                LedgerMetric(label: LedgerLocalization.text("年均支出"), value: LedgerFormatting.amount(featured.yearly, currencyCode: featured.currencyCode), muted: LedgerPalette.heroForeground.opacity(0.81))

                ForEach(totals.filter { $0.id != featured.id }) { total in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(total.currencyCode)
                            .font(.subheadline.weight(.semibold))
                        LedgerMetric(label: LedgerLocalization.text("月均支出"), value: LedgerFormatting.amount(total.monthly, currencyCode: total.currencyCode), muted: LedgerPalette.heroForeground.opacity(0.81))
                        LedgerMetric(label: LedgerLocalization.text("年均支出"), value: LedgerFormatting.amount(total.yearly, currencyCode: total.currencyCode), muted: LedgerPalette.heroForeground.opacity(0.81))
                    }
                    .accessibilityElement(children: .combine)
                }

                Text("按有效的定期订阅估算")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.heroForeground.opacity(0.81))
            } else {
                Text("暂无定期支出")
                    .font(.title2.weight(.semibold))
                Text("添加定期订阅后，即可查看月均和年均支出。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.heroForeground.opacity(0.81))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundColor(LedgerPalette.heroForeground)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(
                    gradient: Gradient(colors: [LedgerPalette.heroBackground, LedgerPalette.rgb(0x24243F)]),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
        )
    }

    private func forecastCard(_ forecast: [String: Decimal], count: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("续费预测", systemImage: "calendar")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            Menu {
                ForEach([7, 14, 30, 90], id: \.self) { days in
                    Button {
                        forecastDays = days
                    } label: {
                        if forecastDays == days {
                            Label(LedgerLocalization.format("未来 %lld 天", days), systemImage: "checkmark")
                        } else {
                            Text(LedgerLocalization.format("未来 %lld 天", days))
                        }
                    }
                }
            } label: {
                LedgerMenuLabel(title: LedgerLocalization.format("未来 %lld 天", forecastDays))
            }
            .accessibilityLabel(Text("预测范围"))
            .accessibilityValue(Text(LedgerLocalization.format("未来 %lld 天", forecastDays)))

            Text(count == 0 ? LedgerLocalization.text("没有计划扣费") : LedgerLocalization.format("预计扣费 %lld 笔", count))
                .font(.subheadline)
                .foregroundColor(LedgerPalette.muted)

            ForEach(forecast.keys.sorted(), id: \.self) { code in
                LedgerMetric(label: code, value: LedgerFormatting.amount(forecast[code, default: 0], currencyCode: code), muted: LedgerPalette.muted)
            }
        }
        .ledgerPanel()
    }

    private func budgetCard(_ forecast: [String: Decimal]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("每月预算", systemImage: "chart.bar")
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
                Divider().accessibilityHidden(true)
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
                totals[subscription.category, default: 0] += subscription.amount
            }
        }
        let categories = totals.keys.sorted { first, second in
            let firstAmount = totals[first, default: 0]
            let secondAmount = totals[second, default: 0]
            if firstAmount != secondAmount { return firstAmount > secondAmount }
            return first.title.localizedStandardCompare(second.title) == .orderedAscending
        }

        return ForEach(categories, id: \.self) { category in
            LedgerMetric(
                label: category.title,
                value: LedgerFormatting.amount(totals[category, default: 0], currencyCode: currency),
                muted: LedgerPalette.muted
            )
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

            if trials.isEmpty {
                LedgerEmptyState(symbol: "clock", title: LedgerLocalization.text("暂无即将到期的试用"), message: LedgerLocalization.text("有效订阅的试用到期日会显示在这里。"))
            } else {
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
            .frame(maxWidth: 1040)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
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
                && (cycle == nil || subscription.cycle == cycle)
                && (currency == nil || subscription.currencyCode == currency)
                && (kind?.matches(subscription) ?? true)
                && matchesSearch(subscription, tokens: tokens)
        }
        .sorted { first, second in
            sort.precedes(first, second, renewals: renewals)
        }
    }

    private func matchesSearch(_ subscription: Subscription, tokens: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }

        let fields = [
            subscription.name, subscription.notes, subscription.currencyCode, subscription.managementURL,
            subscription.planName ?? "", subscription.paymentMethod ?? "",
            subscription.category.title, subscription.category.rawValue,
            subscription.status.title, subscription.status.rawValue,
            subscription.cycle.title, subscription.cycle.rawValue,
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

    func precedes(_ first: Subscription, _ second: Subscription, renewals: [UUID: UpcomingRenewal]) -> Bool {
        switch self {
        case .nextCharge:
            let firstDate = renewals[first.id]?.date ?? .distantFuture
            let secondDate = renewals[second.id]?.date ?? .distantFuture
            if firstDate != secondDate { return firstDate < secondDate }
        case .name:
            break
        case .amount:
            if first.currencyCode != second.currencyCode { return first.currencyCode < second.currencyCode }
            if first.amount != second.amount { return first.amount > second.amount }
        }
        let names = first.name.localizedStandardCompare(second.name)
        if names != .orderedSame { return names == .orderedAscending }
        return first.id.uuidString < second.id.uuidString
    }
}

private struct LedgerScreenHeader: View {
    let title: String
    let onAdd: () -> Void

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 12) {
                    heading
                    addButton
                }
            } else {
                HStack(spacing: 12) {
                    heading
                    Spacer(minLength: 0)
                    addButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            Label("添加订阅", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .foregroundColor(LedgerPalette.heroForeground)
                .background(Capsule().fill(LedgerPalette.heroBackground))
        }
        .buttonStyle(PlainButtonStyle())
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
        let fill = fraction

        return VStack(alignment: .leading, spacing: 8) {
            LedgerMetric(label: currencyCode, value: "\(estimated) / \(budget)", muted: LedgerPalette.muted)

            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(LedgerPalette.divider)
                    if fill > 0 && width > 0 {
                        Capsule().fill(isOver ? LedgerPalette.warning : LedgerPalette.accent)
                            .frame(width: min(width, max(1, width * fill)))
                    }
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)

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
        let amount = LedgerFormatting.amount(subscription.amount, currencyCode: subscription.currencyCode)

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
        let details = "\(subscription.category.title) · \(subscription.cycle.title) · \(subscription.currencyCode)"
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
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: renewal.date)).day ?? 0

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
