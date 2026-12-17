import Combine
import SwiftUI

// Shared entry point on the Orbit deck and beside the Overview agenda.
struct RenewalMapButton: View {
    var compact = false
    let action: () -> Void
    @Environment(\.sizeCategory) private var sizeCategory

    private var iconOnly: Bool {
        compact && (sizeCategory.isAccessibilityCategory || [.extraLarge, .extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory))
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: 2.5, y: 12))
                        path.addLine(to: CGPoint(x: 10, y: 4))
                        path.addLine(to: CGPoint(x: 19, y: 8))
                    }
                    .stroke(lineWidth: 1.25)
                    Circle().frame(width: 5, height: 5).position(x: 2.5, y: 12)
                    Circle().frame(width: 6, height: 6).position(x: 10, y: 4)
                    Circle().frame(width: 4, height: 4).position(x: 19, y: 8)
                }
                .frame(width: 22, height: 16)
                .accessibilityHidden(true)
                if !iconOnly {
                    Text(compact ? LedgerLocalization.text("星图") : LedgerLocalization.text("未来 7 天"))
                        .font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundColor(LedgerPalette.accent)
            .padding(.horizontal, iconOnly ? 11 : 10).padding(.vertical, iconOnly ? 14 : 7)
            .background(Capsule().fill(LedgerPalette.accentFill))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text("续费星图"))
        .accessibilityValue(Text("未来 7 天"))
    }
}

struct RenewalMapView: View {
    let snapshot: LedgerSnapshot
    @State var annual = false
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Date()

    var body: some View {
        let calendar = LedgerCalendar.current
        let week = LedgerAnalytics.renewalWeek(snapshot, on: today, calendar: calendar)
        let year = annual ? LedgerAnalytics.renewalYear(snapshot, on: today, calendar: calendar) : nil
        return RenewalSheet(week: week, year: year, annual: $annual, calendar: calendar,
                            onCalendar: onCalendar, onSubscription: onSubscription)
            .id(calendar.startOfDay(for: today))
            .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
            .onChange(of: scenePhase) { if $0 == .active { today = Date() } }
    }
}

// Keep scrubbing state inside this view. Moving the light does not recompute
// billing schedules, refresh rates, or change the user's saved deck order.
private struct RenewalSheet: View {
    typealias Day = LedgerRenewalWeek.Day
    let week: LedgerRenewalWeek
    let year: LedgerRenewalYear?
    @Binding var annual: Bool
    let calendar: Calendar
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void

    @Environment(\.presentationMode) private var presentation
    @Environment(\.overviewCurrency) private var currency
    @EnvironmentObject private var rateBook: LedgerRateBook
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @State private var yearTurn = 0
    @State private var exclusions: Set<UUID> = []
    @State private var trialsOnly = false
    @Environment(\.layoutDirection) private var direction
    @AppStorage("cardHaptics") private var haptics = true
    @State private var selection: Date?
    @Namespace private var cursor

    private var visibleDays: [Day] {
        week.days.filter { day in selection.map { $0 == day.date } ?? !day.items.isEmpty }
    }

