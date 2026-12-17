import SwiftUI
import UIKit

struct SubscriptionEditorView: View {
    @Environment(\.presentationMode) private var presentationMode
    @ScaledMetric(relativeTo: .body) private var notesHeight: CGFloat = 90

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""
    @State private var copyID = UUID()
    @State private var showsCover = false
    @State private var showsOptions = false
    @State private var trialReference = LedgerCalendar.current.startOfDay(for: Date())
    private let notificationsDisabled: Bool
    private let original: Subscription?
    private let existingSubscriptions: [Subscription]
    private let onSave: (Subscription) throws -> Void
    private let onDelete: ((Subscription.ID) throws -> Void)?

    @State private var initialDraft: Subscription
    @State private var name: String
    @State private var amountText: String
    @State private var priceChanges: [LedgerPriceChange]
    @State private var showsPrices = false
    @State private var currencyCode: String
    @State private var category: SubscriptionCategory
    @State private var cycle: BillingCycle
    @State private var schedule: LedgerDraftSchedule
    private var renewalDate: Date { schedule.charge }
    private var trialEndDate: Date? { schedule.end }
    private var trialLength: Int? { schedule.length }
    @State private var status: SubscriptionStatus
    @State private var reminderDays: Int?
    @State private var reminderStages: [ReminderStage]?
    @State private var customSchedule: LedgerCustomSchedule?
    @State private var startsOn: Date?
    @State private var planName: String
    @State private var paymentMethod: String
    @State private var autoRenew: Bool?
    @State private var managementURL: String
    @State private var notes: String
    @State private var appearance: CardAppearance?
    @State private var isCopying = false
    @State private var showsFieldIssues = false
    @State private var activeAlert: EditorAlert?

    init(
        subscription: Subscription? = nil,
        startsAsCopy: Bool = false,
        initialRenewalDate: Date? = nil,
        initialCover: String? = nil,
        existingSubscriptions: [Subscription],
        notificationsDisabled: Bool = false,
        onSave: @escaping (Subscription) throws -> Void,
        onDelete: ((Subscription.ID) throws -> Void)? = nil,
        serviceDraft: ServiceDraft? = nil
    ) {
        self.notificationsDisabled = notificationsDisabled
        self.original = subscription
        self.existingSubscriptions = existingSubscriptions
        self.onSave = onSave
        self.onDelete = onDelete

        let initial = subscription ?? serviceDraft?.subscription ?? Subscription(
            name: "",
            amount: 0,
            currencyCode: LedgerCurrencyPreferences.newSubscription(),
            renewalDate: initialRenewalDate ?? Date(),
            appearance: initialCover.map { CardAppearance(preset: $0) }
        )
        _initialDraft = State(initialValue: initial)
        _name = State(initialValue: initial.name)
        _amountText = State(initialValue: subscription.map { LedgerAmountInput.format($0.amount) } ?? serviceDraft?.price.map { LedgerAmountInput.format($0) } ?? "")
        _priceChanges = State(initialValue: initial.priceChanges ?? [])
        _currencyCode = State(initialValue: initial.currencyCode)
        _category = State(initialValue: initial.category)
        _cycle = State(initialValue: initial.cycle)
        _schedule = State(initialValue: LedgerDraftSchedule(charge: initial.renewalDate, end: initial.trialEndDate))
        _status = State(initialValue: initial.status)
        _reminderDays = State(initialValue: initial.reminderDays)
        _reminderStages = State(initialValue: initial.reminderStages)
        _customSchedule = State(initialValue: initial.customSchedule)
        _startsOn = State(initialValue: initial.startsOn)
        _planName = State(initialValue: initial.planName ?? "")
        _paymentMethod = State(initialValue: initial.paymentMethod ?? "")
        _autoRenew = State(initialValue: initial.autoRenew)
        _managementURL = State(initialValue: initial.managementURL)
        _notes = State(initialValue: initial.notes)
        _appearance = State(initialValue: initial.appearance)
        _isCopying = State(initialValue: startsAsCopy)
    }

    private var subscriptionID: Subscription.ID? { isCopying ? nil : original?.id }

    // Keep the preview's cover seed through typing, navigation and save.
    private var draftID: Subscription.ID { isCopying ? copyID : initialDraft.id }

    private var editorTitle: String {
        if isCopying { return LedgerLocalization.text("新增订阅副本") }
        return subscriptionID == nil ? LedgerLocalization.text("新增订阅") : LedgerLocalization.text("编辑订阅")
    }

    private var savedLifecycle: SubscriptionLifecycle? {
        guard let lifecycle = original?.lifecycle else { return nil }
        if !isCopying { return lifecycle }
        let preferences = SubscriptionLifecycle(renewalMode: lifecycle.renewalMode, trackingPaused: lifecycle.trackingPaused)
        return preferences == SubscriptionLifecycle() ? nil : preferences
    }

    private var hasUnsavedChanges: Bool {
        let calendar = LedgerCalendar.current
        let initialAmountText = original == nil ? "" : LedgerAmountInput.format(initialDraft.amount)
        return isCopying || priceChanges != (initialDraft.priceChanges ?? [])
            || name != initialDraft.name || amountText != initialAmountText
            || currencyCode != initialDraft.currencyCode || category != initialDraft.category || cycle != initialDraft.cycle
            || !calendar.isDate(renewalDate, inSameDayAs: initialDraft.renewalDate) || status != initialDraft.status
            || customSchedule != initialDraft.customSchedule || reminderStages != initialDraft.reminderStages
            || reminderDays != initialDraft.reminderDays || trialEndDate.map { calendar.startOfDay(for: $0) } != initialDraft.trialEndDate
            || startsOn.map { calendar.startOfDay(for: $0) } != initialDraft.startsOn
            || planName != (initialDraft.planName ?? "") || paymentMethod != (initialDraft.paymentMethod ?? "")
            || autoRenew != initialDraft.autoRenew
            || managementURL != initialDraft.managementURL || notes != initialDraft.notes || appearance != initialDraft.appearance
    }

