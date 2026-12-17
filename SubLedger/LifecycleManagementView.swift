import SwiftUI

struct LifecycleManagementView: View {
    let snapshot: LedgerSnapshot
    let subscription: Subscription
    let onSave: (Subscription, String?) throws -> Void
    let onSaveReview: (LedgerBillingReview) throws -> Void
    let onDeleteReview: (LedgerBillingReview) throws -> Void
    let billingDate: Date?
    let onRecord: (CalendarPaymentDraft, LedgerPayment) throws -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var lifecycle: SubscriptionLifecycle
    @State private var trialEndDate: Date?
    @State private var reason = ""
    @State private var reviews: [LedgerBillingReview]
    @State private var alert: ManagementAlert?

    init(
        snapshot: LedgerSnapshot,
        subscription: Subscription,
        onSave: @escaping (Subscription, String?) throws -> Void,
        onSaveReview: @escaping (LedgerBillingReview) throws -> Void,
        onDeleteReview: @escaping (LedgerBillingReview) throws -> Void,
        billingDate: Date? = nil,
        onRecord: @escaping (CalendarPaymentDraft, LedgerPayment) throws -> Void
    ) {
        self.snapshot = snapshot
        self.subscription = subscription
        self.onSave = onSave
        self.onSaveReview = onSaveReview
        self.onDeleteReview = onDeleteReview
        self.billingDate = billingDate
        self.onRecord = onRecord
        _lifecycle = State(initialValue: subscription.lifecycle ?? SubscriptionLifecycle())
        _trialEndDate = State(initialValue: subscription.trialEndDate)
        _reviews = State(initialValue: snapshot.billingReviews)
    }

    private var updated: Subscription {
        var updated = subscription
        if lifecycle != (subscription.lifecycle ?? SubscriptionLifecycle()) {
            updated.lifecycle = lifecycle.isEmpty ? nil : lifecycle
        }
        updated.trialEndDate = trialEndDate
        return updated
    }

