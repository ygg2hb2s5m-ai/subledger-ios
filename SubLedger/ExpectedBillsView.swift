import Combine
import SwiftUI

struct ExpectedBillsView: View {
    let snapshot: LedgerSnapshot
    let onReview: (Subscription, Date) -> Void
    var onClose: (() -> Void)? = nil
    var onRecordCharge: ((CalendarPaymentDraft) -> Void)? = nil

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Date()
    @State private var period = Period.upcoming
    @State private var window = 30

    var body: some View {
        let calendar = LedgerCalendar.current
        let range = selectedRange(calendar: calendar)
        let bills = range.map {
            LedgerAnalytics.expectedBills(snapshot, from: $0.lowerBound, through: $0.upperBound, asOf: today, calendar: calendar)
        } ?? []

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                heading
                rangeControls(range)
                if bills.isEmpty {
                    Text("所选时段暂无预计账单。")
                        .font(.subheadline)
                        .foregroundColor(LedgerPalette.muted)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LedgerPalette.panel))
                } else {
                    BillAgenda(bills: bills, snapshot: snapshot, today: today, upcoming: period == .upcoming,
                               onReview: onReview, onRecordCharge: onRecordCharge)
                    Text("未核对的金额按当前计划估算。支付和退款来自账本记录。")
                        .font(.footnote)
                        .foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear {
            today = Date()
            #if DEBUG
            if LedgerSimulatorSmoke.arguments.contains("--verify-smoke"),
               LedgerSimulatorSmoke.arguments.contains("--past-bills-smoke") {
                period = .history
            }
            #endif
        }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let onClose = onClose {
                Button(action: onClose) {
                    Label("返回日历", systemImage: layoutDirection.ledgerBackChevron)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.cancelAction)
                .accessibilityAction(.escape) { onClose() }
            }
            Text("预计账单")
                .font(.largeTitle.weight(.bold))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func rangeControls(_ range: ClosedRange<Date>?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if sizeCategory.isAccessibilityCategory || sizeCategory == .extraExtraExtraLarge {
                periodPicker.pickerStyle(MenuPickerStyle()).frame(minHeight: 44)
                windowPicker
                dateRangeLabel(range)
            } else {
                periodPicker.pickerStyle(SegmentedPickerStyle())
                HStack(spacing: 8) {
                    dateRangeLabel(range)
                    Spacer(minLength: 4)
                    windowPicker
                }
            }
        }
    }

    private var periodPicker: some View {
        Picker("账单时段", selection: $period) {
            ForEach(Period.allCases, id: \.self) { option in Text(option.title).tag(option) }
        }
    }

    private var windowPicker: some View {
        Picker("日期范围", selection: $window) {
            ForEach([30, 90, 180], id: \.self) { days in Text(LedgerLocalization.format("%lld 天", days)).tag(days) }
        }
        .pickerStyle(MenuPickerStyle())
        .frame(minHeight: 44)
    }

    @ViewBuilder private func dateRangeLabel(_ range: ClosedRange<Date>?) -> some View {
        if let range = range {
            Text(LedgerLocalization.format("%@至%@", LedgerLocalization.date(range.lowerBound), LedgerLocalization.date(range.upperBound)))
                .font(.footnote)
                .foregroundColor(LedgerPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectedRange(calendar: Calendar) -> ClosedRange<Date>? {
        let anchor = calendar.startOfDay(for: today)
        let leadingDays = period == .upcoming ? 0 : -window
        let trailingDays = period == .upcoming ? window - 1 : -1
        guard let start = calendar.date(byAdding: .day, value: leadingDays, to: anchor),
              let end = calendar.date(byAdding: .day, value: trailingDays, to: anchor) else { return nil }
        return start...end
    }

    private enum Period: String, CaseIterable {
        case upcoming, history

        var title: String { self == .upcoming ? LedgerLocalization.text("近期计划") : LedgerLocalization.text("历史账单") }
    }
}

// Filtering this derived list must not regenerate the renewal schedule.
private struct BillAgenda: View {
    let bills: [LedgerExpectedBill]
    let snapshot: LedgerSnapshot
    let today: Date
    let upcoming: Bool
    let onReview: (Subscription, Date) -> Void
    let onRecordCharge: ((CalendarPaymentDraft) -> Void)?

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardHaptics") private var haptics = true
    @State private var reviewOnly = false

    private var stacks: Bool {
        sizeCategory.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(sizeCategory)
    }

    var body: some View {
        let day = LedgerCalendar.current.startOfDay(for: today)
        let open = bills.filter { Self.needsReview($0, through: day) }
        let groups = Dictionary(grouping: reviewOnly ? open : bills, by: \.date)
        let dates = groups.keys.sorted { upcoming ? $0 < $1 : $0 > $1 }
        return Group {
            reviewFilter(count: open.count)
            if dates.isEmpty {
                Label("暂无需要处理的待办", systemImage: "checkmark.circle")
                    .font(.headline)
                    .foregroundColor(LedgerPalette.accent)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
            } else {
                ForEach(dates, id: \.self) { date in
                    dateGroup(date, bills: groups[date] ?? [], today: day)
                }
            }
        }
    }

    // Explicit issues can need attention before the charge day. An ordinary
    // partial prepayment has a balance, but is not overdue.
    private static func needsReview(_ bill: LedgerExpectedBill, through day: Date) -> Bool {
        guard bill.amount > 0 || bill.summary.review != nil else { return false }
        switch bill.summary.state {
        case .failed, .retrying, .disputed, .refundPending: return true
        case .unconfirmed, .partiallyPaid: return bill.date <= day
        default: return false
        }
    }

    private func reviewFilter(count: Int) -> some View {
        let fraction = CGFloat(count) / CGFloat(max(1, bills.count))
        let value = LedgerLocalization.text("待处理") + " " + String(count)
            + " · " + LedgerLocalization.text("全部") + " " + String(bills.count)
        return Button {
            if haptics { LedgerPlatform.selectionFeedback() }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { reviewOnly.toggle() }
        } label: {
            HStack(spacing: 14) {
                if !stacks { BillReviewOrbit(fraction: fraction) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("待核对的账单")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(LedgerPalette.rgb(0xDCE2FF))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(count)")
                            .font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
                        Text("/ \(bills.count)")
                            .font(.headline.monospacedDigit())
                            .foregroundColor(LedgerPalette.rgb(0xDCE2FF))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                }
                Spacer(minLength: 0)
                Image(systemName: reviewOnly ? "xmark" : "line.horizontal.3.decrease")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .foregroundColor(reviewOnly ? LedgerPalette.rgb(0x1B2140) : .white)
                    .background(Circle().fill(reviewOnly ? LedgerPalette.rgb(0xFFDBA0) : Color.white.opacity(0.13)))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                LinearGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x343E69), LedgerPalette.rgb(0x191E38)]),
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(reviewOnly ? LedgerLocalization.text("查看全部") : LedgerLocalization.text("待核对的账单")))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAddTraits(reviewOnly ? .isSelected : [])
    }

    private func dateGroup(_ date: Date, bills: [LedgerExpectedBill], today: Date) -> some View {
        let dateText = (date == today ? LedgerLocalization.text("今天") + " · " : "") + LedgerLocalization.date(date)
        return VStack(alignment: .leading, spacing: 8) {
            Text(dateText)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.muted)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(bills) { bill in
                    billRow(bill, dateText: dateText)
                    if bill.isScheduled, let onRecordCharge = onRecordCharge,
                       let draft = CalendarPaymentDraft(subscription: bill.subscription, billing: bill.summary,
                                                        in: snapshot, on: today, useToday: true) {
                        recordButton(draft, dateText: dateText, action: onRecordCharge)
                    }
                    if bill.id != bills.last?.id {
                        Divider().padding(.horizontal, 14).accessibilityHidden(true)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LedgerPalette.panel))
        }
    }

    private func billRow(_ bill: LedgerExpectedBill, dateText: String) -> some View {
        let amount = LedgerFormatting.amount(bill.amount, currencyCode: bill.currencyCode)
        let amounts = recordedAmounts(bill)
        let status = billStatus(bill)
        return Button {
            onReview(bill.subscription, bill.date)
        } label: {
            HStack(spacing: 12) {
                if stacks || amount.count > 14 {
                    VStack(alignment: .leading, spacing: 8) {
                        billName(bill, recorded: amounts)
                        billQuote(bill, amount: amount, status: status, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                } else {
                    billName(bill, recorded: amounts)
                    Spacer(minLength: 10)
                    billQuote(bill, amount: amount, status: status, alignment: .trailing)
                }
                Image(systemName: layoutDirection.ledgerForwardChevron)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text(bill.subscription.name + " · " + dateText))
        .accessibilityValue(Text(([bill.currencyCode + " " + amount, status] + amounts).joined(separator: " · ")))
        .accessibilityHint(Text("打开账单核对"))
    }

    private func recordButton(_ draft: CalendarPaymentDraft, dateText: String,
                              action: @escaping (CalendarPaymentDraft) -> Void) -> some View {
        let balance = LedgerFormatting.amount(draft.amount, currencyCode: draft.currencyCode)
        return Button {
            guard draft.date <= LedgerCalendar.current.startOfDay(for: Date()) else { return }
            action(draft)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill").accessibilityHidden(true)
                Text(LedgerLocalization.text("记录支付") + " · " + balance)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundColor(LedgerPalette.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(LedgerPalette.accentFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .accessibilityLabel(Text("记录支付"))
        .accessibilityValue(Text([draft.subscription.name, dateText, draft.currencyCode, balance].joined(separator: " · ")))
        .accessibilityHint(Text("按已确认的账单填写实际金额和日期。"))
    }

    private func billName(_ bill: LedgerExpectedBill, recorded: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(bill.subscription.name)
                .font(.headline)
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !recorded.isEmpty {
                Text(recorded.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !bill.isScheduled {
                Text("原核对记录")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
            }
        }
    }

    private func billStatus(_ bill: LedgerExpectedBill) -> String {
        if bill.isScheduled, bill.summary.state == .partiallyPaid, bill.date > today,
           let remaining = CalendarPaymentDraft.unambiguousBalance(for: bill.subscription, billing: bill.summary,
                                                                    in: snapshot, on: today) {
            return LedgerLocalization.text("尚待支付") + " " + LedgerFormatting.amount(remaining, currencyCode: bill.currencyCode)
        }
        return bill.summary.state.title
    }

    private func billQuote(_ bill: LedgerExpectedBill, amount: String, status: String,
                           alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text("\(bill.currencyCode) \(amount)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(status)
                .font(.footnote.weight(.medium))
                .foregroundColor(statusColor(bill))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func recordedAmounts(_ bill: LedgerExpectedBill) -> [String] {
        var amounts: [String] = []
        if bill.summary.paid > 0 {
            amounts.append(LedgerLocalization.format("已记付款 %@", LedgerFormatting.amount(bill.summary.paid, currencyCode: bill.currencyCode)))
        }
        if bill.summary.refunded > 0 {
            amounts.append(LedgerLocalization.format("退款 %@", LedgerFormatting.amount(bill.summary.refunded, currencyCode: bill.currencyCode)))
        }
        return amounts
    }

    private func statusColor(_ bill: LedgerExpectedBill) -> Color {
        if Self.needsReview(bill, through: today) { return LedgerPalette.warning }
        switch bill.summary.state {
        case .paid, .partiallyPaid, .refunded, .partiallyRefunded, .refundRecorded: return LedgerPalette.accent
        default: return LedgerPalette.muted
        }
    }
}

// The bright arc shows the share still needing review. The marker uses
// the same local coordinates as the track on both LTR and RTL devices.
private struct BillReviewOrbit: View {
    let fraction: CGFloat

    var body: some View {
        let gold = LedgerPalette.rgb(0xFFD79C)
        let light = fraction == 0 ? LedgerPalette.rgb(0x8FE4D4) : gold
        return ZStack {
            Circle().stroke(Color.white.opacity(0.24), lineWidth: 3)
            if fraction > 0 {
                Circle().trim(from: 0, to: fraction)
                    .stroke(light, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle().fill(gold).frame(width: 7, height: 7)
                    .shadow(color: gold, radius: 4)
                    .offset(y: -23)
                    .rotationEffect(.degrees(360 * Double(fraction)))
            }
            Image(systemName: fraction == 0 ? "checkmark" : "sparkle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(light)
        }
        .frame(width: 46, height: 46)
        .padding(4)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}
