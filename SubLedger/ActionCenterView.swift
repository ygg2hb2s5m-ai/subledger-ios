import Combine
import SwiftUI

struct ActionCenterView: View {
    let snapshot: LedgerSnapshot
    var backupIssue: String? = nil
    let onSave: (LedgerActionSettings) throws -> Void
    let onReview: (Subscription, Date) -> Void
    let onEdit: (Subscription) -> Void
    let onBudget: (String) -> Void
    let onBackup: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sizeCategory) private var sizeCategory
    @State private var today = Date()
    @State private var showsRules = false
    @State private var showsDeferred = false
    @State private var failure: ActionCenterFailure?

    private var settings: LedgerActionSettings { snapshot.actionCenter ?? LedgerActionSettings() }

    var body: some View {
        let overview = LedgerActions.overview(snapshot, settings: settings, backupIssue: backupIssue, on: today)

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                summary(overview)
                Text("待办标记只调整提醒列表。实际付款或退款由账单核对与支付记录确认。")
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)

                if overview.visibleCount == 0 {
                    Label("暂无需要处理的待办", systemImage: "checkmark.circle")
                        .font(.headline)
                        .actionPanel()
                }

                section(LedgerLocalization.text("需优先处理"), tasks: overview.priority, limit: 5)
                section(LedgerLocalization.text("即将发生"), tasks: overview.upcoming, limit: 5)
                section(LedgerLocalization.text("待核对的账单"), tasks: overview.bills, limit: 6)
                section(LedgerLocalization.text("其他待办"), tasks: overview.other, limit: 5)

                if !overview.deferred.isEmpty {
                    deferredSection(overview.deferred)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas.ignoresSafeArea())
        .onAppear { today = Date() }
        .onReceive(LedgerPlatform.dateChanges) { _ in today = Date() }
        .onChange(of: scenePhase) { phase in if phase == .active { today = Date() } }
        .sheet(isPresented: $showsRules) {
            ActionRuleSettingsView(snapshot: snapshot, initial: settings, backupIssue: backupIssue, today: today, onSave: onSave)
                .accentColor(LedgerPalette.accent)
        }
        .alert(item: $failure) { value in
            Alert(title: Text("无法保存待办"), message: Text(value.message), dismissButton: .default(Text("好")))
        }
    }

    private var header: some View {
        let title = Text("待办中心")
            .font(.largeTitle.weight(.bold))
            .foregroundColor(LedgerPalette.ink)
            .accessibilityAddTraits(.isHeader)

        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    rulesButton
                }
            } else {
                HStack(spacing: 12) {
                    title
                    Spacer(minLength: 0)
                    rulesButton
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rulesButton: some View {
        Button {
            showsRules = true
        } label: {
            Label("待办规则", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func summary(_ overview: LedgerActionOverview) -> some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 12) { counters(overview) }
            } else {
                HStack(alignment: .top, spacing: 12) { counters(overview) }
            }
        }
        .actionPanel()
    }

    @ViewBuilder private func counters(_ overview: LedgerActionOverview) -> some View {
        ActionCounter(title: LedgerLocalization.text("待处理"), value: overview.pendingCount)
        ActionCounter(title: LedgerLocalization.text("即将发生"), value: overview.upcoming.count)
        ActionCounter(title: LedgerLocalization.text("本月已处理"), value: overview.handledThisMonth)
    }

    @ViewBuilder private func section(_ title: String, tasks: [LedgerActionTask], limit: Int) -> some View {
        if !tasks.isEmpty {
            ActionTaskSection(title: title, tasks: tasks, limit: limit) { task in
                ActionTaskRow(task: task, onOpen: { open(task) }, onDisposition: { status, wait in
                    record(task, status: status, wait: wait)
                }, onDisable: {
                    update { $0.setEnabled(false, for: task.kind) }
                })
            }
        }
    }

    private func deferredSection(_ items: [LedgerDeferredAction]) -> some View {
        DisclosureGroup("暂缓与已隐藏的待办", isExpanded: $showsDeferred) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.task.title).font(.subheadline.weight(.medium))
                        Text("\(item.task.kind.title) · \(statusLabel(item.disposition))")
                            .font(.footnote)
                            .foregroundColor(LedgerPalette.muted)
                        Button("恢复待办") {
                            update { $0.dispositions.removeValue(forKey: item.dispositionKey) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LedgerPalette.accent)
                        .frame(minHeight: 44)
                        .accessibilityLabel(Text(LedgerLocalization.format("恢复%@的待办", item.task.title)))
                    }
                }
            }
            .padding(.top, 12)
        }
        .actionPanel()
    }

    private func statusLabel(_ disposition: LedgerActionDisposition) -> String {
        switch disposition.status {
        case .handled: return LedgerLocalization.text("已处理")
        case .ignored: return LedgerLocalization.text("已忽略")
        case .snoozed: return disposition.until.flatMap { BillingDay(isoString: $0)?.date(in: LedgerCalendar.current) }
            .map { LedgerLocalization.format("暂缓至 %@", LedgerLocalization.date($0)) } ?? LedgerLocalization.text("已暂缓")
        }
    }

    private func open(_ task: LedgerActionTask) {
        switch task.destination {
        case .subscription(let subscription): onEdit(subscription)
        case .bill(let subscription, let date): onReview(subscription, date)
        case .budget(let currency): onBudget(currency)
        case .backup: onBackup()
        }
    }

    private func record(_ task: LedgerActionTask, status: LedgerActionDisposition.Status, wait: Int?) {
        let calendar = LedgerCalendar.current
        let now = Date()
        let date = LedgerActionDates.key(now, calendar: calendar)
        let until = wait.flatMap { calendar.date(byAdding: .day, value: $0, to: now) }
            .map { LedgerActionDates.key($0, calendar: calendar) }
        let disposition = LedgerActionDisposition(status: status, date: date, until: until)
        do {
            var next = settings
            next.dispositions[task.id] = disposition
            try onSave(next)
            LedgerPlatform.announce(statusLabel(disposition))
        } catch {
            failure = ActionCenterFailure(message: error.localizedDescription)
        }
    }

    private func update(_ change: (inout LedgerActionSettings) -> Void) {
        var next = settings
        change(&next)
        do { try onSave(next) }
        catch { failure = ActionCenterFailure(message: error.localizedDescription) }
    }
}