    private var hasSubscriptionChanges: Bool { updated != subscription }
    private var hasChanges: Bool { hasSubscriptionChanges || !reason.isEmpty }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                if let billingDate = billingDate { focusedReviewSection(billingDate) }
                Section(header: Text(subscription.name), footer: Text("服务商的设置或权益变化可通过管理页面核实。")) {
                    renewalPicker
                    if let url = LedgerValidation.parseManagementURL(subscription.managementURL) {
                        Link(destination: url) {
                            Label("打开商家管理页面", systemImage: "arrow.up.right.square")
                        }
                    }
                }
                entitlementSection
                trialSection
                serviceSection
                Section(header: Text("账本追踪"), footer: Text("暂停追踪会停用提醒。支出预测仍按登记的计费规则计算。")) {
                    Toggle("暂停追踪提醒", isOn: Binding(
                        get: { lifecycle.trackingPaused == true },
                        set: { lifecycle.trackingPaused = $0 ? true : nil }
                    ))
                }
                Section(header: Text("本次变更")) {
                    TextField("变更原因（选填）", text: $reason)
                }
                reviewsSection
                timelineSection
            }
            .navigationTitle("订阅生命周期")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: requestDismiss)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: requestSave).disabled(!hasSubscriptionChanges)
                }
            }
            .alert(item: $alert, content: makeAlert)
        }
        .ledgerProtectedEditor(hasChanges, onClose: requestDismiss)
        .onChange(of: snapshot.billingReviews) { reviews = $0 }
    }

    private func requestDismiss() {
        if hasChanges { alert = .discard }
        else { presentationMode.wrappedValue.dismiss() }
    }

    @ViewBuilder
    private var renewalPicker: some View {
        if subscription.cycle == .once {
            infoField("续费方式") { Text(SubscriptionLifecycle.RenewalMode.notApplicable.title) }
        } else {
            Picker("续费方式", selection: $lifecycle.renewalMode) {
                Text(LedgerLocalization.format("沿用原设置 · %@", legacyRenewalLabel)).tag(nil as SubscriptionLifecycle.RenewalMode?)
                ForEach(SubscriptionLifecycle.RenewalMode.allCases) { mode in
                    Text(mode.title).tag(Optional(mode))
                }
            }
        }
    }

    private var legacyRenewalLabel: String {
        var legacy = subscription
        legacy.lifecycle = nil
        return legacy.renewalMode.title
    }

    private var entitlementSection: some View {
        Section(header: Text("服务权益"), footer: Text("宽限期来自服务商提供的信息。扣费失败后可在账单核对中登记结果。")) {
            Picker("权益记录", selection: $lifecycle.entitlement) {
                Text("按账本日期推算").tag(nil as SubscriptionLifecycle.Entitlement?)
                ForEach(SubscriptionLifecycle.Entitlement.allCases) { value in
                    Text(value.title).tag(Optional(value))
                }
            }
            Picker("核实方式", selection: $lifecycle.verification) {
                Text("未单独记录").tag(nil as SubscriptionLifecycle.Verification?)
                ForEach(SubscriptionLifecycle.Verification.allCases) { value in
                    Text(value.title).tag(Optional(value))
                }
            }
            LifecycleDateField("权益结束日", date: $lifecycle.endsOn, defaultDate: subscription.renewalDate)
            LifecycleDateField("宽限期结束日", date: $lifecycle.graceEndsOn, defaultDate: lifecycle.endsOn ?? Date())
        }
    }

    private var trialSection: some View {
        Section(header: Text("试用")) {
            LifecycleDateField("试用开始日", date: $lifecycle.trialStartsOn, defaultDate: subscription.startsOn ?? Date())
            LifecycleDateField("试用结束日", date: $trialEndDate, defaultDate: subscription.renewalDate)
        }
    }

    private var serviceSection: some View {
        Section(header: Text("服务暂停或终止"), footer: Text("暂停服务、停止扣费或终止服务可按已核实的信息分别登记。")) {
            LifecycleDateField("服务暂停日", date: $lifecycle.pausedOn, defaultDate: Date())
                .onChange(of: lifecycle.pausedOn) { date in
                    if date == nil && subscription.status != .paused {
                        lifecycle.resumesOn = nil
                        lifecycle.pauseBilling = nil
                    }
                }
            if lifecycle.pausedOn != nil || subscription.status == .paused {
                let nextDay = lifecycle.pausedOn.flatMap { LedgerCalendar.current.date(byAdding: .day, value: 1, to: $0) }
                LifecycleDateField("服务恢复日", date: $lifecycle.resumesOn, defaultDate: max(nextDay ?? Date(), Date()))
                Picker("暂停期间扣费", selection: $lifecycle.pauseBilling) {
                    Text("未确认").tag(nil as Bool?)
                    Text("继续扣费").tag(Optional(false))
                    Text("暂停扣费").tag(Optional(true))
                }
            }
            LifecycleDateField("已确认的服务终止日", date: $lifecycle.terminatedOn, defaultDate: Date())
        }
    }

    private var reviewsSection: some View {
        Section(header: Text("账单核对"), footer: Text("在此记录预计账单的状态。已确认的支付或退款可单独在支付记录填写。")) {
            NavigationLink(destination: reviewEditor()) {
                Label("新增账单核对", systemImage: "plus.circle")
            }
            let scoped = reviews.filter { $0.subscriptionID == subscription.id }.sorted { $0.date > $1.date }
            ForEach(scoped) { review in
                NavigationLink(destination: reviewEditor(review)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(review.date, style: .date).font(.body.weight(.medium))
                        Text(review.state.title).font(.subheadline).foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func focusedReviewSection(_ billDate: Date) -> some View {
        let calendar = LedgerCalendar.current
        let now = Date()
        let bill = LedgerAnalytics.billingSummary(for: subscription, dueOn: billDate, in: snapshot, on: now)
        let review = reviews.first { $0.subscriptionID == subscription.id && calendar.isDate($0.date, inSameDayAs: billDate) }
        return Section(header: Text("所选账单")) {
            NavigationLink(destination: reviewEditor(review, requestedDate: billDate)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(billDate, style: .date).font(.body.weight(.medium))
                    Text(bill.state.title + " · " + LedgerFormatting.amount(bill.quotedAmount, currencyCode: bill.currencyCode))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let draft = CalendarPaymentDraft(subscription: subscription, billing: bill, in: snapshot, on: now, useToday: true) {
                NavigationLink(destination: PaymentEntryView(
                    payment: nil, selected: subscription, subscriptions: snapshot.subscriptions,
                    calendarDraft: draft, payments: snapshot.payments,
                    onSave: { try onRecord(draft, $0) }, onDelete: { _ in }
                )) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("记录支付", systemImage: "plus.circle.fill").foregroundColor(LedgerPalette.accent)
                        Text(LedgerLocalization.text("尚待支付") + " · " +
                             LedgerFormatting.amount(draft.amount, currencyCode: draft.currencyCode))
                            .font(.footnote.monospacedDigit()).foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .disabled(hasSubscriptionChanges)
            }
        }
    }

    private var timelineSection: some View {
        Section(header: Text("生命周期记录")) {
            let events = timelineEvents
            if events.isEmpty {
                Text("还没有生命周期变更记录。")
                    .foregroundColor(.secondary)
            } else {
                ForEach(events) { event in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.kind.title).font(.body.weight(.medium))
                        if let recorded = Self.parseRecordedDate(event.recordedAt) {
                            infoField("记录日期") { Text(recorded, style: .date) }
                        }
                        if let effective = event.effectiveOn {
                            infoField("生效日期") { Text(effective, style: .date) }
                        }
                        infoField("来源") { Text(event.source.title) }
                        if let before = event.before { infoField("原记录") { Text(event.kind.displayValue(before)) } }
                        if let after = event.after { infoField("更新后") { Text(event.kind.displayValue(after)) } }
                        if let note = event.note {
                            Text(note).font(.subheadline)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var timelineEvents: [LedgerLifecycleEvent] {
        let scoped = snapshot.lifecycleEvents.enumerated().filter { $0.element.subscriptionID == subscription.id }
        return scoped.map { row in
            (index: row.offset, event: row.element, recorded: Self.parseRecordedDate(row.element.recordedAt) ?? .distantPast)
        }.sorted { lhs, rhs in
            if lhs.recorded != rhs.recorded { return lhs.recorded > rhs.recorded }
            return lhs.index > rhs.index
        }.map(\.event)
    }

    private func infoField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LedgerLocalization.text(title)).font(.caption).foregroundColor(.secondary)
            content().font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }

    private static let timestampFormatter = ISO8601DateFormatter()
    private static let fractionalTimestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func parseRecordedDate(_ value: String) -> Date? {
        timestampFormatter.date(from: value) ?? fractionalTimestampFormatter.date(from: value)
    }

    private func reviewEditor(_ existing: LedgerBillingReview? = nil, requestedDate: Date? = nil) -> some View {
        LifecycleReviewEditor(subscription: subscription, review: existing, requestedDate: requestedDate, onSave: { review in
            if let index = reviews.firstIndex(where: { $0.id == review.id }) {
                guard existing != nil else { throw ManagementIssue(LedgerLocalization.text("该账单日期已有核对记录，请返回后编辑原记录。")) }
                try onSaveReview(review)
                reviews[index] = review
            } else {
                try onSaveReview(review)
                reviews.append(review)
            }
        }, onDelete: { review in
            try onDeleteReview(review)
            reviews.removeAll { $0.id == review.id }
        })
    }

    private func requestSave() {
        if lifecycle.terminatedOn != nil && lifecycle.terminatedOn != subscription.lifecycle?.terminatedOn {
            alert = .confirmTermination
        } else if lifecycle.renewalMode == .disabled && lifecycle.renewalMode != subscription.lifecycle?.renewalMode {
            alert = .confirmNonrenewal
        } else {
            save()
        }
    }

    private func save() {
        do {
            let reason = trimmedOptional(reason)
            try LedgerValidation.validate(updated)
            try onSave(updated, reason)
            presentationMode.wrappedValue.dismiss()
        } catch {
            alert = .error(error.localizedDescription)
        }
    }

    private func makeAlert(_ issue: ManagementAlert) -> Alert {
        switch issue {
        case .discard:
            return Alert(title: Text("放弃未保存的修改？"),
                         primaryButton: .destructive(Text("放弃修改")) { presentationMode.wrappedValue.dismiss() },
                         secondaryButton: .cancel(Text("继续编辑")))
        case .confirmTermination:
            return Alert(title: Text("登记已确认的服务终止？"),
                         message: Text("账本会按所填日期结束常规续费预测。请核对服务商的实际状态。"),
                         primaryButton: .default(Text("确认登记")) { DispatchQueue.main.async { save() } },
                         secondaryButton: .cancel(Text("返回编辑")))
        case .confirmNonrenewal:
            return Alert(title: Text("登记关闭自动续费？"),
                         message: Text("核对当前权益结束日和变更原因后，账本会按所填资料调整预测。实际续费设置可从商家管理。"),
                         primaryButton: .default(Text("确认登记")) { DispatchQueue.main.async { save() } },
                         secondaryButton: .cancel(Text("返回编辑")))
        case .error(let message):
            return Alert(title: Text("无法保存"), message: Text(message), dismissButton: .default(Text("知道了")))
        }
    }

    private enum ManagementAlert: Identifiable {
        case discard, confirmTermination, confirmNonrenewal, error(String)

        var id: Int {
            switch self {
            case .discard: return 0
            case .confirmTermination: return 1
            case .confirmNonrenewal: return 2
            case .error: return 3
            }
        }
    }
}

private struct LifecycleReviewEditor: View {
    // Keep the entered quote as text to protect incomplete amounts too.
    // Date-only controls are compared by the civil day the ledger stores.
    private struct Draft: Equatable {
        let date: BillingDay
        let amount: String
        let currencyCode: String
        let state: LedgerBillingReview.State
        let retryOn: BillingDay?
        let graceEndsOn: BillingDay?
        let note: String
    }

    let subscription: Subscription
    let review: LedgerBillingReview?
    let onSave: (LedgerBillingReview) throws -> Void
    let onDelete: (LedgerBillingReview) throws -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var date: Date
    @State private var amount: String
    @State private var currencyCode: String
    @State private var state: LedgerBillingReview.State
    @State private var retryOn: Date?
    @State private var graceEndsOn: Date?
    @State private var note: String
    @State private var alert: ReviewAlert?
    @State private var initialDraft: Draft?

    init(
        subscription: Subscription,
        review: LedgerBillingReview?,
        requestedDate: Date?,
        onSave: @escaping (LedgerBillingReview) throws -> Void,
        onDelete: @escaping (LedgerBillingReview) throws -> Void
    ) {
        self.subscription = subscription
        self.review = review
        self.onSave = onSave
        self.onDelete = onDelete
        _date = State(initialValue: review?.date ?? requestedDate ?? subscription.nextRenewal() ?? subscription.renewalDate)
        _amount = State(initialValue: review.map { LedgerAmountInput.format($0.amount) } ?? "")
        _currencyCode = State(initialValue: review?.currencyCode ?? subscription.currencyCode)
        _state = State(initialValue: review?.state ?? .pending)
        _retryOn = State(initialValue: review?.retryOn)
        _graceEndsOn = State(initialValue: review?.graceEndsOn)
        _note = State(initialValue: review?.note ?? "")
    }

    private var currentDraft: Draft {
        let calendar = LedgerCalendar.current
        return Draft(date: BillingDay(date, calendar: calendar), amount: amount, currencyCode: currencyCode,
                     state: state, retryOn: retryOn.map { BillingDay($0, calendar: calendar) },
                     graceEndsOn: graceEndsOn.map { BillingDay($0, calendar: calendar) }, note: note)
    }

    private var hasChanges: Bool {
        guard let initialDraft = initialDraft else { return false }
        return currentDraft != initialDraft
    }

    private func requestDismiss() {
        if hasChanges { alert = .discard }
        else { presentationMode.wrappedValue.dismiss() }
    }

    var body: some View {
        let protectsDraft = hasChanges
        return Form {
            Section(header: Text(subscription.name), footer: Text("报价用于账单核对。支付和退款金额在支付记录中单独登记。")) {
                if let review = review {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("账单日期").font(.subheadline).foregroundColor(.secondary)
                        Text(review.date, style: .date)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    DatePicker("账单日期", selection: $date, displayedComponents: .date)
                }
                Picker("核对状态", selection: $state) {
                    ForEach(LedgerBillingReview.State.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                if subscription.priceChanges?.isEmpty == false,
                   subscription.nextRenewal(on: date) == LedgerCalendar.current.startOfDay(for: date) {
                    let price = LedgerFormatting.amount(subscription.price(on: date), currencyCode: subscription.currencyCode)
                    Text(LedgerLocalization.text("计划扣费") + " · " + price)
                        .font(.subheadline.monospacedDigit())
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TextField("账单报价", text: $amount).ledgerDecimalInput()
                NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currencyCode)) {
                    HStack {
                        Text("货币")
                        Spacer()
                        Text(currencyCode).foregroundColor(.secondary)
                    }
                }
            }
            Section(header: Text("重试与宽限期"), footer: Text("扣款失败或宽限期结束后，请根据服务商的信息核实权益。")) {
                LifecycleDateField("预计重试日", date: $retryOn, defaultDate: date)
                LifecycleDateField("宽限期结束日", date: $graceEndsOn, defaultDate: date)
            }
            Section(header: Text("账单说明")) {
                TextField("备注（选填）", text: $note)
            }
            if review != nil {
                Section {
                    Button("删除核对记录") { alert = .delete }
                        .foregroundColor(.red)
                }
            }
        }
        .navigationTitle(review == nil ? LedgerLocalization.text("新增账单核对") : LedgerLocalization.text("编辑账单核对"))
        .ledgerInlineTitle()
        .onAppear {
            // Returning from a currency or status picker is not a new draft.
            if initialDraft == nil { initialDraft = currentDraft }
        }
        .ledgerProtectedEditor(protectsDraft, onClose: requestDismiss)
        .navigationBarBackButtonHidden(protectsDraft)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if protectsDraft { Button("取消", action: requestDismiss) }
            }
            ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
        }
        .alert(item: $alert, content: makeAlert)
    }

    private func save() {
        guard let amount = LedgerValidation.parseAmount(amount) else {
            alert = .error(LedgerLocalization.text("按系统数字格式填写账单报价，最多四位小数。"))
            return
        }
        let record = LedgerBillingReview(
            subscriptionID: subscription.id, date: date, amount: amount, currencyCode: currencyCode,
            state: state, retryOn: retryOn, graceEndsOn: graceEndsOn, note: trimmedOptional(note)
        )
        do {
            try LedgerValidation.validate(record)
            try onSave(record)
            presentationMode.wrappedValue.dismiss()
        } catch {
            alert = .error(error.localizedDescription)
        }
    }

    private func delete() {
        guard let review = review else { return }
        do {
            try onDelete(review)
            presentationMode.wrappedValue.dismiss()
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async { alert = .error(message) }
        }
    }

    private func makeAlert(_ issue: ReviewAlert) -> Alert {
        switch issue {
        case .discard:
            return Alert(title: Text("放弃未保存的修改？"),
                         primaryButton: .destructive(Text("放弃修改")) { presentationMode.wrappedValue.dismiss() },
                         secondaryButton: .cancel(Text("继续编辑")))
        case .delete:
            return Alert(title: Text("删除这笔账单核对？"),
                         primaryButton: .destructive(Text("删除"), action: delete),
                         secondaryButton: .cancel(Text("保留")))
        case .error(let message):
            return Alert(title: Text("无法完成操作"), message: Text(message), dismissButton: .default(Text("知道了")))
        }
    }

    private enum ReviewAlert: Identifiable {
        case delete, error(String), discard

        var id: Int {
            switch self {
            case .delete: return 0
            case .error: return 1
            case .discard: return 2
            }
        }
    }
}

struct LifecycleDateField: View {
    let title: String
    let defaultDate: Date
    @Binding var date: Date?

    init(_ title: String, date: Binding<Date?>, defaultDate: Date) {
        self.title = LedgerLocalization.text(title)
        self.defaultDate = defaultDate
        _date = date
    }

    var body: some View {
        Group {
            Toggle(LedgerLocalization.format("记录%@", title), isOn: Binding(
                get: { date != nil },
                set: { date = $0 ? date ?? defaultDate : nil }
            ))
            if date != nil {
                DatePicker(title, selection: Binding(
                    get: { date ?? defaultDate },
                    set: { date = $0 }
                ), displayedComponents: .date)
            }
        }
    }
}

private func trimmedOptional(_ value: String) -> String? {
    let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
}

private struct ManagementIssue: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }
}