    var body: some View {
        LedgerSheetNavigation {
            ScrollViewReader { proxy in
                Form {
                    passSection
                    basicsSection
                    scheduleSection
                    estimateSection
                    if original == nil { optionsButton }
                    if original != nil || showsOptions {
                        categorySection
                        metadataSection
                        managementSection
                        Section(header: Text("备注（选填）")) {
                            TextEditor(text: $notes)
                                .frame(minHeight: notesHeight)
                                .accessibilityLabel(Text("备注"))
                                .id(EditorField.notes)
                            fieldIssueRow(.notes)
                        }
                    }

                    if subscriptionID != nil && onDelete != nil {
                        Section {
                            Button("删除订阅") { activeAlert = .confirmDeletion }
                                .foregroundColor(.red)
                        }
                    }
                }
                .navigationTitle(editorTitle)
                .ledgerInlineTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(isCopying ? LedgerLocalization.text("取消") : LedgerLocalization.text("关闭"), action: requestDismiss)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { save(scrollProxy: proxy) }
                            .font(.body.bold())
                    }
                }
                .alert(item: $activeAlert, content: alert(for:))
            }
        }
        .ledgerProtectedEditor(hasUnsavedChanges, onClose: requestDismiss)
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.verifiesEditor, perform: verifyEditor)
        #endif
    }

    #if DEBUG
    private func verifyEditor() {
        if LedgerSimulatorSmoke.arguments.contains("--price-schedule-smoke"), let saved = original {
            let cal = LedgerCalendar.current
            let dates = LedgerDraftSchedule.charges(for: saved, on: Date(), calendar: cal)
            guard let first = dates.first, dates.count == 3,
                  let fourth = cal.date(byAdding: .month, value: 3, to: first) else { return }
            priceChanges = [LedgerPriceChange(date: first, amount: saved.amount - 4, calendar: cal),
                            LedgerPriceChange(date: fourth, amount: saved.amount + 3, calendar: cal)]
            DispatchQueue.main.async { showsPrices = true }
            return
        }
        if LedgerSimulatorSmoke.arguments.contains("--reprice-smoke"), let saved = original {
            amountText = LedgerAmountInput.format(saved.amount + 2)
            DispatchQueue.main.async {
                if LedgerValidation.parseAmount(amountText) == saved.amount + 2 {
                    LedgerSimulatorSmoke.mark("subscription-editor", presentation: "price")
                }
            }
            return
        }
        let trial = LedgerSimulatorSmoke.arguments.contains("--trial-editor-smoke")
        if trial {
            cycle = .yearly
            applyPreset(.appleMusic)
            currencyCode = "CNY"
            amountText = LedgerAmountInput.format(88)
            enableTrial(true)
            applyTrial(14)
        }
        DispatchQueue.main.async {
            if trial {
                let schedule = schedulePreview()
                let dates = LedgerDraftSchedule.charges(for: schedule, on: Date(), calendar: LedgerCalendar.current)
                guard dates.count == 3, dates.first == trialEndDate, schedule.cycle == .yearly,
                      appearancePreview.id == draftID, appearancePreview.amount == 88 else { return }
            }
            LedgerSimulatorSmoke.mark("subscription-editor", presentation: trial ? "trial" : "new")
        }
    }
    #endif

    private var passSection: some View {
        Section {
            VStack(spacing: 8) {
                Button { showsCover = true } label: { draftPass }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityHint(Text("点按卡片更换封面"))
                    .background(NavigationLink(
                        destination: CardAppearanceEditor(
                            subscription: appearancePreview,
                            snapshot: LedgerSnapshot(subscriptions: existingSubscriptions),
                            onSave: { appearance = $0 }
                        ),
                        isActive: $showsCover, label: { EmptyView() }
                    ).hidden())
                if original == nil { shortcuts }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var draftPass: some View {
        let preset = CardBackgroundCatalog.resolved(appearance: appearance, defaultID: defaultPreset,
                                                     category: original?.cardTheme ?? category)
        let ink = CardBackgroundInk(preset: preset, appearance: appearance)
        let outline = RoundedRectangle(cornerRadius: SubscriptionCardFace.cornerRadius, style: .continuous)
        let price = LedgerValidation.parseAmount(amountText).map { base -> Decimal in
            let plan = schedulePreview(amount: base)
            return plan.price(on: plan.nextRenewal() ?? Date())
        }
        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                Image(systemName: category.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(ink.stamp)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(ink.seal))
                    .accessibilityHidden(true)
                Text(trimmedName.isEmpty ? LedgerLocalization.text("订阅预览") : trimmedName)
                    .font(.headline)
                    .lineLimit(sizeCategory.isAccessibilityCategory ? 2 : 1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Image(systemName: "paintpalette")
                    .font(.body.weight(.medium))
                    .padding(7)
                    .background(Circle().fill(ink.primary.opacity(0.14)))
                    .accessibilityLabel(Text("卡片外观"))
            }
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                if let amount = price {
                    Text(LedgerFormatting.amount(amount, currencyCode: currencyCode))
                        .font(.title2.bold().monospacedDigit())
                        .minimumScaleFactor(0.55)
                        .layoutPriority(1)
                } else {
                    Text("输入金额").font(.headline).foregroundColor(ink.secondary)
                }
                Text(schedulePreview().billingCycleTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(ink.secondary)
                    .minimumScaleFactor(0.75)
            }
            .lineLimit(sizeCategory.isAccessibilityCategory ? 2 : 1)
        }
        .padding(18)
        .foregroundColor(ink.primary)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .background(CardBackgroundView(preset: preset, appearance: appearance,
                                       allowsMotion: !showsCover, identitySeed: draftID.uuidString,
                                       protectsText: true, softensPrint: sizeCategory.isAccessibilityCategory || trimmedName.count > 16))
        .clipShape(outline)
        .overlay(outline.strokeBorder(ink.primary.opacity(0.16), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
    }

    private var shortcuts: some View {
        VStack(spacing: 6) {
            NavigationLink(destination: SubscriptionPresetPicker(onSelect: applyPreset)) {
                Label("选择服务", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(LedgerPalette.accent)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().fill(LedgerPalette.accentFill))
            }
            .buttonStyle(PlainButtonStyle())
            ServiceSuggestionButtons(choices: SubscriptionPreset.shortcuts, select: applyPreset) { preset in
                Text(preset.displayName)
            }
        }
    }

    private var optionsButton: some View {
        Section {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.21)) { showsOptions.toggle() }
            } label: {
                HStack {
                    Label("更多选项", systemImage: "slider.horizontal.3")
                    Spacer()
                    Text(category.title).font(.subheadline).foregroundColor(.secondary)
                    Image(systemName: showsOptions ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
            }
        }
    }

    private var appearancePreview: Subscription {
        var card = schedulePreview(amount: LedgerValidation.parseAmount(amountText) ?? 0)
        card.name = trimmedName.isEmpty ? LedgerLocalization.text("订阅预览") : trimmedName
        card.category = category
        card.planName = optionalText(planName)
        card.cardTheme = original?.cardTheme
        card.appearance = appearance
        return card
    }

    private var basicsSection: some View {
        Section {
            TextField("订阅名称，例如 iCloud+", text: $name)
                .accessibilityLabel(Text("订阅名称"))
                .id(EditorField.name)
            fieldIssueRow(.name)
            if !trimmedName.isEmpty, hasDuplicate(named: trimmedName) {
                Label("已有同名订阅", systemImage: "square.on.square")
                    .font(.footnote).foregroundColor(.secondary)
            }

            HStack {
                Text(priceChanges.isEmpty ? LedgerLocalization.text("金额") : LedgerLocalization.text("起始价格"))
                    .accessibilityHidden(true)
                TextField(LedgerAmountInput.format(0), text: $amountText)
                    .ledgerDecimalInput()
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text(priceChanges.isEmpty ? LedgerLocalization.text("金额") : LedgerLocalization.text("起始价格")))
            }
            .id(EditorField.amount)
            fieldIssueRow(.amount)
            if subscriptionID != nil, let price = LedgerValidation.parseAmount(amountText) {
                if customSchedule == nil, initialDraft.customSchedule == nil, priceChanges.isEmpty, initialDraft.priceChanges?.isEmpty != false, fieldIssue(.trial) == nil,
                   let change = DraftAnnualCostChange(from: initialDraft, to: schedulePreview(amount: price)) {
                    priceComparison(change)
                }
                if price != initialDraft.amount || currencyCode != initialDraft.currencyCode {
                    Text("修改金额或币种会重新计算以往的计划支出，已记录的付款和退款保持不变。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            currencyLink
            if cycle != .once { priceScheduleLink }
        }
    }

    private var currencyLink: some View {
        NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currencyCode)) {
            HStack {
                Text("货币")
                Spacer()
                Text(currencyCode).foregroundColor(.secondary)
            }
        }
        .disabled(!priceChanges.isEmpty)
    }

    @ViewBuilder private var priceScheduleLink: some View {
        let base = LedgerValidation.parseAmount(amountText)
        let plan = schedulePreview(amount: base ?? 0)
        if base != nil || !priceChanges.isEmpty {
            NavigationLink(destination: PriceScheduleView(plan: plan, name: trimmedName, changes: $priceChanges),
                           isActive: $showsPrices) {
                HStack {
                    Label("调价计划", systemImage: "calendar.badge.plus")
                    Spacer(minLength: 6)
                    if !priceChanges.isEmpty {
                        let date = plan.nextRenewal() ?? Date()
                        Text(LedgerFormatting.amount(plan.price(on: date), currencyCode: currencyCode))
                            .font(.subheadline.monospacedDigit()).foregroundColor(.secondary)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
            .disabled(base == nil)
            if !priceChanges.isEmpty {
                Text("更换币种或改为一次性付款前，请先移除所有调价。")
                    .font(.footnote).foregroundColor(.secondary)
            }
        } else {
            Label("调价计划", systemImage: "calendar.badge.plus")
                .foregroundColor(.secondary).accessibilityHint(Text("请先输入起始价格。"))
        }
    }

    private func priceComparison(_ change: DraftAnnualCostChange) -> some View {
        let difference = change.difference.map { value in
            (value > 0 ? "+" : "") + LedgerFormatting.amount(value, currencyCode: change.after.currencyCode)
        }
        return VStack(alignment: .leading, spacing: 6) {
            comparisonLine(LedgerLocalization.text("年均费用变化"), value: difference)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(LedgerPalette.accent)
            comparisonLine(LedgerLocalization.text("调整前") + " · " + change.before.currencyCode,
                           value: LedgerFormatting.amount(change.before.yearly, currencyCode: change.before.currencyCode))
                .foregroundColor(LedgerPalette.muted)
            comparisonLine(LedgerLocalization.text("调整后") + " · " + change.after.currencyCode,
                           value: LedgerFormatting.amount(change.after.yearly, currencyCode: change.after.currencyCode))
                .foregroundColor(LedgerPalette.ink)
        }
        .font(.footnote.monospacedDigit())
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func comparisonLine(_ title: String, value: String?) -> some View {
        if let value = value {
            let money = Text(value)
            if sizeCategory.isAccessibilityCategory || value.count > 16 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    money
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                    Spacer(minLength: 0)
                    money.lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                }
            }
        } else {
            Text(title)
        }
    }

    private var categorySection: some View {
        Section {
            if subscriptionID != nil {
                Button { isCopying = true } label: {
                    Label("复制为新订阅", systemImage: "doc.on.doc")
                }
                .accessibilityHint(Text("使用当前表单内容新建记录"))
            }
            Toggle("记录订阅开始日", isOn: Binding(
                get: { startsOn != nil },
                set: { changeStart($0 ? startsOn ?? (trialEndDate == nil ? renewalDate : trialStart) : nil) }
            ))
            if startsOn != nil {
                DatePicker("订阅开始日", selection: Binding(
                    get: { startsOn ?? renewalDate }, set: { changeStart($0) }
                ), displayedComponents: .date)
            }
            Picker("分类", selection: $category) {
                ForEach(SubscriptionCategory.allCases) { category in
                    Text(category.title).tag(category)
                }
            }
            Group {
                Picker("账本状态", selection: $status) {
                    ForEach(SubscriptionStatus.allCases) { status in
                        Text(status.title).tag(status)
                    }
                }
                if cycle == .once && (status == .active || status == .paused) {
                    Button("标为已完成") { status = .completed }
                        .accessibilityHint(Text("保存后更新账本状态"))
                }
                if subscriptionID != nil && savedLifecycle == nil && status == .paused {
                    Button("在账本中恢复") { status = .active }
                        .accessibilityHint(Text("保存后恢复账本中的扣费计划和提醒"))
                } else if subscriptionID != nil && savedLifecycle == nil && status == .active && cycle != .once {
                    Button("在账本中暂停") { status = .paused }
                        .accessibilityHint(Text("保存后暂停账本中的扣费计划和提醒"))
                }
            }
        }
    }

    private func applyPreset(_ preset: SubscriptionPreset) {
        name = preset.displayName
        category = preset.category
    }

    private var scheduleSection: some View {
        Section(header: Text("扣费与提醒"), footer: scheduleFooter) {
            Picker("扣费周期", selection: $cycle) {
                ForEach(BillingCycle.allCases.filter { $0 != .once || (priceChanges.isEmpty && customSchedule == nil) }) { cycle in
                    Text(cycle.title).tag(cycle)
                }
            }
            .disabled(customSchedule?.overridesBaseCycle == true)
            if cycle != .once {
                NavigationLink(destination: CustomScheduleView(plan: schedulePreview(), customSchedule: $customSchedule)) {
                    HStack {
                        Text(featureText("Custom schedule", "自定义周期"))
                        Spacer()
                        if customSchedule != nil {
                            Text(schedulePreview().billingCycleTitle).font(.subheadline).foregroundColor(.secondary)
                        }
                    }
                }
            }
            DatePicker("扣费日期", selection: Binding(
                get: { renewalDate }, set: { schedule.setCharge($0) }
            ), displayedComponents: .date)
            .id(EditorField.trial)
            if let issue = fieldIssue(.trial) {
                Text(issue).font(.footnote).foregroundColor(LedgerPalette.warning)
            } else {
                upcomingCharges
            }
            trialControls
            ReminderStagesLink(days: $reminderDays, stages: $reminderStages)
        }
    }

    private func schedulePreview(amount: Decimal = 0) -> Subscription {
        Subscription(
            id: draftID, name: "", amount: amount, currencyCode: currencyCode,
            cycle: cycle, renewalDate: renewalDate, status: status, trialEndDate: trialEndDate,
            startsOn: startsOn, autoRenew: autoRenew, lifecycle: savedLifecycle,
            customSchedule: customSchedule, priceChanges: priceChanges.isEmpty ? nil : priceChanges
        )
    }

    @ViewBuilder
    private var estimateSection: some View {
        if status == .active, cycle != .once, customSchedule != nil || !priceChanges.isEmpty, let amount = LedgerValidation.parseAmount(amountText) {
            let estimate = LedgerPriceProjection(plan: schedulePreview(amount: amount), on: Date(), calendar: LedgerCalendar.current)
            Section(header: Text(LedgerLocalization.format("费用估算 · %@", currencyCode)),
                    footer: Text("从今天算到第 12 个月末，按计划价估算，不扣除预付款。")) {
                estimateRow(LedgerLocalization.text("未来 12 个月计划支出"), amount: estimate.total)
            }
        } else if status == .active, cycle != .once, let amount = LedgerValidation.parseAmount(amountText),
           let estimate = LedgerAnalytics.totals(LedgerSnapshot(subscriptions: [schedulePreview(amount: amount)])).first {
            Section(header: Text(LedgerLocalization.format("费用估算 · %@", currencyCode)), footer: Text("按所选扣费周期估算。")) {
                estimateRow(LedgerLocalization.text("月均费用"), amount: estimate.monthly)
                estimateRow(LedgerLocalization.text("年均费用"), amount: estimate.yearly)
            }
        }
    }

    private func estimateRow(_ label: String, amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Text(LedgerFormatting.amount(amount, currencyCode: currencyCode))
                .font(.body.weight(.medium).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private var scheduleFooter: some View {
        VStack(alignment: .leading, spacing: 5) {
            if notificationsDisabled, reminderDays != nil, status == .active, savedLifecycle?.trackingPaused != true {
                Label("提醒权限已关闭", systemImage: "bell.slash")
                    .foregroundColor(LedgerPalette.warning)
            } else if savedLifecycle?.trackingPaused == true {
                Text("已暂停提醒")
            } else if status == .cancelled || status == .completed {
                Text(LedgerLocalization.text("到期提醒") + " · " + LedgerLocalization.text("未开启"))
            } else if reminderDays != nil, reminderStages == nil {
                Text(LedgerLocalization.text("提醒时间") + " · " + RenewalNotifications.timeLabel)
            }
            if reminderStages == nil, !notificationsDisabled, let notice = reminderTimingNotice {
                Text(notice)
            }
        }
    }

    private var reminderTimingNotice: String? {
        guard status == .active, savedLifecycle?.trackingPaused != true, let lead = reminderDays else { return nil }
        let calendar = LedgerCalendar.current
        if !isCopying, let original = original, original.status == status, original.cycle == cycle, original.customSchedule == customSchedule,
           original.reminderDays == lead, original.trialEndDate == trialEndDate,
           original.autoRenew == autoRenew, original.startsOn == startsOn,
           calendar.isDate(original.renewalDate, inSameDayAs: renewalDate) { return nil }

        let now = Date()
        let today = calendar.startOfDay(for: now)
        let draft = schedulePreview()
        let events = [draft.nextRenewal(on: today, calendar: calendar), trialEndDate]
        guard let nextEvent = events.compactMap({ $0 }).filter({ $0 >= today }).min(),
              let reminder = RenewalNotifications.preferredReminderDate(for: nextEvent, lead: lead, calendar: calendar),
              reminder <= now else { return nil }

        if let sameDay = RenewalNotifications.preferredReminderDate(for: nextEvent, lead: 0, calendar: calendar),
           sameDay > now {
            return LedgerLocalization.text("最近一次扣费或试用的提醒时间已过。缩短提前天数可安排提醒。")
        }
        return LedgerLocalization.text("最近一次扣费或试用的提醒时间已过。")
    }

    private var metadataSection: some View {
        Section(header: Text("套餐与支付"), footer: Text("账本按自动续费设置预测扣费。实际续费设置可到商家管理页面处理。")) {
            TextField("套餐名称（选填）", text: $planName)
                .accessibilityLabel(Text("套餐名称"))
                .id(EditorField.plan)
            fieldIssueRow(.plan)

            TextField("支付方式简称（选填）", text: $paymentMethod)
                .accessibilityLabel(Text("支付方式简称"))
                .accessibilityHint(Text("例如 Apple 账户或工作用卡"))
                .id(EditorField.paymentMethod)
            fieldIssueRow(.paymentMethod)

            if cycle == .once || savedLifecycle?.renewalMode != nil {
                HStack {
                    Text("续费方式")
                    Spacer(minLength: 8)
                    Text(schedulePreview().renewalMode.title).foregroundColor(.secondary)
                }
                if cycle != .once {
                    Text("可在订阅生命周期中修改续费方式。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            } else {
                Picker("自动续费", selection: $autoRenew) {
                    Text("未记录").tag(nil as Bool?)
                    Text("已开启").tag(Optional(true))
                    Text("已关闭").tag(Optional(false))
                }
            }
        }
    }

    @ViewBuilder
    private var upcomingCharges: some View {
        let calendar = LedgerCalendar.current
        let now = Date()
        let draft = schedulePreview(amount: LedgerValidation.parseAmount(amountText) ?? 0)
        let dates = LedgerDraftSchedule.charges(for: draft, on: now, calendar: calendar)
        if !dates.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text(dates.count == 1 ? LedgerLocalization.text("下次计划扣费") : LedgerLocalization.text("接下来的扣费日期"))
                    .font(.footnote).foregroundColor(.secondary)
                if !priceChanges.isEmpty, LedgerValidation.parseAmount(amountText) != nil {
                    PriceChargeRows(plan: draft, dates: dates)
                } else if sizeCategory.isAccessibilityCategory {
                    ForEach(dates, id: \.self) { date in
                        Text(LedgerLocalization.date(date)).font(.body.weight(.medium))
                    }
                } else {
                    HStack(spacing: 4) {
                        ForEach(dates, id: \.self) { date in
                            if date != dates.first {
                                Rectangle().fill(LedgerPalette.accent.opacity(0.24))
                                    .frame(minWidth: 6, maxWidth: .infinity)
                                    .frame(height: 1)
                                    .accessibilityHidden(true)
                            }
                            Text(LedgerLocalization.date(date, template: calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMd" : "yMMMd"))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundColor(date == dates.first ? LedgerPalette.accent : .primary)
                                .lineLimit(1).minimumScaleFactor(0.72)
                                .layoutPriority(1)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LedgerLocalization.text("扣费预览")))
            .accessibilityValue(Text(dates.map { LedgerLocalization.date($0) }.joined(separator: ", ")))
        } else if cycle == .once, let due = draft.nextRenewal(on: now, calendar: calendar), due < calendar.startOfDay(for: now) {
            Label(LedgerLocalization.text("已逾期扣费") + " · " + LedgerLocalization.date(due), systemImage: "clock")
                .font(.footnote).foregroundColor(LedgerPalette.warning)
        }
    }

    private var trialStart: Date { savedLifecycle?.trialStartsOn ?? startsOn ?? trialReference }

    private func applyTrial(_ days: Int) {
        schedule.selectTrial(days, starting: trialStart, calendar: LedgerCalendar.current)
    }

    private func enableTrial(_ enabled: Bool) {
        if enabled { schedule.restoreTrial(starting: trialStart, calendar: LedgerCalendar.current) }
        else { schedule.removeTrial() }
    }

    private func changeStart(_ date: Date?) {
        startsOn = date
        if savedLifecycle?.trialStartsOn == nil {
            schedule.updateStart(date ?? trialReference, calendar: LedgerCalendar.current)
        }
    }

    @ViewBuilder
    private var trialControls: some View {
        Toggle("包含试用", isOn: Binding(get: { trialEndDate != nil }, set: enableTrial))
        if let end = trialEndDate {
            VStack(alignment: .leading, spacing: 5) {
                Text("试用时长").font(.footnote).foregroundColor(.secondary)
                HStack(spacing: 7) {
                    ForEach([7, 14, 30], id: \.self) { days in
                        Button { applyTrial(days) } label: {
                            Text(LedgerLocalization.format("%lld 天", days))
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(trialLength == days ? LedgerPalette.panel : LedgerPalette.accent)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(Capsule().fill(trialLength == days ? LedgerPalette.accent : LedgerPalette.accentFill))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityAddTraits(trialLength == days ? .isSelected : [])
                    }
                }
                if trialLength != nil && LedgerCalendar.current.isDate(renewalDate, inSameDayAs: end) {
                    Text(LedgerLocalization.format("试用从 %@ 开始，结束当天首次扣费。", LedgerLocalization.date(trialStart)))
                        .font(.footnote).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            DatePicker("试用结束", selection: Binding(
                get: { trialEndDate ?? renewalDate }, set: { schedule.setEnd($0) }
            ), displayedComponents: .date)
            if !LedgerCalendar.current.isDate(renewalDate, inSameDayAs: end) {
                Button("将首次扣费设为试用结束日") { schedule.alignCharge() }
            }
        }
    }

    private var managementSection: some View {
        Section(header: Text("商家管理")) {
            TextField("商家管理链接（选填）", text: $managementURL)
                .ledgerURLInput()
                .ledgerNoCapitalization()
                .disableAutocorrection(true)
                .accessibilityLabel(Text("商家管理链接"))
                .id(EditorField.link)
            fieldIssueRow(.link)

            if let url = LedgerValidation.parseManagementURL(managementURL) {
                Link(destination: url) {
                    Label("打开管理页面", systemImage: "arrow.up.right.square")
                }
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedLink: String { managementURL.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func optionalText(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func fieldIssue(_ field: EditorField) -> String? {
        switch field {
        case .name:
            return trimmedName.isEmpty || trimmedName.count > 100 ? LedgerLocalization.text("请填写订阅名称，最多 100 个字符。") : nil
        case .amount:
            return LedgerValidation.parseAmount(amountText) == nil
                ? LedgerLocalization.text("按系统数字格式输入 0 至 999999999 之间的金额，最多四位小数。") : nil
        case .trial:
            guard trialEndDate != nil,
                  schedule.hasTrialConflict(preserving: isCopying ? nil : original, mode: schedulePreview().renewalMode,
                                            calendar: LedgerCalendar.current) else { return nil }
            return LedgerLocalization.text("首笔扣费不能早于试用结束日。")
        case .plan:
            return (optionalText(planName)?.count ?? 0) > 100 ? LedgerLocalization.text("将套餐名称缩短至 100 个字符以内。") : nil
        case .paymentMethod:
            do {
                try LedgerValidation.validatePaymentMethod(optionalText(paymentMethod))
                return nil
            } catch {
                return error.localizedDescription
            }
        case .link:
            return !trimmedLink.isEmpty && LedgerValidation.parseManagementURL(trimmedLink) == nil
                ? LedgerLocalization.text("请输入以 https:// 或 http:// 开头的有效管理网址。") : nil
        case .notes:
            return notes.count > 2_000 ? LedgerLocalization.text("将备注缩短至 2,000 个字符以内。") : nil
        }
    }

    @ViewBuilder
    private func fieldIssueRow(_ field: EditorField) -> some View {
        if showsFieldIssues, let message = fieldIssue(field) {
            Text(message)
                .font(.footnote)
                .foregroundColor(LedgerPalette.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save(allowingDuplicate: Bool = false, scrollProxy: ScrollViewProxy? = nil) {
        if let invalid = EditorField.allCases.first(where: { fieldIssue($0) != nil }) {
            showsFieldIssues = true
            if [.plan, .paymentMethod, .link, .notes].contains(invalid) { showsOptions = true }
            DispatchQueue.main.async { scrollProxy?.scrollTo(invalid, anchor: .center) }
            return
        }
        guard let amount = LedgerValidation.parseAmount(amountText) else { return }
        if !allowingDuplicate && hasDuplicate(named: trimmedName) {
            activeAlert = .confirmDuplicate
            return
        }

        let subscription = Subscription(
            id: draftID,
            name: trimmedName,
            amount: amount,
            currencyCode: currencyCode,
            category: category,
            cycle: cycle,
            renewalDate: renewalDate,
            status: status,
            reminderDays: reminderDays, reminderStages: reminderStages,
            trialEndDate: trialEndDate,
            managementURL: trimmedLink,
            notes: notes,
            planName: optionalText(planName),
            paymentMethod: optionalText(paymentMethod),
            startsOn: startsOn,
            autoRenew: autoRenew,
            lifecycle: savedLifecycle,
            cardTheme: original?.cardTheme,
            appearance: appearance,
            customSchedule: customSchedule, priceChanges: priceChanges.isEmpty ? nil : priceChanges,
            advisory: isCopying ? nil : original?.advisory,
            family: isCopying ? nil : original?.family
        )

        do {
            try LedgerValidation.validate(subscription)
            try onSave(subscription)
            dismiss()
        } catch {
            activeAlert = .error(error.localizedDescription)
        }
    }

    private func hasDuplicate(named name: String) -> Bool {
        let normalized = Self.normalizedName(name)
        return existingSubscriptions.contains { record in
            record.id != subscriptionID && record.currencyCode == currencyCode
                && Self.normalizedName(record.name) == normalized
        }
    }

    private static func normalizedName(_ name: String) -> String {
        name.precomposedStringWithCompatibilityMapping
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private func delete() {
        guard let id = subscriptionID, let onDelete = onDelete else { return }
        do {
            try onDelete(id)
            dismiss()
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async { activeAlert = .error(message) }
        }
    }

    private func dismiss() {
        presentationMode.wrappedValue.dismiss()
    }

    private func requestDismiss() {
        if hasUnsavedChanges { activeAlert = .confirmDiscard }
        else { dismiss() }
    }

    private func alert(for item: EditorAlert) -> Alert {
        switch item {
        case .confirmDeletion:
            return Alert(
                title: Text("删除这条订阅？"),
                message: Text("订阅会移至「最近删除」，30 天内可恢复。已记录的付款和退款会保留。请在商家页面取消实际订阅。"),
                primaryButton: .destructive(Text("删除"), action: delete),
                secondaryButton: .cancel(Text("保留"))
            )
        case .error(let message):
            return Alert(title: Text("无法完成操作"), message: Text(message), dismissButton: .default(Text("好")))
        case .confirmDuplicate:
            return Alert(
                title: Text("发现同名订阅"),
                message: Text(LedgerLocalization.format("账本中已有同名的 %@ 订阅。继续保存会保留这两条记录。", currencyCode)),
                primaryButton: .default(Text("仍然保存")) {
                    DispatchQueue.main.async { save(allowingDuplicate: true) }
                },
                secondaryButton: .cancel(Text("返回编辑"))
            )
        case .confirmDiscard:
            return Alert(
                title: Text("放弃未保存的修改？"),
                primaryButton: .destructive(Text("放弃修改"), action: dismiss),
                secondaryButton: .cancel(Text("继续编辑"))
            )
        }
    }

    private enum EditorAlert: Identifiable {
        case confirmDeletion
        case error(String)
        case confirmDuplicate
        case confirmDiscard

        var id: Int {
            switch self {
            case .confirmDeletion: return 0
            case .error: return 1
            case .confirmDuplicate: return 2
            case .confirmDiscard: return 3
            }
        }
    }

    private enum EditorField: Hashable, CaseIterable {
        case name, amount, trial, plan, paymentMethod, link, notes
    }
}

private struct DraftAnnualCostChange {
    let before: CurrencyTotals
    let after: CurrencyTotals

    // Keep each side in its original currency. A cross-currency subtraction
    // would misrepresent a change of billing currency as a price change.
    var difference: Decimal? {
        before.currencyCode == after.currencyCode ? after.yearly - before.yearly : nil
    }

    init?(from original: Subscription, to draft: Subscription, on today: Date = Date(),
          calendar: Calendar = LedgerCalendar.current) {
        guard original.id == draft.id,
              original.amount != draft.amount || original.currencyCode != draft.currencyCode || original.cycle != draft.cycle
        else { return nil }

        func estimate(_ subscription: Subscription) -> CurrencyTotals? {
            guard subscription.status == .active, !subscription.renewalMode.stopsRepeating else { return nil }
            let state = subscription.lifecycleState(on: today, calendar: calendar)
            // A final installment before termination is not a recurring rate.
            guard state.phase == .active || state.phase == .scheduled || state.phase == .trial,
                  let first = state.nextChargeDate,
                  let followingDay = calendar.date(byAdding: .day, value: 1, to: first),
                  subscription.nextRenewal(on: followingDay, calendar: calendar) != nil else { return nil }
            return LedgerAnalytics.totals(LedgerSnapshot(subscriptions: [subscription]), on: today, calendar: calendar).first
        }
        guard let old = estimate(original), let new = estimate(draft) else { return nil }
        before = old
        after = new
    }
}

struct EditorSwipeGuard: UIViewControllerRepresentable {
    let protected: Bool

    func makeUIViewController(context: Context) -> Observer { Observer() }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.protectsSheet = protected
        observer.applyProtection()
    }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) {
        observer.restorePresentation()
    }

    final class Observer: UIViewController {
        var protectsSheet = false
        private weak var presentation: UIViewController?
        // The subscription and cover editors can share one presentation.
        // The last dirty editor to leave restores the original sheet policy.
        private final class Protection {
            let original: Bool
            var editors = Set<ObjectIdentifier>()

            init(original: Bool) { self.original = original }
        }

        private static let protections = NSMapTable<UIViewController, Protection>.weakToStrongObjects()

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applyProtection()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyProtection()
        }

        func applyProtection() {
            guard protectsSheet else { restorePresentation(); return }
            var ancestor = parent
            while let controller = ancestor {
                if controller.presentingViewController?.presentedViewController === controller {
                    if presentation !== controller {
                        restorePresentation()
                        presentation = controller
                        let protection = Self.protections.object(forKey: controller)
                            ?? Protection(original: controller.isModalInPresentation)
                        protection.editors.insert(ObjectIdentifier(self))
                        Self.protections.setObject(protection, forKey: controller)
                    }
                    controller.isModalInPresentation = true
                    return
                }
                ancestor = controller.parent
            }
            restorePresentation()
        }

        func restorePresentation() {
            guard let controller = presentation else { return }
            presentation = nil
            guard let protection = Self.protections.object(forKey: controller) else { return }
            protection.editors.remove(ObjectIdentifier(self))
            guard protection.editors.isEmpty else { return }
            controller.isModalInPresentation = protection.original
            Self.protections.removeObject(forKey: controller)
        }
    }
}

/// Keep every shortcut in the form's vertical reading order, including at
/// accessibility sizes where a single service name may need multiple lines.
struct ServiceSuggestionButtons<Choice: Identifiable, Content: View>: View {
    let choices: [Choice]
    let select: (Choice) -> Void
    let label: (Choice) -> Content
    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        let column = GridItem(sizeCategory.isAccessibilityCategory ? .flexible() : .adaptive(minimum: 132), spacing: 8)
        return LazyVGrid(columns: [column], spacing: 6) {
            ForEach(choices) { choice in
                Button { select(choice) } label: {
                    label(choice)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(LedgerPalette.accent)
                        .lineLimit(nil)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LedgerPalette.accent.opacity(0.09)))
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityHint(Text("填入名称和分类"))
            }
        }
    }
}

private enum SubscriptionPreset: String, CaseIterable, Identifiable {
    case tencentVideo = "腾讯视频"
    case bilibili = "哔哩哔哩大会员"
    case iqiyi = "爱奇艺"
    case youku = "优酷"
    case netEaseMusic = "网易云音乐"
    case qqMusic = "QQ 音乐"
    case appleMusic = "Apple Music"
    case appleTV = "Apple TV+"
    case iCloud = "iCloud+"
    case netflix = "Netflix"
    case disney = "Disney+"
    case spotify = "Spotify"
    case microsoft365 = "Microsoft 365"
    case googleOne = "Google One"
    case youtubePremium = "YouTube Premium"
    case baiduCloud = "百度网盘"
    case quarkCloud = "夸克网盘"
    case dropbox = "Dropbox"
    case adobe = "Adobe Creative Cloud"
    case notion = "Notion"
    case canva = "Canva"
    case chatGPT = "ChatGPT Plus"
    case githubCopilot = "GitHub Copilot"
    case strava = "Strava"
    case duolingo = "Duolingo"

    static let shortcuts: [Self] = [.iCloud, .appleMusic, .netflix, .spotify, .chatGPT, .youtubePremium]
    var id: Self { self }
    var displayName: String { LedgerLocalization.text(rawValue) }

    var category: SubscriptionCategory {
        switch self {
        case .iCloud, .googleOne, .baiduCloud, .quarkCloud, .dropbox: return .storage
        case .microsoft365, .adobe, .notion, .canva, .chatGPT, .githubCopilot: return .productivity
        case .strava: return .health
        case .duolingo: return .education
        default: return .entertainment
        }
    }
}

private struct SubscriptionPresetPicker: View {
    let onSelect: (SubscriptionPreset) -> Void

    @Environment(\.presentationMode) private var presentationMode
    @State private var query = ""

    private var matches: [SubscriptionPreset] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return SubscriptionPreset.allCases.filter { preset in
            words.allSatisfy { word in
                preset.rawValue.localizedStandardContains(word) ||
                    preset.displayName.localizedStandardContains(word) ||
                    preset.category.title.localizedStandardContains(word)
            }
        }
    }

    var body: some View {
        List {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                TextField("搜索服务或分类", text: $query)
                    .ledgerNoCapitalization()
                    .disableAutocorrection(true)
            }

            let results = matches
            if results.isEmpty {
                Text("未找到匹配的服务")
                    .foregroundColor(.secondary)
            } else {
                ForEach(results) { preset in
                    Button {
                        onSelect(preset)
                        presentationMode.wrappedValue.dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preset.displayName)
                                .foregroundColor(.primary)
                            Text(preset.category.title)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .ledgerGroupedList()
        .navigationTitle("常用服务")
        .ledgerInlineTitle()
    }
}

enum LedgerAmountInput {
    static func format(_ amount: Decimal, locale: Locale = LedgerLocalization.locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 4
        let number = NSDecimalNumber(decimal: amount)
        return formatter.string(from: number) ?? number.stringValue
    }
}

struct SubscriptionCurrencyPicker: View {
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.locale) private var locale
    @Binding var selection: String
    @State private var query = ""
    private let followMain: String?

    private static let commonCodes = LedgerCurrencyPreferences.frequentCodes

    init(selection: Binding<String>, followMain: String? = nil) {
        _selection = selection
        self.followMain = followMain
    }

    private var matchingCodes: [String] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return LedgerValidation.currencyCodes.filter { code in
            search.isEmpty || code.localizedCaseInsensitiveContains(search) || name(for: code).localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        let filtered = matchingCodes
        List {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                TextField("搜索货币或货币代码", text: $query)
                    .ledgerNoCapitalization()
                    .disableAutocorrection(true)
            }

            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if followMain != nil { row(for: "") }
                Section(header: Text("常用货币")) {
                    ForEach(Self.commonCodes.filter { filtered.contains($0) }, id: \.self, content: row(for:))
                }
                Section(header: Text("其他货币")) {
                    ForEach(filtered.filter { !Self.commonCodes.contains($0) }, id: \.self, content: row(for:))
                }
            } else if filtered.isEmpty {
                Text("未找到匹配的货币")
                    .foregroundColor(.secondary)
            } else {
                ForEach(filtered, id: \.self, content: row(for:))
            }
        }
        .ledgerGroupedList()
        .navigationTitle("选择货币")
        .ledgerInlineTitle()
    }

    private func name(for code: String) -> String {
        if code.isEmpty { return LedgerLocalization.text("跟随主显示币种") }
        return locale.localizedString(forCurrencyCode: code) ?? code
    }

    private func row(for code: String) -> some View {
        Button {
            selection = code
            presentationMode.wrappedValue.dismiss()
        } label: {
            HStack {
                Text(name(for: code))
                    .foregroundColor(.primary)
                Spacer()
                Text(verbatim: code.isEmpty ? (followMain ?? "") : code)
                    .foregroundColor(.secondary)
                if selection == code {
                    Image(systemName: "checkmark")
                        .foregroundColor(.accentColor)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(selection == code ? .isSelected : [])
    }
}