    private var isLarge: Bool {
        sizeCategory.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isLarge { controls }
            ScrollView {
                if isLarge { controls }
                VStack(alignment: .leading, spacing: 18) {
                    if let year = year {
                        YearOrbitView(year: year, calendar: calendar, turn: $yearTurn, exclusions: $exclusions,
                                      trialsOnly: $trialsOnly, onCalendar: onCalendar, onSubscription: onSubscription)
                    } else {
                        sky
                        if isLarge {
                            LazyVGrid(columns: [GridItem(sizeCategory.isAccessibilityCategory ? .flexible() : .adaptive(minimum: 110),
                                                        spacing: 8)], spacing: 8) {
                                ForEach(week.days) { day in
                                    dayButton(day, compact: false)
                                }
                            }
                        }
                        RenewalAgenda(days: visibleDays, annual: false, trialsOnly: $trialsOnly,
                                      onCalendar: onCalendar, onSubscription: onSubscription)
                        footnote
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(annual)
        }
        .foregroundColor(LedgerPalette.ink)
        .background(LedgerPalette.canvas.ignoresSafeArea())
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--week-smoke")) {
            if LedgerSimulatorSmoke.arguments.contains("--select-day-smoke") {
                if let day = week.days.first(where: { $0.chargeCount > 0 }) {
                    select(day.date)
                }
            } else {
                LedgerSimulatorSmoke.mark("renewal-map")
            }
        }
        .onChange(of: selection) { date in
            if LedgerSimulatorSmoke.arguments.contains("--select-day-smoke"),
               let date = date, visibleDays.count == 1, visibleDays.first?.date == date {
                LedgerSimulatorSmoke.mark("renewal-map", presentation: "day")
            }
        }
        #endif
    }

    @ViewBuilder private var controls: some View {
        header
        if isLarge {
            VStack(alignment: .leading, spacing: 6) {
                Button { annual.toggle() } label: {
                    HStack {
                        Text(annual ? LedgerLocalization.text("12 个月") : LedgerLocalization.text("未来 7 天"))
                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.left.arrow.right").accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityHint(Text(annual ? LedgerLocalization.text("未来 7 天") : LedgerLocalization.text("12 个月")))
                if !annual && selection != nil {
                    Button("全部") { select(nil) }.frame(minWidth: 44, minHeight: 44)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
        } else {
            Picker("续费星图", selection: $annual) {
                Text("未来 7 天").tag(false)
                Text("12 个月").tag(true)
            }
            .pickerStyle(SegmentedPickerStyle())
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("续费星图")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !isLarge && !annual && selection != nil {
                Button("全部") { select(nil) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            Button {
                if haptics { LedgerPlatform.selectionFeedback() }
                trialsOnly.toggle()
            } label: {
                Image(systemName: "hourglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(trialsOnly ? LedgerPalette.heroForeground : LedgerPalette.ink)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(trialsOnly ? LedgerPalette.heroBackground : LedgerPalette.divider))
                    .overlay(Group {
                        if differentiate && trialsOnly {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(LedgerPalette.ink)
                                .background(Circle().fill(LedgerPalette.canvas))
                        }
                    }, alignment: .bottomTrailing)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text("仅看试用结束"))
            .accessibilityAddTraits(trialsOnly ? .isSelected : [])
            Button { presentation.wrappedValue.dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(LedgerPalette.divider))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text("关闭"))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 10)
    }

    private func amount(_ totals: [String: Decimal]) -> String {
        RenewalMoney(rates: rateBook.rates, currency: currency).string(totals)
    }

    private var sky: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LedgerLocalization.format("未来 7 天待扣 · %@", currency))
                .font(.subheadline.weight(.medium)).foregroundColor(Color.white.opacity(0.86))
            Text(verbatim: amount(week.totals))
                .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.52)
                .lineLimit(isLarge ? nil : 1)
            Text(LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", week.chargeCount, week.trialCount))
                .font(.footnote.weight(.medium)).foregroundColor(Color.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 20)
        .padding(.top, 19)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .padding(.bottom, isLarge ? 32 : 135)
        .background(
            ZStack(alignment: .bottom) {
                LedgerPalette.rgb(0x040416)
                Image("WeekHorizon").resizable().frame(height: isLarge ? 155 : 245)
                    .overlay(isLarge ? Color.black.opacity(0.56) : Color.clear)
            }
            .accessibilityHidden(true)
        )
        .overlay(Group { if !isLarge { skyDays } }, alignment: .bottom)
        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
    }

    private var skyDays: some View {
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(week.days.enumerated()), id: \.element.date) { index, day in
                    // The illuminated limb in the print is a shallow parabola.
                    let x = (CGFloat(index) + 0.5) / 7 - 0.5
                    dayButton(day, compact: true)
                        .offset(y: 16 + 112 * x * x)
                }
            }
            // Include the offset date labels at both ends of the curve.
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { gesture in
                guard abs(gesture.translation.width) > abs(gesture.translation.height), geo.size.width > 0 else { return }
                let index = min(6, max(0, Int(gesture.location.x * 7 / geo.size.width)))
                let slot = direction == .rightToLeft ? 6 - index : index
                if week.days.indices.contains(slot) { select(week.days[slot].date) }
            })
        }
        .padding(.horizontal, 5)
        .frame(height: 126)
    }

    private func dayButton(_ day: Day, compact: Bool) -> some View {
        let selected = selection == day.date
        let count = LedgerLocalization.format("%lld 笔预计扣费 · %lld 项试用结束", day.chargeCount, day.trialCount)
        let label = LedgerLocalization.date(day.date, dateStyle: .full)
        return Button { select(selected ? nil : day.date) } label: {
            if compact {
                VStack(spacing: 3) {
                    DayLight(day: day, selected: selected)
                        .frame(width: 22, height: 22)
                    Text(LedgerLocalization.date(day.date, template: "EEEEE"))
                        .font(.caption.weight(.medium)).foregroundColor(.white.opacity(0.88))
                    // A localized date template can append a day unit (e.g. 日).
                    // Use the same localized number as Overview inside the cursor.
                    Text("\(calendar.component(.day, from: day.date))")
                        .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundColor(selected ? LedgerPalette.rgb(0x151321) : .white)
                        .frame(width: 32, height: 32)
                        .background(
                            Group {
                                if selected {
                                    Circle().fill(LedgerPalette.rgb(0xFFE3AB))
                                        .matchedGeometryEffect(id: "selectedDay", in: cursor)
                                }
                            }
                        )
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            } else {
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.caption).accessibilityHidden(true)
                        Text(LedgerLocalization.date(day.date, template: "MMMdEEE"))
                            .font(.body.weight(.medium))
                    }
                    if sizeCategory.isAccessibilityCategory {
                        Text(count).font(.footnote)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8).padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundColor(selected ? LedgerPalette.heroForeground : LedgerPalette.ink)
                .background(RoundedRectangle(cornerRadius: 15)
                    .fill(selected ? LedgerPalette.heroBackground : LedgerPalette.panel))
            }
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(day.chargeCount == 0 ? count : count + " · " + amount(day.totals)))
        .accessibilityHint(Text("点按或滑动选择日期"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ date: Date?) {
        guard selection != date else { return }
        if haptics { LedgerPlatform.selectionFeedback() }
        withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.32, dampingFraction: 0.9)) {
            selection = date
        }
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 5) {
            if week.totals.keys.contains(where: { $0 != currency }) {
                Text(LedgerLocalization.format("参考汇率 · %@", rateBook.rates.date))
            }
            Text("已扣除关联的预付款。试用结束不计入待扣金额。")
        }
        .font(.footnote)
        .foregroundColor(LedgerPalette.muted)
        .padding(.horizontal, 4)
    }
}

