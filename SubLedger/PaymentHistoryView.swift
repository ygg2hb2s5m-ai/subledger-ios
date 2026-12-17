import SwiftUI

struct PaymentHistoryView: View {
    let snapshot: LedgerSnapshot
    let selected: Subscription?
    let onSave: (LedgerPayment) throws -> Void
    let onDelete: (UUID) throws -> Void

    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.overviewCurrency) private var currency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var direction
    @EnvironmentObject private var rateBook: LedgerRateBook
    @AppStorage("cardHaptics") private var haptics = true
    @State private var payments: [LedgerPayment]
    @State private var month: BillingDay?
    @State private var today = Date()
    @State private var kind: LedgerPayment.Kind?
    @State private var query = ""
    @State private var searching = false
    @State private var editing: LedgerPayment?
    @State private var showsEditor = false
    @State private var showsComparison = false
    @State private var preparing = false
    @State private var export: StatementPDF?
    @State private var exportFailed = false
    #if DEBUG
    @State private var pdfPreview: UIImage?
    #endif

    init(snapshot: LedgerSnapshot, selected: Subscription?, month: Date? = nil,
         onSave: @escaping (LedgerPayment) throws -> Void, onDelete: @escaping (UUID) throws -> Void) {
        self.snapshot = snapshot
        self.selected = selected
        self.onSave = onSave
        self.onDelete = onDelete
        let calendar = LedgerCalendar.current
        _payments = State(initialValue: snapshot.payments)
        _month = State(initialValue: month.map { BillingDay($0, calendar: calendar) })
    }

    private var calendar: Calendar { LedgerCalendar.current }
    private var period: Date? { month?.date(in: calendar) }

    var body: some View {
        let report = LedgerStatement(payments: payments, month: period, today: today, calendar: calendar,
                                     rates: rateBook.rates, currency: currency, query: query, kind: kind,
                                     subscriptionID: selected?.id)
        return LedgerSheetNavigation {
            ScrollView {
                VStack(spacing: 14) {
                    monthBar(payments)
                    StatementReceipt(statement: report, scope: selected?.name, onStep: step) {
                        if haptics { LedgerPlatform.selectionFeedback() }
                        showsComparison = true
                    }
                    conversionNote(report)
                    if let adjustment = report.adjustmentText(localization: .current) {
                        Text(adjustment)
                            .font(.footnote.monospacedDigit()).foregroundColor(LedgerPalette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    filters
                    if searching { searchField }
                    if report.isFiltered { filterNote }
                    if !report.hasEntries {
                        noEntries(report)
                    } else if !report.rows.isEmpty {
                        transactionList(report.rows)
                    }
                    if !report.futureRows.isEmpty {
                        Text("未来交易不计入合计").font(.footnote).foregroundColor(.secondary)
                        transactionList(report.futureRows)
                    }
                    Text("已按交易日期汇总，保留原始币种。")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundColor(LedgerPalette.muted)
                        .padding(.vertical, 4)
                }
                .frame(maxWidth: 530)
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .background(LedgerPalette.canvas.ignoresSafeArea())
            .background(entryLink)
            .background(comparisonLink(report))
            .navigationTitle(month == nil ? LedgerLocalization.text("支付记录") : LedgerLocalization.text("月度账单"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { presentationMode.wrappedValue.dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("关闭"))
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { share(report) } label: {
                        if preparing { ProgressView() }
                        else { Image(systemName: "square.and.arrow.up") }
                    }
                    .accessibilityLabel(Text("导出 PDF"))
                    .disabled(report.rows.isEmpty || preparing)
                    if !report.isFutureMonth && (selected != nil || !snapshot.subscriptions.isEmpty) {
                        Button { openEntry(nil) } label: { Image(systemName: "plus") }
                            .accessibilityLabel(Text("记录支付或退款"))
                    }
                }
            }
            .sheet(item: $export) { file in
                StatementPDFShare(document: file) { export = nil }
            }
            .alert(isPresented: $exportFailed) {
                Alert(title: Text("生成账单失败，请重试。"), dismissButton: .default(Text("好")))
            }
        }
        .onChange(of: snapshot.payments) { payments = $0 }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesStatement) { checkStatement(report) }
        .overlay(Group {
            if let image = pdfPreview {
                ZStack {
                    Color(UIColor.systemGray5).ignoresSafeArea()
                    Image(uiImage: image).resizable().scaledToFit().padding(8)
                }
                .ledgerSmokeVisibility(true) { LedgerSimulatorSmoke.mark("statement-pdf") }
            }
        })
        #endif
    }

    // Build the day index only when the user opens the comparison, never
    // while typing a search or swiping through statement months.
    private func comparisonLink(_ report: LedgerStatement) -> some View {
        NavigationLink(destination: Group {
            if showsComparison {
                if let index = LedgerMonthComparison(statement: report, today: today, calendar: calendar, rates: rateBook.rates) {
                    MonthComparisonView(index: index, statement: report, scope: selected?.name,
                                        subscriptions: snapshot.subscriptions, payments: payments,
                                        onSave: savePayment, onDelete: deletePayment)
                } else {
                    Text("暂无支付或退款记录").foregroundColor(LedgerPalette.muted)
                }
            }
        }, isActive: $showsComparison) { EmptyView() }.hidden()
    }

    private var entryLink: some View {
        NavigationLink(destination: Group {
            if showsEditor {
                PaymentEntryView(payment: editing, selected: selected, subscriptions: snapshot.subscriptions,
                                 initialDate: suggestedDate, initialKind: kind ?? .paid, payments: payments,
                                 onSave: savePayment, onDelete: deletePayment)
                    #if DEBUG
                    .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesStatement && LedgerSimulatorSmoke.arguments.contains("--statement-entry-smoke")) {
                        if editing != nil { LedgerSimulatorSmoke.mark("statement-entry") }
                    }
                    #endif
            }
        }, isActive: $showsEditor) { EmptyView() }.hidden()
    }

    private var suggestedDate: Date {
        guard let period = period, period < today,
              !calendar.isDate(period, equalTo: today, toGranularity: .month) else { return today }
        return period
    }

    private func openEntry(_ payment: LedgerPayment?) {
        editing = payment
        showsEditor = true
    }

    private func share(_ report: LedgerStatement) {
        guard !preparing, !report.rows.isEmpty else { return }
        preparing = true
        StatementPDF.make(statement: report) { result in
            preparing = false
            if let document = result { export = document } else { exportFailed = true }
        }
    }

    private func monthBar(_ source: [LedgerPayment]) -> some View {
        HStack(spacing: 6) {
            monthArrow(-1)
            Spacer(minLength: 0)
            Menu {
                Button("查看本月") { selectMonth(today) }
                Button("全部时间") { selectMonth(nil) }
                Divider()
                ForEach(recordedMonths(source), id: \.self) { date in
                    Button(LedgerLocalization.date(date, template: "yMMMM")) { selectMonth(date) }
                }
            } label: {
                HStack(spacing: 7) {
                    Text(period.map { LedgerLocalization.date($0, template: "yMMMM") } ?? LedgerLocalization.text("全部时间"))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundColor(LedgerPalette.ink)
                .frame(minHeight: 44)
            }
            .accessibilityHint(Text("跳到日期"))
            Spacer(minLength: 0)
            monthArrow(1)
        }
    }

    private func recordedMonths(_ source: [LedgerPayment]) -> [Date] {
        let cal = calendar
        guard let now = LedgerStatement.month(byAdding: 0, to: today, calendar: cal) else { return [] }
        let current = BillingDay(now, calendar: cal)
        let keys = Set(source.compactMap { payment -> Int? in
            if let id = selected?.id, payment.subscriptionID != id { return nil }
            let day = payment.transactionDay
            guard (day.year, day.month) < (current.year, current.month) else { return nil }
            return day.year * 100 + day.month
        })
        return keys.sorted(by: >).prefix(24).compactMap { value in
            cal.date(from: DateComponents(year: value / 100, month: value % 100, day: 1))
        }
    }

    private func monthArrow(_ offset: Int) -> some View {
        let enabled = destination(offset) != nil
        return Button { step(offset) } label: {
            Image(systemName: offset < 0 ? direction.ledgerBackChevron : direction.ledgerForwardChevron)
                .font(.body.weight(.semibold))
                .foregroundColor(enabled ? LedgerPalette.ink : LedgerPalette.muted.opacity(0.38))
                .frame(width: 38, height: 38)
                .background(Circle().fill(LedgerPalette.panel))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(offset < 0 ? LedgerLocalization.text("上个月") : LedgerLocalization.text("下个月")))
        .disabled(!enabled)
        .opacity(month == nil ? 0 : 1)
        .accessibilityHidden(month == nil)
    }

    private func destination(_ offset: Int) -> Date? {
        guard let date = period,
              let next = LedgerStatement.month(byAdding: offset, to: date, calendar: calendar),
              next <= today || offset < 0 else { return nil }
        return next
    }

    private func step(_ offset: Int) {
        if let next = destination(offset) { selectMonth(next) }
    }

    private func selectMonth(_ date: Date?) {
        if haptics { LedgerPlatform.selectionFeedback() }
        let next = date.map { BillingDay($0, calendar: calendar) }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { month = next }
        LedgerPlatform.announce(date.map { LedgerLocalization.date($0, template: "yMMMM") } ?? LedgerLocalization.text("全部时间"))
    }

    private var filters: some View {
        HStack(spacing: 10) {
            if sizeCategory.isAccessibilityCategory {
                Menu {
                    transactionPicker
                } label: {
                    Label(kind?.title ?? LedgerLocalization.text("全部"), systemImage: "line.horizontal.3.decrease.circle")
                }
                Spacer()
            } else {
                transactionPicker.pickerStyle(SegmentedPickerStyle())
            }
            Button {
                if searching { query = "" }
                searching.toggle()
            } label: {
                Image(systemName: searching ? "xmark" : "magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundColor(LedgerPalette.ink)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(LedgerPalette.panel))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityLabel(Text(searching ? LedgerLocalization.text("清除搜索") : LedgerLocalization.text("搜索订阅、币种或支付方式")))
        }
    }

    private var transactionPicker: some View {
        Picker("支付与退款", selection: $kind) {
            Text("全部").tag(nil as LedgerPayment.Kind?)
            ForEach(LedgerPayment.Kind.allCases) { item in
                Text(item.title).tag(Optional(item))
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            LedgerCapsuleSearchEntry(text: $query, placeholder: LedgerLocalization.text("搜索订阅"))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityLabel(Text("搜索订阅、币种或支付方式"))
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("清除搜索"))
            }
        }
        .foregroundColor(LedgerPalette.muted)
        .padding(.leading, 15)
        .frame(minHeight: 46)
        .background(Capsule().fill(LedgerPalette.panel))
    }

    private var filterNote: some View {
        HStack(spacing: 12) {
            Text("仅显示符合筛选条件的记录")
                .font(.footnote).foregroundColor(LedgerPalette.muted)
            Spacer(minLength: 0)
            Button("重置") { clearFilters() }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    private func clearFilters() {
        query = ""
        kind = nil
        searching = false
    }

    @ViewBuilder private func conversionNote(_ report: LedgerStatement) -> some View {
        if !report.missing.isEmpty {
            Label(LedgerLocalization.format("缺少汇率 · %@", report.missing.joined(separator: ", ")),
                  systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundColor(LedgerPalette.warning)
        } else if report.showsRateDate {
            Label(report.conversionCaption(includingComparison: true), systemImage: "info.circle")
                .font(.footnote.monospacedDigit()).foregroundColor(LedgerPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private func noEntries(_ report: LedgerStatement) -> some View {
        VStack(spacing: 10) {
            Image(systemName: report.isFiltered ? "magnifyingglass" : "doc.text")
                .font(.title).foregroundColor(LedgerPalette.accent)
                .accessibilityHidden(true)
            if report.isFiltered {
                Text("没有匹配的交易")
            } else {
                Text(report.month == nil ? LedgerLocalization.text("还没有支付或退款记录。") : LedgerLocalization.text("这个月还没有支付或退款记录。"))
                if report.isFutureMonth {
                    Button("查看本月") { selectMonth(today) }
                        .font(.headline)
                        .frame(minHeight: 44)
                } else if selected != nil || !snapshot.subscriptions.isEmpty {
                    Button("记录支付或退款") { openEntry(nil) }
                        .font(.headline)
                        .frame(minHeight: 44)
                } else {
                    Text("添加订阅后即可记录新支付或退款。")
                }
            }
        }
        .foregroundColor(LedgerPalette.muted)
        .multilineTextAlignment(.center)
        .padding(.vertical, 26)
    }

    private func transactionList(_ entries: [LedgerPayment]) -> some View {
        let records = Dictionary(snapshot.subscriptions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return LazyVStack(spacing: 0) {
            ForEach(entries) { entry in
                Button { openEntry(entry) } label: {
                    StatementTransactionRow(payment: entry, subscription: records[entry.subscriptionID], showYear: month == nil)
                }
                .buttonStyle(PlainButtonStyle())
                if entry.id != entries.last?.id {
                    Divider().padding(.leading, 65)
                }
            }
        }
        .background(LedgerPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func savePayment(_ payment: LedgerPayment) throws {
        try onSave(payment)
        if let index = payments.firstIndex(where: { $0.id == payment.id }) {
            payments[index] = payment
        } else { payments.append(payment) }
        // Never widen the next export after an edit. A record that no longer
        // matches the active period or filters simply leaves these results.
        if !showsComparison && editing == nil && period != nil { month = BillingDay(payment.date, calendar: calendar) }
    }

    private func deletePayment(_ id: UUID) throws {
        try onDelete(id)
        payments.removeAll { $0.id == id }
    }

    #if DEBUG
    private func checkStatement(_ statement: LedgerStatement) {
        guard statement.net != nil, statement.paidCount > 0, statement.refundCount > 0 else { return }
        if LedgerSimulatorSmoke.arguments.contains("--compare-smoke") {
            DispatchQueue.main.async { showsComparison = true }
        } else if LedgerSimulatorSmoke.arguments.contains("--refund-smoke") || LedgerSimulatorSmoke.arguments.contains("--original-smoke") {
            if editing == nil, let paid = statement.rows.first(where: { $0.kind == .paid && $0.id.uuidString.hasSuffix("0101") }) {
                DispatchQueue.main.async { openEntry(paid) }
            }
        } else if LedgerSimulatorSmoke.arguments.contains("--statement-entry-smoke") {
            if editing == nil, let refund = statement.rows.first(where: { $0.kind == .refund }) {
                DispatchQueue.main.async { openEntry(refund) }
            }
        } else if LedgerSimulatorSmoke.arguments.contains("--statement-pdf-smoke") {
            guard StatementPDF.verify(statement: statement) else { return }
            pdfPreview = StatementPDF.preview(statement: statement)
        } else {
            LedgerSimulatorSmoke.mark("statement")
        }
    }
    #endif
}

struct StatementTransactionRow: View {
    let payment: LedgerPayment
    let subscription: Subscription?
    let showYear: Bool
    @Environment(\.sizeCategory) private var sizeCategory
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""

    var body: some View {
        HStack(spacing: 12) {
            thumbnail.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if sizeCategory.isAccessibilityCategory {
                    name
                    price
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        name
                        Spacer(minLength: 0)
                        price.layoutPriority(1)
                    }
                }
                Text(subtitle)
                    .foregroundColor(LedgerPalette.muted)
                    .font(.footnote)
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
                if let saved = payment.settlement {
                    Label(saved.caption(amount: payment.amount), systemImage: "lock.fill")
                        .font(.caption.monospacedDigit()).foregroundColor(LedgerPalette.muted)
                }
                if let billed = payment.billingDate, !LedgerCalendar.current.isDate(billed, inSameDayAs: payment.date) {
                    Text(LedgerLocalization.text("关联账单") + " · " + LedgerLocalization.date(billed))
                        .font(.caption).foregroundColor(LedgerPalette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var thumbnail: some View {
        let category = subscription?.cardTheme ?? subscription?.category ?? .other
        let preset = CardBackgroundCatalog.resolved(appearance: subscription?.appearance, defaultID: defaultPreset, category: category)
        return Group {
            if let image = preset.orbitAssetName, subscription?.appearance?.imageData == nil, subscription != nil {
                Image(image).resizable().scaledToFill()
            } else {
                Image(systemName: category.symbol).foregroundColor(LedgerPalette.accent)
            }
        }
        .frame(width: 39, height: 39)
        .background(LedgerPalette.accentFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var name: some View {
        Text(payment.subscriptionName)
            .font(.body.weight(.semibold))
            .foregroundColor(LedgerPalette.ink)
            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
    }

    private var price: some View {
        Text(LedgerFormatting.amount(payment.amount, currencyCode: payment.currencyCode))
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundColor(payment.kind == .refund ? LedgerPalette.accent : LedgerPalette.ink)
            .minimumScaleFactor(0.65)
            .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 1)
    }

    private var subtitle: String {
        let date = LedgerLocalization.date(payment.date, template: showYear ? "yMMMd" : "MMMd")
        return [date, payment.kind.title, payment.paymentMethod].compactMap { $0 }.joined(separator: " · ")
    }
}

struct PaymentHistoryRow: View {
    let payment: LedgerPayment
    var showsDate = true

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(payment.subscriptionName)
                .font(.headline)
                .foregroundColor(.primary)
            Text("\(payment.kind.title) · \(LedgerFormatting.amount(payment.amount, currencyCode: payment.currencyCode))")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(payment.kind == .refund ? LedgerPalette.accent : .primary)
            if showsDate {
                Text(payment.date, style: .date)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            if let billingDate = payment.billingDate {
                HStack(spacing: 5) {
                    Text("关联账单")
                    Text(billingDate, style: .date)
                }
                .font(.subheadline)
                .foregroundColor(.secondary)
            }
            if let method = payment.paymentMethod {
                Text(method)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

// The card and calendar both open a proposal. The scheduled date and currency
// identify the bill even when the actual transaction happened on another day.
struct CalendarPaymentDraft {
    let id = UUID()
    let subscription: Subscription
    let date: Date
    let transactionDate: Date
    let amount: Decimal
    let currencyCode: String
    private let quote: Decimal
    var alreadyPaid: Decimal { quote - amount }

    init?(subscription: Subscription, billing: LedgerBillingSummary, in snapshot: LedgerSnapshot, on today: Date,
          useToday: Bool = false) {
        let day = LedgerCalendar.current.startOfDay(for: today)
        guard billing.state != .notDue, billing.dueDate <= day,
              subscription.nextRenewal(on: billing.dueDate) == billing.dueDate,
              let balance = Self.unambiguousBalance(for: subscription, billing: billing, in: snapshot, on: today) else { return nil }
        self.subscription = subscription
        date = billing.dueDate
        // An older bill can still be reviewed when there is an unrelated
        // unlinked charge today. Do not propose a date validation will reject.
        let ambiguousToday = useToday && snapshot.payments.contains {
            $0.subscriptionID == subscription.id && $0.billingDate == nil && $0.date == day
        }
        transactionDate = useToday && !ambiguousToday ? day : billing.dueDate
        quote = billing.quotedAmount
        amount = balance
        currencyCode = billing.currencyCode
    }

    // Details may preview a future balance. Only the initializer above can
    // turn a due or overdue bill into a payment proposal.
    static func unambiguousBalance(for subscription: Subscription, billing: LedgerBillingSummary,
                                   in snapshot: LedgerSnapshot, on today: Date) -> Decimal? {
        let calendar = LedgerCalendar.current
        let through = calendar.startOfDay(for: today)
        guard billing.state == .notDue || billing.state == .unconfirmed || billing.state == .partiallyPaid,
              billing.review == nil || billing.review?.state == .pending,
              billing.quotedAmount > billing.paid,
              LedgerValidation.currencyCodes.contains(billing.currencyCode) else { return nil }

        // The summary ignores other currencies, future transactions and
        // unlinked payments. Leave ambiguous cases to the regular review flow.
        lazy var nextBill: Date? = {
            guard subscription.cycle != .once,
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: billing.dueDate) else { return nil }
            return subscription.nextRenewal(on: nextDay, calendar: calendar)
        }()
        guard !snapshot.payments.contains(where: { payment in
            guard payment.subscriptionID == subscription.id else { return false }
            if let bill = payment.billingDate {
                return bill == billing.dueDate && (payment.currencyCode != billing.currencyCode || payment.date > through)
            }
            // An unlinked payment or refund later in this billing period may
            // already cover the balance. Keep adjacent periods independent.
            if payment.date == billing.dueDate { return true }
            guard payment.date > billing.dueDate, payment.date <= through else { return false }
            return nextBill.map { payment.date < $0 } ?? true
        }) else { return nil }
        return billing.quotedAmount - billing.paid
    }

    func validate(_ entry: LedgerPayment, in snapshot: LedgerSnapshot, on today: Date = Date()) throws {
        guard entry.id == id, entry.subscriptionID == subscription.id, entry.kind == .paid,
              entry.billingDate == date, entry.currencyCode == currencyCode,
              entry.date <= LedgerCalendar.current.startOfDay(for: today),
              !snapshot.payments.contains(where: {
                  $0.id == id || ($0.subscriptionID == subscription.id && $0.billingDate == nil && $0.date == entry.date)
              }),
              let current = snapshot.subscriptions.first(where: { $0.id == subscription.id }),
              current.nextRenewal(on: date) == date else { throw Issue.changed }

        let billing = LedgerAnalytics.billingSummary(for: current, dueOn: date, in: snapshot, on: today)
        guard let latest = CalendarPaymentDraft(subscription: current, billing: billing, in: snapshot, on: today),
              latest.quote == quote, latest.amount == amount, latest.currencyCode == currencyCode else { throw Issue.changed }
        guard entry.amount > 0, entry.amount <= amount else { throw Issue.amount }
    }

    private enum Issue: LocalizedError {
        case changed, amount
        var errorDescription: String? {
            switch self {
            case .changed: return LedgerLocalization.text("账单已变化，请重新核对。")
            case .amount: return LedgerLocalization.text("金额必须大于零且不能超过账单未付余额。")
            }
        }
    }
}

struct PaymentEntryView: View {
    // Compare exactly what the form edits, including incomplete amount text.
    // The date pickers edit calendar days, not the time of day.
    private struct Draft: Equatable {
        let subscriptionID: UUID?
        let kind: LedgerPayment.Kind
        let date: BillingDay
        let billingDate: BillingDay?
        let amount: String
        let currencyCode: String
        let method: String
        let refundOf: UUID?
        let settlement: LedgerSettlementDraft
    }

    let payment: LedgerPayment?
    let selected: Subscription?
    let subscriptions: [Subscription]
    let onSave: (LedgerPayment) throws -> Void
    let onDelete: (UUID) throws -> Void
    private let showsCancel: Bool
    private let defaultCurrency: String
    private let calendarDraft: CalendarPaymentDraft?
    private let original: LedgerPayment?
    @State private var refundIndex: LedgerRefundIndex
    private var localPayments: [LedgerPayment] { refundIndex.payments }
    @State private var chosenSource: LedgerPayment?
    @State private var presentingRefund = false
    @State private var entryID = UUID()

    @Environment(\.presentationMode) private var presentationMode
    @State private var subscriptionID: UUID?
    @State private var suggestedSubscriptionID: UUID?
    @State private var kind: LedgerPayment.Kind
    @State private var date: Date
    @State private var billingDate: Date?
    @State private var amount: String
    @State private var currencyCode: String
    @State private var method: String
    @State private var initialDraft: Draft?
    @State private var alert: PaymentEntryAlert?
    @State private var didSubmit = false
    @State private var settlement: LedgerSettlementDraft
    @Environment(\.overviewCurrency) private var overviewCurrency
    @EnvironmentObject private var rateBook: LedgerRateBook

    init(
        payment: LedgerPayment?, selected: Subscription?, subscriptions: [Subscription],
        initialDate: Date = Date(), initialKind: LedgerPayment.Kind = .paid,
        showsCancel: Bool = false, calendarDraft: CalendarPaymentDraft? = nil,
        payments: [LedgerPayment] = [], original: LedgerPayment? = nil,
        proposedAmount: Decimal? = nil,
        onSave: @escaping (LedgerPayment) throws -> Void, onDelete: @escaping (UUID) throws -> Void
    ) {
        self.payment = payment
        _settlement = State(initialValue: LedgerSettlementDraft(payment: payment))
        self.original = original
        let fixedID = payment?.subscriptionID ?? original?.subscriptionID ?? selected?.id
        let history = fixedID.map { id in payments.filter { $0.subscriptionID == id } } ?? payments
        _refundIndex = State(initialValue: LedgerRefundIndex(payments: history))
        _chosenSource = State(initialValue: nil)
        self.calendarDraft = calendarDraft
        self.selected = selected
        self.subscriptions = subscriptions.sorted { lhs, rhs in
            let comparison = lhs.name.localizedStandardCompare(rhs.name)
            return comparison == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : comparison == .orderedAscending
        }
        self.onSave = onSave
        self.onDelete = onDelete
        self.showsCancel = showsCancel

        let defaultCurrency = Locale.current.currencyCode.flatMap { code in
            LedgerValidation.currencyCodes.contains(code) ? code : nil
        } ?? "CNY"
        self.defaultCurrency = defaultCurrency
        _subscriptionID = State(initialValue: payment?.subscriptionID ?? original?.subscriptionID ?? selected?.id)
        _suggestedSubscriptionID = State(initialValue: selected?.id)
        _kind = State(initialValue: payment?.kind ?? (original == nil ? initialKind : .refund))
        _date = State(initialValue: payment?.date ?? calendarDraft?.transactionDate ?? initialDate)
        _billingDate = State(initialValue: payment?.billingDate ?? original?.billingDate ?? calendarDraft?.date)
        let initialAmount = payment?.amount ?? calendarDraft?.amount ?? proposedAmount
        var amountText = initialAmount.map { LedgerAmountInput.format($0) } ?? ""
        #if DEBUG
        if original != nil, LedgerSimulatorSmoke.verifiesStatement, LedgerSimulatorSmoke.arguments.contains("--refund-smoke") {
            amountText = LedgerAmountInput.format(3)
        }
        #endif
        _amount = State(initialValue: amountText)
        _currencyCode = State(initialValue: payment?.currencyCode ?? original?.currencyCode ?? calendarDraft?.currencyCode ?? selected?.currencyCode ?? defaultCurrency)
        _method = State(initialValue: payment == nil ? (original?.paymentMethod ?? selected?.paymentMethod ?? "") : payment?.paymentMethod ?? "")
    }

    private var currentDraft: Draft {
        let calendar = LedgerCalendar.current
        return Draft(subscriptionID: subscriptionID, kind: kind,
                     date: BillingDay(date, calendar: calendar),
                     billingDate: billingDate.map { BillingDay($0, calendar: calendar) },
                     amount: amount, currencyCode: currencyCode, method: method, refundOf: source?.id,
                     settlement: settlement)
    }

    private var hasChanges: Bool {
        guard let initialDraft = initialDraft else { return false }
        return currentDraft != initialDraft
    }

    private func requestDismiss() {
        if hasChanges { alert = .discard }
        else { presentationMode.wrappedValue.dismiss() }
    }

    private var fixedLink: Bool { original != nil || payment?.refundOf != nil }

    private var source: LedgerPayment? {
        guard kind == .refund else { return nil }
        if let original = original { return original }
        if let id = payment?.refundOf { return localPayments.first { $0.id == id } }
        guard chosenSource?.subscriptionID == subscriptionID else { return nil }
        return chosenSource
    }

    private var recordedPayment: LedgerPayment? {
        guard let record = payment, record.kind == .paid, kind == .paid else { return nil }
        return record
    }

    var body: some View {
        let protectsDraft = hasChanges
        let index = refundIndex
        let linked = recordedPayment.map { index.refunds(for: $0) } ?? []
        return Form {
            if let draft = calendarDraft {
                billSection(draft)
            } else if let paid = recordedPayment, paid.amount > 0, paid.date <= Date() {
                paymentSummary(paid, index: index, linked: linked)
            } else if !fixedLink {
                associationSection
            }
            if let paid = source {
                let available = index.remaining(for: paid, excluding: payment?.id)
                let entered = LedgerValidation.parseAmount(amount)
                receipt(paid, available: available, draft: entered ?? 0,
                        invalid: date < paid.date || hasFutureDate || (!amount.isEmpty && (entered ?? 0) <= 0))
            }
            transactionFields(index, locked: !linked.isEmpty)
            if (source?.currencyCode ?? currencyCode) != overviewCurrency || payment?.settlement != nil ||
                settlement.choice == .actual {
                SettlementFields(draft: $settlement, original: payment, amount: LedgerValidation.parseAmount(amount),
                                 source: source?.currencyCode ?? currencyCode, target: overviewCurrency, kind: kind,
                                 day: currentDraft.date, rates: rateBook.history.table(on: currentDraft.date))
            }
            Section(header: Text("支付方式"), footer: Text("例如 Apple 账户或工作用卡。")) {
                TextField("支付方式简称（选填）", text: $method)
                    .accessibilityLabel(Text("支付方式简称"))
            }
            if calendarDraft == nil {
                if source != nil || !linked.isEmpty {
                    if let due = source == nil ? billingDate : source?.billingDate {
                        Section(header: Text("关联预计账单")) {
                            HStack {
                                Text("计划扣费日期")
                                Spacer()
                                Text(due, style: .date).foregroundColor(.secondary)
                            }
                        }
                    }
                } else {
                    Section(header: Text("关联预计账单"), footer: Text("实际交易日与账单原定扣费日分别保存。")) {
                        LifecycleDateField("计划扣费日期", date: $billingDate, defaultDate: date)
                    }
                }
            }
            if payment != nil {
                Section {
                    if linked.isEmpty {
                        Button("删除记录") { alert = .delete }.foregroundColor(.red)
                    } else {
                        Text("请先删除关联退款，再删除原付款。")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
        }
        .background(refundLink)
        .navigationTitle(editorTitle)
        .ledgerInlineTitle()
        .onAppear {
            // Returning from a currency or subscription picker must not rebase the edits.
            if initialDraft == nil || didSubmit {
                didSubmit = false
                initialDraft = currentDraft
            }
        }
        .ledgerProtectedEditor(protectsDraft, onClose: requestDismiss)
        .navigationBarBackButtonHidden(!showsCancel && protectsDraft)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if showsCancel || protectsDraft {
                    Button("取消", action: requestDismiss)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save)
                    .disabled(didSubmit)
            }
        }
        .alert(item: $alert, content: makeAlert)
        #if DEBUG
        .ledgerSmokeVisibility(showsCancel && LedgerSimulatorSmoke.verifiesCalendarPayment) {
            LedgerSimulatorSmoke.mark("calendar-payment", presentation: "editor",
                                      date: BillingDay(date, calendar: LedgerCalendar.current).isoString)
        }
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesStatement && (original != nil || recordedPayment != nil)) {
            if let paid = original, kind == .refund, source?.id == paid.id,
               let entered = LedgerValidation.parseAmount(amount), index.remaining(for: paid) - entered == 7.99 {
                LedgerSimulatorSmoke.mark("linked-refund")
            } else if let paid = recordedPayment, index.remaining(for: paid) == 10.99 {
                if LedgerSimulatorSmoke.arguments.contains("--original-smoke") {
                    LedgerSimulatorSmoke.mark("refund-origin")
                } else if LedgerSimulatorSmoke.arguments.contains("--refund-smoke") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { presentingRefund = true }
                }
            }
        }
        #endif
    }

    @ViewBuilder private var refundLink: some View {
        if let paid = recordedPayment {
            NavigationLink(destination: Group {
                if presentingRefund {
                    PaymentEntryView(payment: nil, selected: nil, subscriptions: subscriptions,
                                     initialKind: .refund, payments: localPayments, original: paid,
                                     onSave: { refund in
                                        try onSave(refund)
                                        if !localPayments.contains(where: { $0.id == refund.id }) {
                                            refundIndex = LedgerRefundIndex(payments: localPayments + [refund])
                                        }
                                     }, onDelete: onDelete)
                }
            }, isActive: $presentingRefund) { EmptyView() }.hidden()
        }
    }

    private func receipt(_ paid: LedgerPayment, available: Decimal, draft: Decimal?, invalid: Bool) -> some View {
        Section {
            RefundReceipt(original: paid, available: available, draft: draft, invalid: invalid)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func paymentSummary(_ paid: LedgerPayment, index: LedgerRefundIndex, linked: [LedgerPayment]) -> some View {
        let returned = paid.amount - index.remaining(for: paid)
        let adjusted = adjustedPayment(paid)
        receipt(adjusted, available: adjusted.amount - returned, draft: nil,
                invalid: LedgerValidation.parseAmount(amount) == nil || adjusted.amount < returned)
        Section(footer: Text("可退余额仅扣除关联到这笔付款的退款。")) {
            if index.remaining(for: paid) > 0 {
                Button { presentingRefund = true } label: {
                    HStack {
                        Label("记录退款", systemImage: "arrow.uturn.backward.circle.fill")
                            .foregroundColor(LedgerPalette.accent)
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.weight(.bold))
                            .foregroundColor(.secondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 34)
                    .contentShape(Rectangle())
                }
                .disabled(hasChanges)
            } else {
                Label("已全部退款", systemImage: "checkmark.circle.fill")
                    .foregroundColor(LedgerPalette.accent)
            }
        }
        if !linked.isEmpty {
            Section(header: Text("关联退款"), footer: Text("已关联退款，无法更改币种或账单日期。")) {
                ForEach(linked) { credit in
                    HStack {
                        Text(credit.date, style: .date)
                        Spacer()
                        Text(LedgerFormatting.amount(credit.amount, currencyCode: credit.currencyCode))
                            .font(.body.monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func adjustedPayment(_ paid: LedgerPayment) -> LedgerPayment {
        var entry = paid
        entry.date = date
        entry.currencyCode = currencyCode
        entry.amount = LedgerValidation.parseAmount(amount) ?? paid.amount
        return entry
    }

    private func transactionFields(_ index: LedgerRefundIndex, locked: Bool) -> some View {
        let note = kind == .refund ? LedgerLocalization.text("仅记录已收到的退款，不会向商家发起退款。")
                                    : LedgerLocalization.text("按已确认的账单填写实际金额和日期。")
        return Section(header: Text("账单内容"), footer: Text(note)) {
            if calendarDraft == nil && !fixedLink && !locked {
                Picker("类型", selection: $kind) {
                    Text(LedgerPayment.Kind.paid.title).tag(LedgerPayment.Kind.paid)
                    Text(LedgerPayment.Kind.refund.title).tag(LedgerPayment.Kind.refund)
                }
                .onChange(of: kind) { _ in chosenSource = nil }
                if kind == .refund && subscriptionID != nil {
                    originalPicker(index)
                }
            }
            paymentDateField
            HStack {
                Text(kind == .refund ? LedgerLocalization.text("退款金额") : LedgerLocalization.text("实际金额"))
                    .accessibilityHidden(true)
                TextField(LedgerAmountInput.format(0), text: $amount)
                    .ledgerDecimalInput()
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text(kind == .refund ? LedgerLocalization.text("退款金额") : LedgerLocalization.text("实际金额")))
            }
            if let paid = source {
                refundFields(paid, index: index)
            } else if let draft = calendarDraft {
                if let entered = LedgerValidation.parseAmount(amount), entered <= 0 || entered > draft.amount {
                    message("金额必须大于零且不能超过账单未付余额。")
                }
                currencyRow
            } else if locked {
                currencyRow
            } else {
                NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currencyCode)) {
                    currencyRow
                }
            }
        }
    }

    @ViewBuilder private func refundFields(_ paid: LedgerPayment, index: LedgerRefundIndex) -> some View {
        let available = index.remaining(for: paid, excluding: payment?.id)
        if date < paid.date {
            message("退款日期不能早于原付款日期。")
        }
        if let entered = LedgerValidation.parseAmount(amount), entered <= 0 || entered > available {
            message("退款金额必须大于零且不能超过可退余额。")
        }
        Button {
            amount = LedgerAmountInput.format(available)
        } label: {
            HStack {
                Text(available == paid.amount ? LedgerLocalization.text("全额退款") : LedgerLocalization.text("剩余可退"))
                Spacer()
                Text(LedgerFormatting.amount(available, currencyCode: paid.currencyCode))
                    .font(.body.monospacedDigit())
            }
            .contentShape(Rectangle())
        }
        .disabled(available <= 0)
    }

    private func message(_ key: LocalizedStringKey) -> some View {
        Text(key).font(.footnote).foregroundColor(LedgerPalette.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func originalPicker(_ index: LedgerRefundIndex) -> some View {
        // Never change the meaning of an existing refund or move it to a
        // different scheduled bill behind the user's back.
        let choices = eligiblePayments(index)
        if !choices.isEmpty {
            let choice = Binding<UUID?>(get: { chosenSource?.id }, set: { id in
                let next = choices.first { $0.id == id }
                let plan = selected ?? subscriptions.first { $0.id == subscriptionID }
                let suggested = chosenSource.map { $0.paymentMethod ?? "" } ?? (plan?.paymentMethod ?? "")
                if payment == nil && method == suggested {
                    method = next.map { $0.paymentMethod ?? "" } ?? (plan?.paymentMethod ?? "")
                }
                // Keep the denominated amount intact even if detached later.
                if let next = next { currencyCode = next.currencyCode }
                chosenSource = next
            })
            Picker("选择原付款", selection: choice) {
                Text("不关联").tag(nil as UUID?)
                ForEach(choices) { paid in
                    Text(originalLabel(paid, index: index)).tag(Optional(paid.id))
                }
            }
        }
    }

    private func eligiblePayments(_ index: LedgerRefundIndex) -> [LedgerPayment] {
        guard let id = subscriptionID else { return [] }
        return index.candidates(subscriptionID: id, excluding: payment?.id,
                                currency: payment == nil && amount.isEmpty ? nil : currencyCode, billingDate: billingDate)
    }

    private func originalLabel(_ paid: LedgerPayment, index: LedgerRefundIndex) -> String {
        let balance = LedgerFormatting.amount(index.remaining(for: paid), currencyCode: paid.currencyCode)
        let originalAmount = LedgerFormatting.amount(paid.amount, currencyCode: paid.currencyCode)
        var parts = [LedgerLocalization.date(paid.date), originalAmount]
        if let due = paid.billingDate {
            parts.append(LedgerLocalization.text("账单日期") + " " + LedgerLocalization.date(due))
        }
        if let method = paid.paymentMethod, !method.isEmpty { parts.append(method) }
        if balance != originalAmount { parts.append(LedgerLocalization.text("剩余可退") + " " + balance) }
        return parts.joined(separator: " · ")
    }

    private var editorTitle: String {
        if original != nil { return LedgerLocalization.text("记录退款") }
        if calendarDraft != nil { return LedgerLocalization.text("记录支付") }
        return payment == nil ? LedgerLocalization.text("新增支付记录") : LedgerLocalization.text("编辑支付记录")
    }

    private func billSection(_ draft: CalendarPaymentDraft) -> some View {
        let balance = LedgerFormatting.amount(draft.amount, currencyCode: draft.currencyCode)
        return Section(header: Text("关联预计账单"), footer: Text("实际交易日与账单原定扣费日分别保存。")) {
            VStack(alignment: .leading, spacing: 6) {
                Label(draft.subscription.name, systemImage: draft.subscription.category.symbol)
                    .font(.headline)
                Text(LedgerLocalization.text("计划扣费日期") + " · " + LedgerLocalization.date(draft.date))
                    .font(.subheadline).foregroundColor(.secondary)
                if draft.alreadyPaid > 0 {
                    Text(LedgerLocalization.format("已记付款 %@", LedgerFormatting.amount(draft.alreadyPaid, currencyCode: draft.currencyCode)))
                        .font(.subheadline.monospacedDigit()).foregroundColor(.secondary)
                }
                Text(LedgerLocalization.text("尚待支付") + " · " + balance)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundColor(LedgerPalette.accent)
            }
            .padding(.vertical, 5)
            .accessibilityElement(children: .combine)
        }
    }

    private var currencyRow: some View {
        HStack {
            Text("货币")
            Spacer()
            Text(currencyCode).foregroundColor(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var paymentDateField: some View {
        if hasFutureDate {
            VStack(alignment: .leading, spacing: 5) {
                Text("原记录日期")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Text(date, style: .date)
            }
            .accessibilityElement(children: .combine)
            Button("把日期改为今天") { date = Date() }
                .accessibilityHint(Text("可继续修改为更早的实际发生日期"))
        } else {
            if kind == .refund {
                DatePicker("退款日期", selection: $date, in: ...Date(), displayedComponents: .date)
            } else {
                DatePicker("实际发生日期", selection: $date, in: ...Date(), displayedComponents: .date)
            }
        }
    }

    private var hasFutureDate: Bool {
        let calendar = LedgerCalendar.current
        return calendar.startOfDay(for: date) > calendar.startOfDay(for: Date())
    }

    private var associationSection: some View {
        Section(header: Text("关联订阅")) {
            if let name = payment?.subscriptionName ?? selected?.name {
                Text(name)
            } else {
                Picker("选择订阅", selection: $subscriptionID) {
                    Text("请选择").tag(nil as UUID?)
                    ForEach(subscriptions) { record in
                        Text(subscriptionChoice(record)).tag(Optional(record.id))
                    }
                }
                .onChange(of: subscriptionID) { id in
                    applySubscriptionSuggestion(id)
                }
            }
        }
    }

    private func applySubscriptionSuggestion(_ id: UUID?) {
        chosenSource = nil
        let previous = subscriptions.first { $0.id == suggestedSubscriptionID }
        let next = subscriptions.first { $0.id == id }
        if currencyCode == (previous?.currencyCode ?? defaultCurrency) {
            currencyCode = next?.currencyCode ?? defaultCurrency
        }
        if method == (previous?.paymentMethod ?? "") {
            method = next?.paymentMethod ?? ""
        }
        suggestedSubscriptionID = id
    }

    private func subscriptionChoice(_ record: Subscription) -> String {
        let description = record.planName ?? record.billingCycleTitle
        let price = LedgerFormatting.amount(record.price(on: billingDate ?? date), currencyCode: record.currencyCode)
        return "\(record.name) · \(description) · \(price)"
    }

    private func save() {
        // Ignore a second tap during dismissal, especially for a new manual
        // transaction which would otherwise be assigned another UUID.
        guard !didSubmit else { return }
        let associated = selected ?? subscriptions.first { $0.id == subscriptionID }
        guard let id = payment?.subscriptionID ?? original?.subscriptionID ?? associated?.id,
              let name = payment?.subscriptionName ?? original?.subscriptionName ?? associated?.name else {
            alert = .error(LedgerLocalization.text("请选择这笔支付或退款关联的订阅。"))
            return
        }
        guard let amount = LedgerValidation.parseAmount(amount) else {
            alert = .error(LedgerLocalization.text("按系统数字格式输入实际金额，最多四位小数。"))
            return
        }
        guard !hasFutureDate else {
            alert = .error(LedgerLocalization.text("请选择今天或更早的实际发生日期。"))
            return
        }

        let paid = source
        guard !fixedLink || paid != nil else {
            alert = .error(LedgerLocalization.text("找不到对应的原付款，请先处理关联退款。"))
            return
        }
        if let paid = paid {
            let available = refundIndex.remaining(for: paid, excluding: payment?.id)
            guard amount > 0 && amount <= available else {
                alert = .error(LedgerLocalization.text("退款金额必须大于零且不能超过可退余额。"))
                return
            }
            guard LedgerCalendar.current.startOfDay(for: date) >= paid.date else {
                alert = .error(LedgerLocalization.text("退款日期不能早于原付款日期。"))
                return
            }
        }
        let paymentMethod = method.trimmingCharacters(in: .whitespacesAndNewlines)
        let fx: LedgerPayment.Settlement?
        do {
            let day = currentDraft.date
            fx = try settlement.resolve(original: payment, day: day, amount: amount, kind: kind,
                                        source: paid?.currencyCode ?? currencyCode, target: overviewCurrency,
                                        rates: rateBook.history.table(on: day))
        } catch {
            alert = .error(error.localizedDescription)
            return
        }
        let entry = LedgerPayment(
            id: payment?.id ?? calendarDraft?.id ?? entryID, subscriptionID: id, subscriptionName: name,
            date: date, amount: amount, currencyCode: paid?.currencyCode ?? currencyCode, kind: kind,
            paymentMethod: paymentMethod.isEmpty ? nil : paymentMethod,
            billingDate: paid == nil ? billingDate : paid?.billingDate, refundOf: paid?.id, settlement: fx
        )

        if entry.needsDuplicateCheck(in: localPayments) {
            alert = .duplicate(entry)
        } else {
            commit(entry)
        }
    }

    private func commit(_ entry: LedgerPayment) {
        guard !didSubmit else { return }
        do {
            try LedgerValidation.validate(entry)
            didSubmit = true
            try onSave(entry)
            presentationMode.wrappedValue.dismiss()
        } catch {
            didSubmit = false
            alert = .error(error.localizedDescription)
        }
    }

    private func delete() {
        guard let id = payment?.id else { return }
        do {
            try onDelete(id)
            presentationMode.wrappedValue.dismiss()
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async { alert = .error(message) }
        }
    }

    private func makeAlert(_ item: PaymentEntryAlert) -> Alert {
        switch item {
        case .duplicate(let entry):
            return Alert(
                title: Text("可能重复记账"),
                message: Text("同一订阅当天已有相同类型和金额的记录。请确认这是另一笔交易。"),
                primaryButton: .cancel(Text("继续编辑")),
                secondaryButton: .default(Text("仍然保存")) {
                    DispatchQueue.main.async { commit(entry) }
                }
            )
        case .discard:
            return Alert(
                title: Text("放弃未保存的修改？"),
                primaryButton: .destructive(Text("放弃修改")) { presentationMode.wrappedValue.dismiss() },
                secondaryButton: .cancel(Text("继续编辑"))
            )
        case .delete:
            return Alert(
                title: Text("删除这笔记录？"),
                message: Text("实际支出会根据保留的支付和退款重新计算。"),
                primaryButton: .destructive(Text("删除"), action: delete),
                secondaryButton: .cancel(Text("保留"))
            )
        case .error(let message):
            return Alert(title: Text("无法完成操作"), message: Text(message), dismissButton: .default(Text("知道了")))
        }
    }

    private enum PaymentEntryAlert: Identifiable {
        case delete, error(String), discard, duplicate(LedgerPayment)

        var id: Int {
            switch self {
            case .delete: return 0
            case .error: return 1
            case .discard: return 2
            case .duplicate: return 3
            }
        }
    }
}

private extension LedgerPayment.Settlement {
    func caption(amount: Decimal) -> String {
        guard let displayed = value(for: amount) else { return currency }
        let formatted = LedgerFormatting.amount(displayed, currencyCode: currency)
        if let quote = reference { return "≈ " + formatted + " · " + quote.day.isoString }
        return featureText("Settled", "实际结算") + " · " + formatted
    }
}

private struct SettlementFields: View {
    @Binding var draft: LedgerSettlementDraft
    let original: LedgerPayment?
    let amount: Decimal?
    let source: String
    let target: String
    let kind: LedgerPayment.Kind
    let day: BillingDay
    let rates: LedgerExchangeRates

    private var keepAllowed: Bool {
        guard let original = original else { return false }
        return day == original.transactionDay && kind == original.kind &&
            amount == original.amount && original.currencyCode == source
    }

    private var explanation: String {
        switch draft.choice {
        case .keep:
            return featureText("The saved value applies in its settlement currency. Other currencies use reference rates.", "原结算只用于对应币种，其他汇总币种按参考汇率换算。")
        case .reference:
            return featureText("The dated rate will stay with this transaction even after a rate update.", "当前显示的汇率将随交易保存。以后更新汇率也不会改变这笔结算。")
        case .actual:
            return featureText("Enter the positive amount on your bank statement, including fees. The original amount stays in its own currency.", "按银行账单填写含手续费的实际金额，无需输入负号。原始金额仍按原币种保留。")
        case .floating:
            return featureText("Only the original amount is saved. Converted totals can change when rates update.", "只保存原币金额，换算合计可能随汇率更新而变化。")
        }
    }

    var body: some View {
        Section(header: Text(featureText("Settlement", "结算金额")), footer: Text(explanation)) {
            if let saved = original?.settlement, let recorded = original?.amount {
                Label(saved.caption(amount: recorded), systemImage: "lock.fill")
                    .font(.subheadline.monospacedDigit())
            }
            Picker(selection: $draft.choice, label: Text(featureText("Conversion", "换算方式"))) {
                if original?.settlement != nil {
                    Text(featureText("Keep saved", "保留原结算")).tag(LedgerSettlementDraft.Choice.keep)
                }
                if source != target || draft.choice == .reference {
                    Text(featureText("Lock quote", "锁定参考汇率")).tag(LedgerSettlementDraft.Choice.reference)
                }
                if source != target || draft.choice == .actual {
                    Text(featureText("Bank amount", "银行实际金额")).tag(LedgerSettlementDraft.Choice.actual)
                }
                Text(featureText("No lock", "不锁定")).tag(LedgerSettlementDraft.Choice.floating)
            }
            .pickerStyle(MenuPickerStyle())
            options
        }
    }

    @ViewBuilder private var options: some View {
        switch draft.choice {
        case .actual:
            if source == target {
                Text(featureText("The original currency matches Overview. Choose No lock.", "原币与概览币种相同，请选择「不锁定」。"))
                    .foregroundColor(LedgerPalette.warning)
            } else {
                HStack {
                    Text(verbatim: target).font(.subheadline).foregroundColor(.secondary)
                    TextField(LedgerAmountInput.format(0), text: $draft.text)
                        .multilineTextAlignment(.trailing)
                        .ledgerDecimalInput()
                        .accessibilityLabel(Text(featureText("Bank amount", "银行实际金额") + " · " + target))
                }
            }
        case .reference:
            if let quote = rates.lock(from: source, to: target) {
                if let price = amount, price > 0 {
                    Text(quote.caption(amount: price)).font(.subheadline.monospacedDigit())
                }
                if rates.date > day.isoString {
                    Text(featureText("No earlier rate is saved. This quote is newer than your transaction.", "本机没有更早的汇率。该参考汇率晚于交易日。"))
                        .font(.footnote).foregroundColor(LedgerPalette.warning)
                }
            } else if source != target {
                Text(featureText("No reference rate is available. Enter the bank amount or save the original amount without a lock.", "暂无参考汇率。可填写银行实际金额，或仅保存原币金额。"))
                    .font(.footnote).foregroundColor(LedgerPalette.warning)
            }
        case .keep:
            if !keepAllowed {
                Text(LedgerSettlementDraft.Issue.revise.localizedDescription)
                    .font(.footnote).foregroundColor(LedgerPalette.warning)
            }
        case .floating:
            EmptyView()
        }
    }
}