private struct ActionCounter: View {
    let title: String
    let value: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundColor(LedgerPalette.muted)
            Text("\(value)").font(.title2.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ActionTaskSection<Row: View>: View {
    let title: String
    let tasks: [LedgerActionTask]
    let limit: Int
    let row: (LedgerActionTask) -> Row
    @State private var shown: Int = 0

    init(title: String, tasks: [LedgerActionTask], limit: Int, @ViewBuilder row: @escaping (LedgerActionTask) -> Row) {
        self.title = title
        self.tasks = tasks
        self.limit = limit
        self.row = row
        _shown = State(initialValue: limit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundColor(LedgerPalette.ink)
                .accessibilityAddTraits(.isHeader)
            LazyVStack(spacing: 8) {
                ForEach(tasks.prefix(shown)) { row($0) }
            }
            if tasks.count > shown {
                Button(LedgerLocalization.format("显示更多 · 还有 %lld 项", tasks.count - shown)) {
                    shown += limit
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(LedgerPalette.accent)
                .frame(minHeight: 44)
            }
        }
    }
}

private struct ActionTaskRow: View {
    let task: LedgerActionTask
    let onOpen: () -> Void
    let onDisposition: (LedgerActionDisposition.Status, Int?) -> Void
    let onDisable: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Label(task.kind.title, systemImage: task.kind.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(task.kind == .paymentIssue ? LedgerPalette.warning : LedgerPalette.accent)
                Spacer(minLength: 0)
                moreActions
            }
            Text(task.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let date = task.date {
                Text(date, style: .date).font(.footnote).foregroundColor(LedgerPalette.muted)
            }
            Text(task.detail)
                .font(.subheadline)
                .foregroundColor(LedgerPalette.muted)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onOpen) {
                Text(openTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(LedgerPalette.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityHint(Text(LedgerLocalization.format("处理%@的待办", task.title)))
        }
        .actionPanel()
    }

    private var moreActions: some View {
        Menu {
            Button("标记已处理") { onDisposition(.handled, nil) }
            Button("暂缓到明天") { onDisposition(.snoozed, 1) }
            Button("暂缓 7 天") { onDisposition(.snoozed, 7) }
            Button("忽略本次") { onDisposition(.ignored, nil) }
            Button("关闭同类待办", action: onDisable)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(LedgerLocalization.format("%@的待办操作", task.title)))
    }

    private var openTitle: String {
        switch task.destination {
        case .subscription: return LedgerLocalization.text("编辑订阅")
        case .bill: return LedgerLocalization.text("核对账单")
        case .budget: return LedgerLocalization.text("查看预算")
        case .backup: return LedgerLocalization.text("检查备份")
        }
    }
}

private struct ActionRuleSettingsView: View {
    let snapshot: LedgerSnapshot
    let initial: LedgerActionSettings
    let backupIssue: String?
    let today: Date
    let onSave: (LedgerActionSettings) throws -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var draft: LedgerActionSettings
    @State private var preview: Int?
    @State private var failure: ActionCenterFailure?

    init(snapshot: LedgerSnapshot, initial: LedgerActionSettings, backupIssue: String?, today: Date,
         onSave: @escaping (LedgerActionSettings) throws -> Void) {
        self.snapshot = snapshot
        self.initial = initial
        self.backupIssue = backupIssue
        self.today = today
        self.onSave = onSave
        _draft = State(initialValue: initial)
    }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(header: Text("待办类型")) {
                    ForEach(LedgerActionKind.allCases) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { draft.isEnabled(kind) },
                            set: { draft.setEnabled($0, for: kind) }
                        ))
                    }
                }
                Section(header: Text("时间范围"), footer: Text("这里只调整待办列表。要接收系统通知，请在订阅中设置到期提醒。")) {
                    trialPicker
                    billPicker
                }
                Section(header: Text("规则预览")) {
                    Button("预览待办数量") {
                        preview = LedgerActions.overview(snapshot, settings: draft, backupIssue: backupIssue, on: today).visibleCount
                    }
                    if let preview = preview { Text(LedgerLocalization.format("保存后会显示 %lld 项待办", preview)) }
                }
            }
            .navigationTitle("待办规则")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(draft == initial)
                }
            }
            .onChange(of: draft) { _ in preview = nil }
            .alert(item: $failure) { value in
                Alert(title: Text("无法保存待办规则"), message: Text(value.message), dismissButton: .default(Text("好")))
            }
        }
    }

    private var trialPicker: some View {
        let choices = Set([3, 7, 14, 30, draft.trialWindow]).sorted()
        return Picker("提前显示试用到期待办", selection: Binding(
            get: { draft.trialWindow },
            set: { draft.trialLeadDays = $0 == LedgerActionSettings.defaultTrialLeadDays ? nil : $0 }
        )) {
            ForEach(choices, id: \.self) { days in Text(LedgerLocalization.format("%lld 天", days)).tag(days) }
        }
        .disabled(!draft.isEnabled(.trialEnding))
    }

    private var billPicker: some View {
        let choices = Set([7, 30, 90, 180, draft.billWindow]).sorted()
        return Picker("向前回顾未确认账单", selection: Binding(
            get: { draft.billWindow },
            set: { draft.billLookbackDays = $0 == LedgerActionSettings.defaultBillLookbackDays ? nil : $0 }
        )) {
            ForEach(choices, id: \.self) { days in Text(LedgerLocalization.format("%lld 天", days)).tag(days) }
        }
        .disabled(!draft.isEnabled(.billUnconfirmed) && !draft.isEnabled(.paymentIssue))
    }

    private func save() {
        do {
            try onSave(draft)
            presentationMode.wrappedValue.dismiss()
        } catch {
            failure = ActionCenterFailure(message: error.localizedDescription)
        }
    }
}

private struct ActionCenterFailure: Identifiable {
    var id: String { message }
    let message: String
}

private extension View {
    func actionPanel() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(LedgerPalette.ink)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LedgerPalette.panel))
    }
}
