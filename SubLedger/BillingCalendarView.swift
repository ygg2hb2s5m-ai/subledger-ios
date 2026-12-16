import Combine
import SwiftUI

struct BillingCalendarView: View {
    let snapshot: LedgerSnapshot
    let onEdit: (Subscription) -> Void
    let onAdd: (Date) -> Void
    let onRecordPayment: (Date) -> Void
    let onEditPayment: (LedgerPayment) -> Void
    let onPaymentHistory: () -> Void
    var onRecordCharge: ((CalendarPaymentDraft) -> Void)? = nil
    var onReview: ((Subscription, Date) -> Void)? = nil
    var onBills: (() -> Void)? = nil
    var focusDate: Date? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var daySelection
    @ScaledMetric(relativeTo: .body) private var dayDiameter: CGFloat = 34
    @State private var selectedDate = Date()
    @State private var today = Date()
    @State private var selectedCurrency: String?
    @State private var selectedKind: CalendarItemFilter?
    @State private var jumpDate = Date()
    @State private var isChoosingDate = false
    #if DEBUG
    @State private var launchedPaymentSmoke = false
    #endif

    private static let grid = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7)

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                content(width: geometry.size.width, scroll: scroll)
                    .onAppear {
                        today = Date()
                        focus(focusDate, scroll: scroll)
                    }
                    .onChange(of: focusDate) { focus($0, scroll: scroll) }
            }
        }
        .background(LedgerCanvas().ignoresSafeArea())
        .onReceive(LedgerPlatform.dateChanges) { _ in
            today = Date()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
        .sheet(isPresented: $isChoosingDate) {
            dateJumpSheet(calendar: LedgerCalendar.current)
        }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesCalendarPayment, perform: launchPaymentSmoke)
        #endif
    }

    private func focus(_ date: Date?, scroll: ScrollViewProxy) {
        guard let date = date else { return }
        selectedCurrency = nil
        selectedKind = nil
        selectedDate = LedgerCalendar.current.startOfDay(for: date)
        scroll.scrollTo("calendar-start", anchor: .top)
    }

    private func content(width: CGFloat, scroll: ScrollViewProxy) -> some View {
        let calendar = LedgerCalendar.current
        let month = LedgerAnalytics.month(snapshot, containing: selectedDate, calendar: calendar)
        let activity = monthlyActivity(month, calendar: calendar)
        let totals = (month?.totals ?? [:]).filter { selectedCurrency == nil || $0.key == selectedCurrency }
        let selected = activity[calendar.startOfDay(for: selectedDate)] ?? CalendarDayActivity()
        let wide = width >= 760 && !sizeCategory.isAccessibilityCategory
        let margin: CGFloat = width < 360 ? 6 : (width < 600 ? 16 : 24)
        let detailWidth = min(390, width * 0.41)
        let monthWidth = min(width - 2 * margin, 1040) - (wide ? detailWidth + 20 : 0)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                    .padding(.horizontal, width < 360 ? 8 : 2)
                    .padding(.top, 22)
                    .id("calendar-start")

                if wide {
                    HStack(alignment: .top, spacing: 20) {
                        monthPanel(month, activity: activity, calendar: calendar, width: monthWidth)
                            .frame(maxWidth: .infinity)
                        VStack(spacing: 16) {
                            dayPanel(selected, calendar: calendar)
                            if selectedKind == nil || selectedKind == .charge { totalPanel(totals) }
                        }
                        .frame(width: detailWidth)
                    }
                } else {
                    monthPanel(month, activity: activity, calendar: calendar, width: monthWidth)
                    dayPanel(selected, calendar: calendar)
                    if selectedKind == nil || selectedKind == .charge { totalPanel(totals) }
                }

                agendaPanel(activity, calendar: calendar, scroll: scroll)
            }
            .frame(maxWidth: 1040)
            .padding(.horizontal, margin)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private var currencies: [String] {
        Set(snapshot.subscriptions.map(\.currencyCode)).union(snapshot.payments.map(\.currencyCode)).sorted()
    }

    private func monthlyActivity(_ month: LedgerMonth?, calendar: Calendar) -> [Date: CalendarDayActivity] {
        guard let month = month else { return [:] }
        var result: [Date: CalendarDayActivity] = [:]
        for event in month.events where (selectedCurrency == nil || event.subscription.currencyCode == selectedCurrency)
            && (selectedKind == nil || selectedKind?.scheduledKind == event.kind) {
            result[calendar.startOfDay(for: event.date), default: CalendarDayActivity()].events.append(event)
        }
        if selectedKind == nil || selectedKind == .payment {
            for payment in snapshot.payments where selectedCurrency == nil || payment.currencyCode == selectedCurrency {
                let date = payment.date
                guard date >= month.interval.start, date < month.interval.end else { continue }
                result[calendar.startOfDay(for: date), default: CalendarDayActivity()].payments.append(payment)
            }
        }
        return result
    }

    private var activeFilters: String {
        [selectedCurrency, selectedKind?.title].compactMap { $0 }.joined(separator: " · ")
    }

    private var calendarFilters: some View {
        Menu {
            Picker("类型", selection: $selectedKind) {
                Text("全部").tag(CalendarItemFilter?.none)
                ForEach(CalendarItemFilter.allCases, id: \.self) { kind in
                    Text(kind.title).tag(Optional(kind))
                }
            }
            Picker("币种", selection: $selectedCurrency) {
                Text("全部").tag(String?.none)
                ForEach(currencies, id: \.self) { code in
                    Text(code).tag(Optional(code))
                }
            }
        } label: {
            Image(systemName: activeFilters.isEmpty ? "line.horizontal.3.decrease.circle" : "line.horizontal.3.decrease.circle.fill")
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("高级筛选"))
        .accessibilityValue(Text(activeFilters.isEmpty ? LedgerLocalization.text("全部") : activeFilters))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if sizeCategory.isAccessibilityCategory {
                heading
                headerActions
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    headerActions
                }
            }
            if !activeFilters.isEmpty {
                Button {
                    selectedCurrency = nil
                    selectedKind = nil
                } label: {
                    HStack(spacing: 8) {
                        Text(activeFilters)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "xmark.circle.fill")
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(LedgerPalette.accentFill))
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityLabel(Text("清除搜索和筛选"))
                .accessibilityValue(Text(activeFilters))
            }
        }
    }

    private var heading: some View {
        Text("日历")
            .font(.largeTitle.weight(.bold))
            .foregroundColor(LedgerPalette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                if let onBills = onBills {
                    Button(action: onBills) {
                        Image(systemName: "doc.plaintext")
                            .font(.body.weight(.medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(LedgerCapsulePressStyle())
                    .accessibilityLabel(Text("预计账单"))
                }
                calendarFilters
            }
            .foregroundColor(LedgerPalette.accent)
            .ledgerCapsuleSurface(interactive: true)

            Button { onAdd(selectedDate) } label: {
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

    private func monthPanel(
        _ month: LedgerMonth?, activity: [Date: CalendarDayActivity], calendar: Calendar, width: CGFloat
    ) -> some View {
        let inset = max(0, min(16, (width - 7 * 44) / 2))
        let separateControls = width < 336 || sizeCategory.isAccessibilityCategory
            || sizeCategory == .extraExtraLarge || sizeCategory == .extraExtraExtraLarge
        return VStack(alignment: .leading, spacing: 8) {
            monthNavigation(calendar: calendar, separateControls: separateControls)
                .padding(.leading, 18)
                .padding(.trailing, 8)

            if sizeCategory.isAccessibilityCategory {
                if !activity.isEmpty {
                    eventDateMenu(activity)
                        .padding(.horizontal, 18)
                }
            } else if let month = month {
                monthGrid(month.interval, activity: activity, calendar: calendar, width: width - 2 * inset)
                    .padding(.horizontal, inset)

                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if selectedKind == nil || selectedKind == .charge { legend(.charge) }
                    if selectedKind == nil || selectedKind == .trialEnd { legend(.trialEnd) }
                    if selectedKind == nil || selectedKind == .payment {
                        HStack(spacing: 5) {
                            paymentMarker
                            Text("支付记录").font(.caption.weight(.medium)).foregroundColor(LedgerPalette.muted)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 16)
        .billingCalendarPanel()
    }

    private var jumpButton: some View {
        let title = LedgerLocalization.date(selectedDate, template: "yMMMM")
        return Button {
            jumpDate = selectedDate
            isChoosingDate = true
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundColor(LedgerPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundColor(LedgerPalette.accent)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("跳到日期"))
        .accessibilityValue(Text(title))
        .accessibilityHint(Text("选择日期并打开所在月份"))
        .accessibilityAddTraits(.isHeader)
    }

    private func dateJumpSheet(calendar: Calendar) -> some View {
        let first = calendar.date(from: DateComponents(era: 1, year: 1, month: 1, day: 1)) ?? .distantPast
        let last = calendar.date(from: DateComponents(era: 1, year: 9999, month: 12, day: 31, hour: 23, minute: 59)) ?? .distantFuture

        return LedgerSheetNavigation {
            Form {
                DatePicker("日期", selection: $jumpDate, in: first...last, displayedComponents: .date)
                    .datePickerStyle(CompactDatePickerStyle())
            }
            .navigationTitle("跳到日期")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { isChoosingDate = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("前往") {
                        selectedDate = calendar.startOfDay(for: jumpDate)
                        isChoosingDate = false
                    }
                }
            }
        }
        .environment(\.calendar, calendar)
        .environment(\.locale, LedgerLocalization.locale)
    }

    private func eventDateMenu(_ activity: [Date: CalendarDayActivity]) -> some View {
        Menu {
            ForEach(activity.keys.sorted(), id: \.self) { date in
                let day = activity[date] ?? CalendarDayActivity()
                Button(dayTitle(date) + " · " + daySummary(day)) {
                    selectedDate = date
                }
            }
        } label: {
            Label("选择有安排的日期", systemImage: "calendar")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder private func monthNavigation(calendar: Calendar, separateControls: Bool) -> some View {
        let controls = HStack(spacing: 0) {
            monthButton("上个月", symbol: layoutDirection.ledgerBackChevron, date: nextMonth(-1, calendar: calendar))
            Button {
                today = Date()
                selectedDate = calendar.startOfDay(for: today)
            } label: {
                Text("今天")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(Text("回到今天"))
            monthButton("下个月", symbol: layoutDirection.ledgerForwardChevron, date: nextMonth(1, calendar: calendar))
        }
        if separateControls {
            VStack(alignment: .leading, spacing: 0) {
                jumpButton
                controls
            }
        } else {
            HStack(spacing: 4) {
                jumpButton
                Spacer(minLength: 0)
                controls.fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private func monthButton(_ title: LocalizedStringKey, symbol: String, date: Date?) -> some View {
        Button {
            if let date = date { selectedDate = date }
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(date == nil ? LedgerPalette.muted : LedgerPalette.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(date == nil)
        .accessibilityLabel(Text(title))
    }

    private func nextMonth(_ offset: Int, calendar: Calendar) -> Date? {
        guard let start = calendar.dateInterval(of: .month, for: selectedDate)?.start,
              let next = calendar.date(byAdding: .month, value: offset, to: start),
              calendar.component(.era, from: next) == 1,
              (1...9999).contains(calendar.component(.year, from: next)) else { return nil }
        return next
    }

    private func monthGrid(
        _ interval: DateInterval, activity: [Date: CalendarDayActivity], calendar: Calendar, width: CGFloat
    ) -> some View {
        let slots = gridDays(for: interval, calendar: calendar)
        let weekdays = calendar.veryShortStandaloneWeekdaySymbols
        let diameter = min(max(32, dayDiameter), max(28, width / 7 - 4))
        // All cells share the same locale and calendar for this render.
        let titles = DateFormatter()
        titles.locale = calendar.locale
        titles.calendar = calendar
        titles.timeZone = calendar.timeZone
        titles.setLocalizedDateFormatFromTemplate("MMMEd")

        return LazyVGrid(columns: Self.grid, spacing: width >= 440 ? 7 : 3) {
            ForEach(0..<7) { index in
                Text(weekdays[(calendar.firstWeekday - 1 + index) % 7])
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .accessibilityHidden(true)
            }
            ForEach(slots.indices, id: \.self) { index in
                if let date = slots[index] {
                    dayButton(for: date, title: titles.string(from: date), activity: activity[date] ?? CalendarDayActivity(),
                              calendar: calendar, diameter: diameter)
                } else {
                    Color.clear
                        .frame(height: max(44, diameter + 10))
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func gridDays(for interval: DateInterval, calendar: Calendar) -> [Date?] {
        let first = calendar.component(.weekday, from: interval.start)
        let leading = (first - calendar.firstWeekday + 7) % 7
        let dayCount = calendar.range(of: .day, in: .month, for: interval.start)?.count ?? 0
        let month = calendar.dateComponents([.year, .month], from: interval.start)
        let days: [Date?] = (0..<dayCount).map { offset in
            let day = offset + 1
            let components = DateComponents(year: month.year, month: month.month, day: day, hour: 12)
            guard let date = calendar.date(from: components),
                  date >= interval.start, date < interval.end,
                  calendar.component(.day, from: date) == day else { return nil }
            return calendar.startOfDay(for: date)
        }
        return Array(repeating: nil, count: leading) + days
    }

    private func dayButton(
        for date: Date, title: String, activity: CalendarDayActivity, calendar: Calendar, diameter: CGFloat
    ) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDate(date, inSameDayAs: today)
        let counts = kindCounts(activity.events)
        let day = calendar.component(.day, from: date)

        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.87)) {
                selectedDate = date
            }
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    if isToday {
                        Circle().strokeBorder(LedgerPalette.accent, lineWidth: 1.25)
                    }
                    if selected {
                        Circle()
                            .fill(LedgerPalette.accent)
                            .matchedGeometryEffect(id: "selection", in: daySelection)
                            .transition(.identity)
                    }
                    Text("\(day)")
                        .font(.system(size: min(dayDiameter / 2, diameter * 0.61),
                                      weight: selected || isToday ? .semibold : .regular).monospacedDigit())
                        .foregroundColor(selected ? LedgerPalette.panel : (isToday ? LedgerPalette.accent : LedgerPalette.ink))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(width: diameter, height: diameter)
                HStack(spacing: 4) {
                    if counts.charges > 0 { marker(.charge) }
                    if counts.trials > 0 { marker(.trialEnd) }
                    if !activity.payments.isEmpty { paymentMarker }
                }
                .frame(height: 7)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(title + (isToday ? LedgerLocalization.text("，今天") : "")))
        .accessibilityValue(Text(daySummary(activity)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func kindCounts(_ events: [LedgerCalendarEvent]) -> (charges: Int, trials: Int) {
        events.reduce(into: (charges: 0, trials: 0)) { counts, event in
            switch event.kind {
            case .charge: counts.charges += 1
            case .trialEnd: counts.trials += 1
            }
        }
    }

    private func daySummary(_ activity: CalendarDayActivity) -> String {
        let counts = kindCounts(activity.events)
        var descriptions: [String] = []
        if counts.charges > 0 { descriptions.append(LedgerLocalization.format("%lld 笔计划扣费", counts.charges)) }
        if counts.trials > 0 { descriptions.append(LedgerLocalization.format("%lld 项试用结束", counts.trials)) }
        if !activity.payments.isEmpty { descriptions.append(LedgerLocalization.format("%lld 笔支付记录", activity.payments.count)) }
        return descriptions.isEmpty ? LedgerLocalization.text("没有安排") : descriptions.joined(separator: " · ")
    }

    private func dayTitle(_ date: Date) -> String {
        LedgerLocalization.date(date, template: "MMMEd")
    }

    private func legend(_ kind: LedgerCalendarEvent.Kind) -> some View {
        HStack(spacing: 6) {
            marker(kind)
            Text(eventTitle(kind))
                .font(.caption.weight(.medium))
                .foregroundColor(LedgerPalette.muted)
        }
    }

    @ViewBuilder
    private func marker(_ kind: LedgerCalendarEvent.Kind) -> some View {
        switch kind {
        case .charge:
            Circle()
                .fill(LedgerPalette.accent)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        case .trialEnd:
            RoundedRectangle(cornerRadius: 1)
                .fill(LedgerPalette.warning)
                .frame(width: 5, height: 5)
                .rotationEffect(.degrees(45))
                .accessibilityHidden(true)
        }
    }

    private var paymentMarker: some View {
        Circle()
            .strokeBorder(LedgerPalette.ink, lineWidth: 1.2)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }

    private func dayPanel(_ activity: CalendarDayActivity, calendar: Calendar) -> some View {
        let date = dayTitle(selectedDate)
        let title = calendar.isDate(selectedDate, inSameDayAs: today) ? LedgerLocalization.format("今天 · %@", date) : date
        let heading = Text(title)
            .font(.headline)
            .foregroundColor(LedgerPalette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)

        return VStack(alignment: .leading, spacing: 8) {
            if sizeCategory.isAccessibilityCategory {
                heading
                paymentHistoryButton
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    paymentHistoryButton
                }
            }

            if activity.events.isEmpty && activity.payments.isEmpty {
                Text(emptyDayMessage)
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                activityRows(activity)
            }

            if snapshot.subscriptions.isEmpty {
                paymentNote("添加订阅后即可记录新支付或退款。")
            } else if calendar.startOfDay(for: selectedDate) > calendar.startOfDay(for: today) {
                paymentNote("请选择今天或更早的实际发生日期。")
            } else {
                Button(action: recordSelectedPayment) {
                    Label("记录支付或退款", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LedgerPalette.accentFill))
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .accessibilityValue(Text(date))
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, sizeCategory.isAccessibilityCategory ? 18 : 8)
        .padding(.bottom, 16)
        .billingCalendarPanel()
    }

    private var paymentHistoryButton: some View {
        Button(action: onPaymentHistory) {
            HStack(spacing: 5) {
                Text("支付记录")
                    .fixedSize(horizontal: false, vertical: true)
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
        .accessibilityHint(Text("查看全部"))
    }

    private func paymentNote(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.footnote)
            .foregroundColor(LedgerPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func recordSelectedPayment() {
        let calendar = LedgerCalendar.current
        let day = calendar.startOfDay(for: selectedDate)
        guard !snapshot.subscriptions.isEmpty, day <= calendar.startOfDay(for: Date()) else { return }
        onRecordPayment(day)
    }

    #if DEBUG
    private func launchPaymentSmoke() {
        guard !launchedPaymentSmoke,
              let requested = UserDefaults.standard.string(forKey: "calendarPaymentSmokeDate"),
              let date = BillingDay(isoString: requested)?.date(in: LedgerCalendar.current) else { return }
        launchedPaymentSmoke = true
        selectedDate = date
        DispatchQueue.main.async { recordSelectedPayment() }
    }
    #endif

    private var emptyDayMessage: String {
        if snapshot.subscriptions.isEmpty { return LedgerLocalization.text("添加订阅后，日历会显示扣费和试用结束日期。") }
        if selectedKind == .payment && selectedCurrency == nil { return LedgerLocalization.text("还没有支付或退款记录。") }
        if selectedCurrency != nil || selectedKind != nil { return LedgerLocalization.text("当天没有符合筛选条件的安排。") }
        return LedgerLocalization.text("当天没有计划扣费或试用结束。")
    }

    private func agendaPanel(_ activity: [Date: CalendarDayActivity], calendar: Calendar, scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("当月日程")
                .font(.title3.weight(.bold))
                .foregroundColor(LedgerPalette.ink)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)

            if activity.isEmpty {
                Text(selectedCurrency != nil || selectedKind != nil
                    ? LedgerLocalization.text("当月没有符合筛选条件的安排。")
                    : LedgerLocalization.text("当月没有计划扣费或试用结束。"))
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(activity.keys.sorted(), id: \.self) { date in
                        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
                        VStack(alignment: .leading, spacing: 0) {
                            Button {
                                selectedDate = date
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                                    scroll.scrollTo("calendar-start", anchor: .top)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(dayTitle(date))
                                        .font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up")
                                        .font(.caption.weight(.semibold))
                                        .accessibilityHidden(true)
                                }
                                .foregroundColor(selected ? LedgerPalette.accent : LedgerPalette.muted)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainButtonStyle())
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityHint(Text("选择日期并打开所在月份"))
                            activityRows(activity[date] ?? CalendarDayActivity())
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .billingCalendarPanel()
                    }
                }
            }
        }
        .padding(.top, 6)
    }

    private func activityRows(_ day: CalendarDayActivity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !day.events.isEmpty { eventRows(day.events) }
            if !day.events.isEmpty && !day.payments.isEmpty { Divider().accessibilityHidden(true) }
            if !day.payments.isEmpty { paymentRows(day.payments) }
        }
    }

    private func paymentRows(_ payments: [LedgerPayment]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(payments) { payment in
                if payment.id != payments.first?.id { Divider().accessibilityHidden(true) }
                Button { onEditPayment(payment) } label: {
                    HStack(spacing: 8) {
                        paymentMarker
                        PaymentHistoryRow(payment: payment, showsDate: false)
                        Spacer(minLength: 0)
                        Image(systemName: layoutDirection.ledgerForwardChevron)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LedgerPalette.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityHint(Text("编辑支付记录"))
            }
        }
    }

    private func eventRows(_ events: [LedgerCalendarEvent]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(events) { event in
                if event.id != events.first?.id { Divider().accessibilityHidden(true) }
                eventButton(event)
            }
        }
    }

    @ViewBuilder private func eventButton(_ event: LedgerCalendarEvent) -> some View {
        let billing = event.kind == .charge
            ? LedgerAnalytics.billingSummary(for: event.subscription, dueOn: event.date, in: snapshot, on: today)
            : nil
        let edit = editEventButton(event, billing: billing)
        if let billing = billing, let onRecordCharge = onRecordCharge,
           let draft = CalendarPaymentDraft(subscription: event.subscription, billing: billing, in: snapshot, on: today) {
            VStack(alignment: .leading, spacing: 0) {
                edit
                if sizeCategory.isAccessibilityCategory {
                    recordButton(draft, action: onRecordCharge)
                    if let review = onReview { reviewButton(event, action: review) }
                } else {
                    HStack(spacing: 10) {
                        recordButton(draft, action: onRecordCharge)
                        Spacer(minLength: 0)
                        if let review = onReview { reviewButton(event, action: review) }
                    }
                }
            }
            .padding(.bottom, 6)
        } else if event.kind == .charge, let onReview = onReview {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 0) {
                    edit
                    reviewButton(event, action: onReview)
                }
            } else {
                HStack(spacing: 10) {
                    edit
                    reviewButton(event, action: onReview)
                }
            }
        } else {
            edit
        }
    }

    private func recordButton(_ draft: CalendarPaymentDraft, action: @escaping (CalendarPaymentDraft) -> Void) -> some View {
        let balance = LedgerFormatting.amount(draft.amount, currencyCode: draft.currencyCode)
        return Button {
            guard draft.date <= LedgerCalendar.current.startOfDay(for: Date()) else { return }
            action(draft)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill").accessibilityHidden(true)
                Text(LedgerLocalization.text("记录支付") + " · " + balance)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text("记录支付"))
        .accessibilityValue(Text("\(draft.subscription.name) · \(dayTitle(draft.date)) · \(draft.currencyCode) \(balance)"))
        .accessibilityHint(Text("按已确认的账单填写实际金额和日期。"))
    }

    private func reviewButton(_ event: LedgerCalendarEvent, action: @escaping (Subscription, Date) -> Void) -> some View {
        Button {
            action(event.subscription, event.date)
        } label: {
            Group {
                if sizeCategory.isAccessibilityCategory {
                    Label("核对账单", systemImage: "doc.text")
                } else {
                    Text("核对")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LedgerPalette.accentFill))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(LedgerLocalization.format("核对%@账单，%@", event.subscription.name, dayTitle(event.date))))
        .accessibilityHint(Text("查看并记录这笔账单的支付结果"))
    }

    private func editEventButton(_ event: LedgerCalendarEvent, billing: LedgerBillingSummary?) -> some View {
        let status = LedgerAnalytics.lifecycleState(for: event.subscription, in: snapshot, on: today)
        let presentation = SubscriptionPresentation(state: status, today: today)
        return Button {
            onEdit(event.subscription)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                marker(event.kind)
                    .frame(width: 7)
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.subscription.name)
                        .font(.body.weight(.semibold))
                        .foregroundColor(LedgerPalette.ink)

                    if let billing = billing {
                        let amount = LedgerFormatting.amount(event.subscription.amount, currencyCode: event.subscription.currencyCode)
                        Text(eventTitle(event.kind) + " · " + amount)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundColor(LedgerPalette.ink)

                        Text(LedgerLocalization.format("这笔账单 · %@", billing.state.title))
                            .font(.caption)
                            .foregroundColor(LedgerPalette.muted)

                        if billing.currencyCode != event.subscription.currencyCode || billing.quotedAmount != event.subscription.amount {
                            let recorded = LedgerFormatting.amount(billing.quotedAmount, currencyCode: billing.currencyCode)
                            Text(LedgerLocalization.format("已记录金额 · %@ %@", billing.currencyCode, recorded))
                                .font(.caption)
                                .foregroundColor(LedgerPalette.muted)
                        }
                    } else {
                        Text(eventTitle(event.kind))
                            .font(.subheadline)
                            .foregroundColor(LedgerPalette.muted)
                    }

                    if presentation.needsAttention {
                        Label(LedgerLocalization.format("当前 · %@", presentation.status), systemImage: presentation.symbol)
                            .font(.caption)
                            .foregroundColor(presentation.attentionColor)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 9)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityHint(Text("编辑订阅"))
    }

    private func eventTitle(_ kind: LedgerCalendarEvent.Kind) -> String {
        switch kind {
        case .charge: return LedgerLocalization.text("计划扣费")
        case .trialEnd: return LedgerLocalization.text("试用结束")
        }
    }

    private func totalPanel(_ totals: [String: Decimal]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("当月预计扣费")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.muted)
                .accessibilityAddTraits(.isHeader)

            if totals.isEmpty {
                Text("该月没有计划扣费。")
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
            } else {
                ForEach(totals.keys.sorted(), id: \.self) { code in
                    let amount = LedgerFormatting.amount(totals[code, default: 0], currencyCode: code)
                    Group {
                        if sizeCategory.isAccessibilityCategory {
                            VStack(alignment: .leading, spacing: 4) {
                                currency(code)
                                total(amount)
                            }
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                currency(code)
                                Spacer(minLength: 0)
                                total(amount)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(18)
        .billingCalendarPanel()
    }

    private func currency(_ code: String) -> some View {
        Text(code)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(LedgerPalette.ink)
    }

    private func total(_ amount: String) -> some View {
        Text(amount)
            .font(.title3.weight(.semibold).monospacedDigit())
            .foregroundColor(LedgerPalette.accent)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private enum CalendarItemFilter: CaseIterable {
    case charge, trialEnd, payment

    var scheduledKind: LedgerCalendarEvent.Kind? {
        switch self {
        case .charge: return .charge
        case .trialEnd: return .trialEnd
        case .payment: return nil
        }
    }

    var title: String {
        switch self {
        case .charge: return LedgerLocalization.text("计划扣费")
        case .trialEnd: return LedgerLocalization.text("试用结束")
        case .payment: return LedgerLocalization.text("支付记录")
        }
    }
}

private struct CalendarDayActivity {
    var events: [LedgerCalendarEvent] = []
    var payments: [LedgerPayment] = []
}

private extension View {
    func billingCalendarPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(LedgerPalette.panel))
            .overlay(shape.strokeBorder(LedgerPalette.divider, lineWidth: 0.5).allowsHitTesting(false))
    }
}
