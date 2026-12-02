import Combine
import SwiftUI

struct ExpectedBillsView: View {
    let snapshot: LedgerSnapshot
    let onReview: (Subscription, Date) -> Void
    var onClose: (() -> Void)? = nil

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
        let groups = Dictionary(grouping: bills, by: \.date)
        let dates = groups.keys.sorted { period == .upcoming ? $0 < $1 : $0 > $1 }

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                heading
                rangeControls(range, calendar: calendar)
                if dates.isEmpty {
                    emptyState
                } else {
                    ForEach(dates, id: \.self) { date in
                        dateGroup(date, bills: groups[date] ?? [], calendar: calendar)
                    }
                }
            }
            .frame(maxWidth: 810, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Date() }
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let onClose = onClose {
                Button(action: onClose) {
                    Label("返回日历", systemImage: "chevron.left")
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
            Text("未核对的金额按当前计划估算。支付和退款来自账本记录。")
                .font(.subheadline)
                .foregroundColor(LedgerPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rangeControls(_ range: ClosedRange<Date>?, calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if sizeCategory.isAccessibilityCategory {
                periodPicker.pickerStyle(MenuPickerStyle())
            } else {
                periodPicker.pickerStyle(SegmentedPickerStyle())
            }

            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 2) {
                    windowPicker
                    dateRangeLabel(range, calendar: calendar)
                }
            } else {
                HStack(spacing: 8) {
                    dateRangeLabel(range, calendar: calendar)
                    Spacer(minLength: 6)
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

    @ViewBuilder private func dateRangeLabel(_ range: ClosedRange<Date>?, calendar: Calendar) -> some View {
        if let range = range {
            Text(LedgerLocalization.format("%@至%@", dateLabel(range.lowerBound, calendar: calendar), dateLabel(range.upperBound, calendar: calendar)))
                .font(.footnote)
                .foregroundColor(LedgerPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func dateGroup(_ date: Date, bills: [LedgerExpectedBill], calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(dateLabel(date, calendar: calendar))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.muted)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(bills) { bill in
                    billRow(bill, dateText: dateLabel(date, calendar: calendar))
                    if bill.id != bills.last?.id {
                        Divider().padding(.horizontal, 14).accessibilityHidden(true)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 16).fill(LedgerPalette.panel))
        }
    }

    private func billRow(_ bill: LedgerExpectedBill, dateText: String) -> some View {
        let amount = LedgerFormatting.amount(bill.amount, currencyCode: bill.currencyCode)
        let amounts = recordedAmounts(bill)
        return Button {
            onReview(bill.subscription, bill.date)
        } label: {
            HStack(spacing: 12) {
                if sizeCategory.isAccessibilityCategory {
                    VStack(alignment: .leading, spacing: 8) {
                        billName(bill, recorded: amounts)
                        billQuote(bill, amount: amount, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                } else {
                    billName(bill, recorded: amounts)
                    Spacer(minLength: 10)
                    billQuote(bill, amount: amount, alignment: .trailing)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("\(bill.subscription.name)，\(dateText)"))
        .accessibilityValue(Text(([bill.currencyCode + " " + amount, bill.summary.state.title] + amounts).joined(separator: "，")))
        .accessibilityHint(Text("打开账单核对"))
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

    private func billQuote(_ bill: LedgerExpectedBill, amount: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text("\(bill.currencyCode) \(amount)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(LedgerPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(bill.summary.state.title)
                .font(.footnote.weight(.medium))
                .foregroundColor(statusColor(bill.summary.state))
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

    private func statusColor(_ state: LedgerBillingSummary.State) -> Color {
        switch state {
        case .failed, .retrying, .disputed, .unconfirmed, .refundPending, .partiallyPaid:
            return LedgerPalette.warning
        case .paid, .refunded, .partiallyRefunded, .refundRecorded:
            return LedgerPalette.accent
        case .notDue, .skipped, .voided:
            return LedgerPalette.muted
        }
    }

    private var emptyState: some View {
        Text("所选时段暂无预计账单。")
            .font(.subheadline)
            .foregroundColor(LedgerPalette.muted)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(LedgerPalette.panel))
    }

    private func selectedRange(calendar: Calendar) -> ClosedRange<Date>? {
        let anchor = calendar.startOfDay(for: today)
        let leadingDays = period == .upcoming ? 0 : -window
        let trailingDays = period == .upcoming ? window - 1 : -1
        guard let start = calendar.date(byAdding: .day, value: leadingDays, to: anchor),
              let end = calendar.date(byAdding: .day, value: trailingDays, to: anchor) else { return nil }
        return start...end
    }

    private func dateLabel(_ date: Date, calendar: Calendar) -> String {
        LedgerLocalization.date(date)
    }

    private enum Period: String, CaseIterable {
        case upcoming, history

        var title: String { self == .upcoming ? LedgerLocalization.text("近期计划") : LedgerLocalization.text("历史账单") }
    }
}