struct RenewalMoney {
    let rates: LedgerExchangeRates
    let currency: String

    func value(_ source: [String: Decimal]) -> Decimal? {
        rates.total(source, in: currency)
    }

    func string(_ source: [String: Decimal]) -> String {
        guard let total = value(source) else { return LedgerLocalization.text("总额暂不可用") }
        let converted = source.contains { $0.key != currency && $0.value != 0 }
        return (converted ? "≈ " : "") + LedgerFormatting.amount(total, currencyCode: currency)
    }
}

struct RenewalAgenda: View {
    typealias Day = LedgerRenewalWeek.Day
    let days: [Day]
    let annual: Bool
    @Binding var trialsOnly: Bool
    let onCalendar: (Date) -> Void
    let onSubscription: (Subscription) -> Void
    @Environment(\.overviewCurrency) private var currency
    @EnvironmentObject private var rateBook: LedgerRateBook
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var direction
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""

    private var isLarge: Bool {
        sizeCategory.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory)
    }

    private var visibleDays: [Day] {
        guard trialsOnly else { return days }
        return days.compactMap { day in
            let items = day.items.filter { $0.event.kind == .trialEnd }
            return items.isEmpty ? nil : Day(date: day.date, items: items)
        }
    }

    private var emptyLabel: LocalizedStringKey {
        if trialsOnly { return "暂无到期试用。" }
        return annual ? "当月没有计划扣费或试用结束。" : "本周暂无待扣款或试用到期。"
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 15) {
            if trialsOnly {
                Button { trialsOnly = false } label: {
                    HStack {
                        Label("仅看试用结束", systemImage: "hourglass")
                        Spacer()
                        Text("全部")
                    }
                    .font(.subheadline.weight(.semibold)).foregroundColor(LedgerPalette.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(LedgerCapsulePressStyle())
            }
            if visibleDays.isEmpty {
                Text(emptyLabel)
                    .foregroundColor(LedgerPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 22)
            }
            ForEach(visibleDays) { day in
                VStack(spacing: 0) {
                    dateHeader(day)
                    if day.items.isEmpty {
                        Text("当天没有计划扣费或试用结束。")
                            .foregroundColor(LedgerPalette.muted)
                            .padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(day.items) { item in
                                eventButton(item)
                                if item.id != day.items.last?.id {
                                    Divider().padding(.leading, 66).accessibilityHidden(true)
                                }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 19, style: .continuous).fill(LedgerPalette.panel))
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func dateHeader(_ day: Day) -> some View {
        let date = LedgerLocalization.date(day.date, template: "MMMd")
        let prefix = LedgerCalendar.current.isDateInToday(day.date) ? LedgerLocalization.text("今天") :
            LedgerLocalization.date(day.date, template: "EEEE")
        let total = day.totals.isEmpty ? "" : RenewalMoney(rates: rateBook.rates, currency: currency).string(day.totals)
        let amount = Text(verbatim: total)
            .font(.subheadline.weight(.medium).monospacedDigit())
            .foregroundColor(LedgerPalette.muted)
        return Button { onCalendar(day.date) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(prefix + " · " + date).font(.subheadline.weight(.semibold))
                    if isLarge && !total.isEmpty { amount }
                }
                Spacer(minLength: 0)
                if !isLarge && !total.isEmpty { amount }
                Image(systemName: "calendar").foregroundColor(LedgerPalette.accent).accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 5).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(LedgerLocalization.date(day.date, dateStyle: .full)))
        .accessibilityValue(Text(verbatim: total))
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(Text("查看当天账单"))
    }

    private func eventButton(_ item: LedgerRenewalWeek.Item) -> some View {
        let subscription = item.event.subscription
        let preset = CardBackgroundCatalog.resolved(appearance: subscription.appearance, defaultID: defaultPreset,
                                                    category: subscription.cardTheme ?? subscription.category)
        return Button { onSubscription(subscription) } label: {
            HStack(spacing: 12) {
                if !isLarge {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(LedgerPalette.accentFill)
                        if let name = preset.orbitAssetName {
                            Image(name).resizable().scaledToFill()
                                .frame(width: 64, height: 40).offset(x: -10)
                        } else {
                            Image(systemName: subscription.category.symbol).foregroundColor(LedgerPalette.accent)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: subscription.name).font(.body.weight(.semibold))
                        .lineLimit(isLarge ? nil : 2)
                    Text(item.balance == nil ? LedgerLocalization.text("试用结束") : subscription.billingCycleTitle)
                        .font(.footnote).foregroundColor(LedgerPalette.muted)
                    if isLarge { price(item) }
                }
                Spacer(minLength: 0)
                if !isLarge { price(item) }
                Image(systemName: direction.ledgerForwardChevron)
                    .font(.caption.weight(.semibold)).foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14).padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(verbatim: subscription.name + " · " + LedgerLocalization.date(item.event.date, dateStyle: .full)))
        .accessibilityValue(Text(verbatim: item.balance.map {
            subscription.billingCycleTitle + " · " + LedgerFormatting.amount($0.amount, currencyCode: $0.currencyCode)
        } ?? LedgerLocalization.text("试用结束")))
        .accessibilityHint(Text("查看订阅详情"))
    }

    @ViewBuilder private func price(_ item: LedgerRenewalWeek.Item) -> some View {
        if let balance = item.balance {
            Text(verbatim: LedgerFormatting.amount(balance.amount, currencyCode: balance.currencyCode))
                .font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
                .lineLimit(isLarge ? nil : 1).minimumScaleFactor(0.75)
                .layoutPriority(1)
        } else if !isLarge {
            Image(systemName: "hourglass").foregroundColor(LedgerPalette.accent)
                .accessibilityHidden(true)
        }
    }
}

private struct DayLight: View {
    let day: LedgerRenewalWeek.Day
    let selected: Bool

    var body: some View {
        let warm = LedgerPalette.rgb(0xFFE1A4)
        let cool = LedgerPalette.rgb(0xB6DAFF)
        return ZStack {
            if selected {
                Circle().fill(warm.opacity(0.24)).frame(width: 21, height: 21)
            }
            if day.trialCount > 0 {
                Circle().stroke(cool, lineWidth: 2).frame(width: 13, height: 13)
                    .shadow(color: cool, radius: 5)
            }
            if day.chargeCount > 0 {
                Circle().fill(Color.white).frame(width: 7, height: 7)
                    .shadow(color: warm, radius: 3).shadow(color: warm, radius: 7)
            } else if day.trialCount == 0 {
                Circle().fill(Color.white.opacity(selected ? 1 : 0.62)).frame(width: 4, height: 4)
            }
        }
        .scaleEffect(selected ? 1.14 : 1)
        .accessibilityHidden(true)
    }
}
