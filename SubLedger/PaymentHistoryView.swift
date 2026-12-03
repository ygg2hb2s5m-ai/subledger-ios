import SwiftUI

struct PaymentHistoryView: View {
    let snapshot: LedgerSnapshot
    let selected: Subscription?
    let onSave: (LedgerPayment) throws -> Void
    let onDelete: (UUID) throws -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var payments: [LedgerPayment]

    init(
        snapshot: LedgerSnapshot,
        selected: Subscription?,
        onSave: @escaping (LedgerPayment) throws -> Void,
        onDelete: @escaping (UUID) throws -> Void
    ) {
        self.snapshot = snapshot
        self.selected = selected
        self.onSave = onSave
        self.onDelete = onDelete
        _payments = State(initialValue: snapshot.payments)
    }

    private var visiblePayments: [LedgerPayment] {
        payments.filter { selected == nil || $0.subscriptionID == selected?.id }
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    var body: some View {
        LedgerSheetNavigation {
            List {
                Section(header: Text(selected?.name ?? LedgerLocalization.text("全部订阅")), footer: Text("实际支出来自你确认的支付和退款记录。")) {
                    if selected != nil || !snapshot.subscriptions.isEmpty {
                        NavigationLink(destination: editor()) {
                            Label("记录支付或退款", systemImage: "plus.circle")
                                .foregroundColor(LedgerPalette.accent)
                        }
                    } else {
                        Text("添加订阅后即可记录新支付或退款。")
                            .foregroundColor(.secondary)
                    }
                }

                Section(header: Text("记录")) {
                    let visible = visiblePayments
                    if visible.isEmpty {
                        Text("还没有支付或退款记录。")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(visible) { payment in
                            NavigationLink(destination: editor(payment)) {
                                PaymentHistoryRow(payment: payment)
                            }
                        }
                    }
                }
            }
            .ledgerGroupedList()
            .navigationTitle("支付记录")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .onChange(of: snapshot.payments) { payments = $0 }
    }

    private func editor(_ payment: LedgerPayment? = nil) -> some View {
        PaymentEntryView(
            payment: payment,
            selected: selected,
            subscriptions: snapshot.subscriptions,
            onSave: savePayment,
            onDelete: deletePayment
        )
    }

    private func savePayment(_ payment: LedgerPayment) throws {
        try onSave(payment)
        if let index = payments.firstIndex(where: { $0.id == payment.id }) {
            payments[index] = payment
        } else {
            payments.append(payment)
        }
    }

    private func deletePayment(_ id: UUID) throws {
        try onDelete(id)
        payments.removeAll { $0.id == id }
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
            Text("\(payment.kind.title) · \(payment.currencyCode) \(LedgerFormatting.amount(payment.amount, currencyCode: payment.currencyCode))")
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

struct PaymentEntryView: View {
    let payment: LedgerPayment?
    let selected: Subscription?
    let subscriptions: [Subscription]
    let onSave: (LedgerPayment) throws -> Void
    let onDelete: (UUID) throws -> Void
    private let showsCancel: Bool
    private let defaultCurrency: String

    @Environment(\.presentationMode) private var presentationMode
    @State private var subscriptionID: UUID?
    @State private var suggestedSubscriptionID: UUID?
    @State private var kind: LedgerPayment.Kind
    @State private var date: Date
    @State private var billingDate: Date?
    @State private var amount: String
    @State private var currencyCode: String
    @State private var method: String
    @State private var alert: PaymentEntryAlert?

    init(
        payment: LedgerPayment?, selected: Subscription?, subscriptions: [Subscription],
        initialDate: Date = Date(), showsCancel: Bool = false,
        onSave: @escaping (LedgerPayment) throws -> Void, onDelete: @escaping (UUID) throws -> Void
    ) {
        self.payment = payment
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
        _subscriptionID = State(initialValue: payment?.subscriptionID ?? selected?.id)
        _suggestedSubscriptionID = State(initialValue: selected?.id)
        _kind = State(initialValue: payment?.kind ?? .paid)
        _date = State(initialValue: payment?.date ?? initialDate)
        _billingDate = State(initialValue: payment?.billingDate)
        _amount = State(initialValue: payment.map { LedgerAmountInput.format($0.amount) } ?? "")
        _currencyCode = State(initialValue: payment?.currencyCode ?? selected?.currencyCode ?? defaultCurrency)
        _method = State(initialValue: payment == nil ? selected?.paymentMethod ?? "" : payment?.paymentMethod ?? "")
    }

    var body: some View {
        Form {
            associationSection

            Section(header: Text("账单内容"), footer: Text("按已确认的账单填写实际金额和日期。")) {
                Picker("类型", selection: $kind) {
                    Text(LedgerPayment.Kind.paid.title).tag(LedgerPayment.Kind.paid)
                    Text(LedgerPayment.Kind.refund.title).tag(LedgerPayment.Kind.refund)
                }
                paymentDateField
                TextField("实际金额", text: $amount)
                    .ledgerDecimalInput()
                    .accessibilityLabel(Text("实际金额"))
                NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currencyCode)) {
                    HStack {
                        Text("货币")
                        Spacer()
                        Text(currencyCode).foregroundColor(.secondary)
                    }
                }
            }

            Section(header: Text("支付方式"), footer: Text("例如 Apple 账户或工作用卡。")) {
                TextField("支付方式简称（选填）", text: $method)
                    .accessibilityLabel(Text("支付方式简称"))
            }

            Section(header: Text("关联预计账单"), footer: Text("实际交易日与账单原定扣费日分别保存。")) {
                LifecycleDateField("计划扣费日期", date: $billingDate, defaultDate: date)
            }

            if payment != nil {
                Section {
                    Button("删除记录") { alert = .delete }
                        .foregroundColor(.red)
                }
            }
        }
        .navigationTitle(payment == nil ? LedgerLocalization.text("新增支付记录") : LedgerLocalization.text("编辑支付记录"))
        .ledgerInlineTitle()
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save)
            }
        }
        .alert(item: $alert, content: makeAlert)
        #if DEBUG
        .ledgerSmokeVisibility(showsCancel && LedgerSimulatorSmoke.verifiesCalendarPayment) {
            LedgerSimulatorSmoke.mark("calendar-payment", presentation: "editor",
                                      date: BillingDay(date, calendar: LedgerCalendar.current).isoString)
        }
        #endif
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
            DatePicker("实际发生日期", selection: $date, in: ...Date(), displayedComponents: .date)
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
        let description = record.planName ?? record.cycle.title
        let price = LedgerFormatting.amount(record.amount, currencyCode: record.currencyCode)
        return "\(record.name) · \(description) · \(record.currencyCode) \(price)"
    }

    private func save() {
        let associated = selected ?? subscriptions.first { $0.id == subscriptionID }
        guard let id = payment?.subscriptionID ?? associated?.id,
              let name = payment?.subscriptionName ?? associated?.name else {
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

        let paymentMethod = method.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = LedgerPayment(
            id: payment?.id ?? UUID(), subscriptionID: id, subscriptionName: name,
            date: date, amount: amount, currencyCode: currencyCode, kind: kind,
            paymentMethod: paymentMethod.isEmpty ? nil : paymentMethod, billingDate: billingDate
        )

        do {
            try LedgerValidation.validate(entry)
            try onSave(entry)
            presentationMode.wrappedValue.dismiss()
        } catch {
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
        case delete, error(String)

        var id: Int {
            switch self {
            case .delete: return 0
            case .error: return 1
            }
        }
    }
}
