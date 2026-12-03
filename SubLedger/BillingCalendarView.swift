import Combine
import SwiftUI

struct BillingCalendarView: View {
    let snapshot: LedgerSnapshot
    let onEdit: (Subscription) -> Void
    let onAdd: (Date) -> Void
    let onRecordPayment: (Date) -> Void
    let onEditPayment: (LedgerPayment) -> Void
    let onPaymentHistory: () -> Void
    var onReview: ((Subscription, Date) -> Void)? = nil
    var onBills: (() -> Void)? = nil

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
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
            content(width: geometry.size.width)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear { today = Date() }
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

    private func content(width: CGFloat) -> some View {
        let calendar = LedgerCalendar.current
        let month = LedgerAnalytics.month(snapshot, containing: selectedDate, calendar: calendar)
        let activity = monthlyActivity(month, calendar: calendar)
        let totals = (month?.totals ?? [:]).filter { selectedCurrency == nil || $0.key == selectedCurrency }
        let selected = activity[calendar.startOfDay(for: selectedDate)] ?? CalendarDayActivity()
        let wide = width >= 760 && !sizeCategory.isAccessibilityCategory

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                calendarFilters
                    .padding(.horizontal, 8)

                if wide {
                    HStack(alignment: .top, spacing: 18) {
                        monthPanel(month, activity: activity, calendar: calendar)
                            .frame(maxWidth: .infinity)
                        VStack(spacing: 18) {
                            dayPanel(selected, calendar: calendar)
                            if selectedKind == nil || selectedKind == .charge { totalPanel(totals) }
                        }
                        .frame(width: min(366, width * 0.41))
                    }
                } else {
                    monthPanel(month, activity: activity, calendar: calendar)
                    dayPanel(selected, calendar: calendar)
                    if selectedKind == nil || selectedKind == .charge { totalPanel(totals) }
                }

                agendaPanel(activity, calendar: calendar)
            }
            .frame(maxWidth: 1040)
            .padding(.horizontal, width < 360 ? 6 : 20)
            .padding(.top, 24)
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

    private var calendarFilters: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 8) { filterMenus }
            } else {
                HStack(spacing: 8) { filterMenus }
            }
        }
    }

    @ViewBuilder private var filterMenus: some View {
        LedgerFilterMenu(title: LedgerLocalization.text("币种"), values: currencies, selected: $selectedCurrency, titleForValue: { $0 })
        LedgerFilterMenu(title: LedgerLocalization.text("事项"), values: CalendarItemFilter.allCases, selected: $selectedKind, titleForValue: { $0.title })
        if let onBills = onBills {
            Button(action: onBills) {
                Label("预计账单", systemImage: "doc.plaintext")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
            }
            .buttonStyle(PlainButtonStyle())
            .foregroundColor(LedgerPalette.accent)
        }
    }

    private var header: some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    addButton
                }
            } else {
                HStack(spacing: 8) {
                    heading
                    Spacer(minLength: 0)
                    addButton
                }
            }
        }
        .padding(.horizontal, 8)
    }

    private var heading: some View {
        Text("续费日历")
            .font(.largeTitle.weight(.bold))
            .foregroundColor(LedgerPalette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var addButton: some View {
        Button {
            onAdd(selectedDate)
        } label: {
            Label("添加订阅", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.heroForeground)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Capsule().fill(LedgerPalette.heroBackground))
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func monthPanel(
        _ month: LedgerMonth?, activity: [Date: CalendarDayActivity], calendar: Calendar
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            monthNavigation(calendar: calendar)
                .padding(.horizontal, 12)
            jumpButton
                .padding(.horizontal, 16)

            if sizeCategory.isAccessibilityCategory {
                if !activity.isEmpty {
                    eventDateMenu(activity, calendar: calendar)
                        .padding(.horizontal, 16)
                }
            } else if let month = month {
                monthGrid(month.interval, activity: activity, calendar: calendar)

                VStack(alignment: .leading, spacing: 5) {
                    if selectedKind != .payment {
                        HStack(spacing: 14) {
                            if selectedKind == nil || selectedKind == .charge { legend(.charge) }
                            if selectedKind == nil || selectedKind == .trialEnd { legend(.trialEnd) }
                        }
                    }
                    if selectedKind == nil || selectedKind == .payment {
                        HStack(spacing: 6) {
                            paymentMarker
                            Text("支付记录").font(.caption.weight(.medium)).foregroundColor(LedgerPalette.muted)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 12)
        .billingCalendarPanel()
    }

    private var jumpButton: some View {
        Button {
            jumpDate = selectedDate
            isChoosingDate = true
        } label: {
            Label("跳到日期", systemImage: "calendar")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityHint(Text("选择日期并打开所在月份"))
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

    private func eventDateMenu(_ activity: [Date: CalendarDayActivity], calendar: Calendar) -> some View {
        Menu {
            ForEach(activity.keys.sorted(), id: \.self) { date in
                let day = activity[date] ?? CalendarDayActivity()
                Button(dayTitle(date, calendar: calendar) + "，" + daySummary(day)) {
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

    private func monthNavigation(calendar: Calendar) -> some View {
        let title = LedgerLocalization.date(selectedDate, template: "yMMMM")
        let previous = nextMonth(-1, calendar: calendar)
        let next = nextMonth(1, calendar: calendar)

        return VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 4)

            HStack(spacing: 6) {
                monthButton("上个月", symbol: layoutDirection.ledgerBackChevron, date: previous)
                monthButton("下个月", symbol: layoutDirection.ledgerForwardChevron, date: next)
                Spacer(minLength: 0)
                Button {
                    today = Date()
                    selectedDate = today
                } label: {
                    Text("今天")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("回到今天"))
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
                .background(RoundedRectangle(cornerRadius: 12).fill(LedgerPalette.accentFill))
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
        _ interval: DateInterval, activity: [Date: CalendarDayActivity], calendar: Calendar
    ) -> some View {
        let slots = gridDays(for: interval, calendar: calendar)

        return LazyVGrid(columns: Self.grid, spacing: 3) {
            ForEach(0..<7) { index in
                Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .accessibilityHidden(true)
            }
            ForEach(slots.indices, id: \.self) { index in
                if let date = slots[index] {
                    dayButton(for: date, activity: activity[date] ?? CalendarDayActivity(), calendar: calendar)
                } else {
                    Color.clear
                        .frame(height: 44)
                        .accessibilityHidden(true)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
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

    private func dayButton(for date: Date, activity: CalendarDayActivity, calendar: Calendar) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDate(date, inSameDayAs: today)
        let counts = kindCounts(activity.events)
        let day = calendar.component(.day, from: date)

        return Button {
            selectedDate = date
        } label: {
            VStack(spacing: 3) {
                Text("\(day)")
                    .font(.body.weight(selected || isToday ? .semibold : .regular).monospacedDigit())
                    .foregroundColor(selected || isToday ? LedgerPalette.accent : LedgerPalette.ink)
                HStack(spacing: 5) {
                    if counts.charges > 0 { marker(.charge) }
                    if counts.trials > 0 { marker(.trialEnd) }
                    if !activity.payments.isEmpty { paymentMarker }
                }
                .frame(height: 7)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? LedgerPalette.accentFill : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isToday ? LedgerPalette.accent : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(dayTitle(date, calendar: calendar) + (isToday ? LedgerLocalization.text("，今天") : "")))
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
        return descriptions.isEmpty ? LedgerLocalization.text("没有安排") : descriptions.joined(separator: "，")
    }

    private func dayTitle(_ date: Date, calendar: Calendar) -> String {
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
        VStack(alignment: .leading, spacing: 12) {
            Text(dayTitle(selectedDate, calendar: calendar))
                .font(.headline)
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)

            if selectedKind != .payment {
                if activity.events.isEmpty {
                    Text(emptyDayMessage)
                        .font(.subheadline)
                        .foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    eventRows(activity.events)
                }
                Divider().accessibilityHidden(true)
            }

            paymentPanel(activity.payments, calendar: calendar)
        }
        .padding(16)
        .billingCalendarPanel()
    }

    private func paymentPanel(_ records: [LedgerPayment], calendar: Calendar) -> some View {
        let future = calendar.startOfDay(for: selectedDate) > calendar.startOfDay(for: today)
        let canRecord = !snapshot.subscriptions.isEmpty && !future

        return VStack(alignment: .leading, spacing: 7) {
            Label("支付记录", systemImage: "list.bullet.rectangle")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)

            Button(action: recordSelectedPayment) {
                Label("记录支付或退款", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(canRecord ? LedgerPalette.heroForeground : LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(canRecord ? LedgerPalette.heroBackground : LedgerPalette.accentFill))
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .disabled(!canRecord)

            if snapshot.subscriptions.isEmpty {
                paymentNote("添加订阅后即可记录新支付或退款。")
            } else if future {
                paymentNote("请选择今天或更早的实际发生日期。")
            }

            if selectedKind == nil || selectedKind == .payment {
                if records.isEmpty && canRecord {
                    paymentNote(selectedCurrency == nil ? "还没有支付或退款记录。" : "当天没有符合筛选条件的安排。")
                } else if !records.isEmpty {
                    paymentRows(records)
                }
            }

            Button(action: onPaymentHistory) {
                HStack(spacing: 7) {
                    Text("查看全部")
                    Image(systemName: layoutDirection.ledgerForwardChevron)
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .ledgerCapsuleSurface(interactive: true)
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityHint(Text("支付记录"))
        }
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
        if selectedCurrency != nil || selectedKind != nil { return LedgerLocalization.text("当天没有符合筛选条件的安排。") }
        return LedgerLocalization.text("当天没有计划扣费或试用结束。")
    }

    private func agendaPanel(_ activity: [Date: CalendarDayActivity], calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("当月日程", systemImage: "list.bullet")
                .font(.headline)
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)

            if activity.isEmpty {
                Text(selectedCurrency != nil || selectedKind != nil
                    ? LedgerLocalization.text("当月没有符合筛选条件的安排。")
                    : LedgerLocalization.text("当月没有计划扣费或试用结束。"))
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(activity.keys.sorted(), id: \.self) { date in
                        let day = activity[date] ?? CalendarDayActivity()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(dayTitle(date, calendar: calendar))
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(LedgerPalette.accent)
                                .accessibilityAddTraits(.isHeader)
                            if !day.events.isEmpty { eventRows(day.events) }
                            if !day.events.isEmpty && !day.payments.isEmpty { Divider().accessibilityHidden(true) }
                            if !day.payments.isEmpty { paymentRows(day.payments) }
                        }
                    }
                }
            }
        }
        .padding(16)
        .billingCalendarPanel()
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
                if event.id != events.first?.id { Divider() }
                eventButton(event)
            }
        }
    }

    @ViewBuilder private func eventButton(_ event: LedgerCalendarEvent) -> some View {
        if event.kind == .charge, let onReview = onReview {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 0) {
                    editEventButton(event)
                    reviewButton(event, action: onReview)
                }
            } else {
                HStack(spacing: 4) {
                    editEventButton(event)
                    reviewButton(event, action: onReview)
                }
            }
        } else {
            editEventButton(event)
        }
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
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(LedgerLocalization.format("核对%@账单，%@", event.subscription.name, dayTitle(event.date, calendar: LedgerCalendar.current))))
        .accessibilityHint(Text("查看并记录这笔账单的支付结果"))
    }

    private func editEventButton(_ event: LedgerCalendarEvent) -> some View {
        let status = LedgerAnalytics.lifecycleState(for: event.subscription, in: snapshot, on: today)
        let presentation = SubscriptionPresentation(state: status, today: today)
        let billing = event.kind == .charge
            ? LedgerAnalytics.billingSummary(for: event.subscription, dueOn: event.date, in: snapshot, on: today)
            : nil

        return Button {
            onEdit(event.subscription)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(event.subscription.name)
                        .font(.body.weight(.semibold))
                        .foregroundColor(LedgerPalette.ink)

                    HStack(spacing: 6) {
                        marker(event.kind)
                        Text(eventTitle(event.kind))
                            .font(.subheadline)
                            .foregroundColor(LedgerPalette.muted)
                    }

                    if let billing = billing {
                        Text(LedgerFormatting.amount(event.subscription.amount, currencyCode: event.subscription.currencyCode))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundColor(LedgerPalette.accent)

                        Text(LedgerLocalization.format("这笔账单 · %@", billing.state.title))
                            .font(.caption)
                            .foregroundColor(LedgerPalette.muted)

                        if billing.currencyCode != event.subscription.currencyCode || billing.quotedAmount != event.subscription.amount {
                            let recorded = LedgerFormatting.amount(billing.quotedAmount, currencyCode: billing.currencyCode)
                            Text(LedgerLocalization.format("已记录金额 · %@ %@", billing.currencyCode, recorded))
                                .font(.caption)
                                .foregroundColor(LedgerPalette.muted)
                        }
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
            Label("当月预计扣费", systemImage: "creditcard")
                .font(.headline)
                .foregroundColor(LedgerPalette.ink)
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
        .padding(16)
        .billingCalendarPanel()
    }

    private func currency(_ code: String) -> some View {
        Text(code)
            .font(.subheadline)
            .foregroundColor(LedgerPalette.muted)
    }

    private func total(_ amount: String) -> some View {
        Text(amount)
            .font(.body.weight(.semibold).monospacedDigit())
            .foregroundColor(LedgerPalette.ink)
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
        frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(LedgerPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(LedgerPalette.divider, lineWidth: 1).allowsHitTesting(false))
    }
}
