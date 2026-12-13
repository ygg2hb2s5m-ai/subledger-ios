import SwiftUI
import UIKit

struct SubscriptionEditorView: View {
    @Environment(\.presentationMode) private var presentationMode
    @ScaledMetric(relativeTo: .body) private var notesHeight: CGFloat = 90

    private let original: Subscription?
    private let existingSubscriptions: [Subscription]
    private let onSave: (Subscription) throws -> Void
    private let onDelete: ((Subscription.ID) throws -> Void)?

    @State private var initialDraft: Subscription
    @State private var name: String
    @State private var amountText: String
    @State private var currencyCode: String
    @State private var category: SubscriptionCategory
    @State private var cycle: BillingCycle
    @State private var renewalDate: Date
    @State private var status: SubscriptionStatus
    @State private var reminderDays: Int?
    @State private var trialEndDate: Date?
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
        existingSubscriptions: [Subscription],
        onSave: @escaping (Subscription) throws -> Void,
        onDelete: ((Subscription.ID) throws -> Void)? = nil
    ) {
        self.original = subscription
        self.existingSubscriptions = existingSubscriptions
        self.onSave = onSave
        self.onDelete = onDelete

        let initial = subscription ?? Subscription(
            name: "",
            amount: 0,
            currencyCode: Locale.current.currencyCode.flatMap { code in
                LedgerValidation.currencyCodes.contains(code) ? code : nil
            } ?? "CNY",
            renewalDate: initialRenewalDate ?? Date()
        )
        _initialDraft = State(initialValue: initial)
        _name = State(initialValue: initial.name)
        _amountText = State(initialValue: subscription.map { LedgerAmountInput.format($0.amount) } ?? "")
        _currencyCode = State(initialValue: initial.currencyCode)
        _category = State(initialValue: initial.category)
        _cycle = State(initialValue: initial.cycle)
        _renewalDate = State(initialValue: initial.renewalDate)
        _status = State(initialValue: initial.status)
        _reminderDays = State(initialValue: initial.reminderDays)
        _trialEndDate = State(initialValue: initial.trialEndDate)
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
        return isCopying || name != initialDraft.name || amountText != initialAmountText
            || currencyCode != initialDraft.currencyCode || category != initialDraft.category || cycle != initialDraft.cycle
            || !calendar.isDate(renewalDate, inSameDayAs: initialDraft.renewalDate) || status != initialDraft.status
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
                    basicsSection
                    scheduleSection
                    estimateSection
                    trialSection
                    metadataSection
                    managementSection
                    appearanceSection

                    Section(header: Text("备注（选填）")) {
                        TextEditor(text: $notes)
                            .frame(minHeight: notesHeight)
                            .accessibilityLabel(Text("备注"))
                            .id(EditorField.notes)
                        fieldIssueRow(.notes)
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
    }

    private var appearanceSection: some View {
        Section(header: Text("个性化")) {
            NavigationLink(destination: CardAppearanceEditor(
                subscription: appearancePreview,
                snapshot: LedgerSnapshot(subscriptions: existingSubscriptions),
                onSave: { appearance = $0 }
            )) {
                Label("卡片外观", systemImage: "paintpalette")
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
        Section(header: Text("基本信息")) {
            if subscriptionID != nil {
                Button {
                    isCopying = true
                } label: {
                    Label("复制为新订阅", systemImage: "doc.on.doc")
                }
                .accessibilityHint(Text("使用当前表单内容新建记录"))
            }

            if original == nil {
                NavigationLink(destination: SubscriptionPresetPicker(onSelect: applyPreset)) {
                    Label("从常用服务添加", systemImage: "list.bullet.rectangle")
                }
                .accessibilityHint(Text("填入名称、分类和每月扣费周期"))
            }

            TextField("订阅名称，例如 iCloud+", text: $name)
                .accessibilityLabel(Text("订阅名称"))
                .id(EditorField.name)
            fieldIssueRow(.name)

            HStack {
                Text("金额")
                    .accessibilityHidden(true)
                TextField(LedgerAmountInput.format(0), text: $amountText)
                    .ledgerDecimalInput()
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(Text("金额"))
            }
            .id(EditorField.amount)
            fieldIssueRow(.amount)
            if subscriptionID != nil, let price = LedgerValidation.parseAmount(amountText),
               price != initialDraft.amount || currencyCode != initialDraft.currencyCode {
                Text("修改金额或币种会重新计算以往的计划支出，已记录的付款和退款保持不变。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currencyCode)) {
                HStack {
                    Text("货币")
                    Spacer()
                    Text(currencyCode)
                        .foregroundColor(.secondary)
                }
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
        name = preset.rawValue
        category = preset.category
        cycle = .monthly
    }

    private var scheduleSection: some View {
        Section(header: Text("扣费与提醒"), footer: scheduleFooter) {
            Picker("扣费周期", selection: $cycle) {
                ForEach(BillingCycle.allCases) { cycle in
                    Text(cycle.title).tag(cycle)
                }
            }
            DatePicker("扣费日期", selection: $renewalDate, displayedComponents: .date)
            Toggle("记录订阅开始日", isOn: Binding(
                get: { startsOn != nil },
                set: { startsOn = $0 ? startsOn ?? renewalDate : nil }
            ))
            if startsOn != nil {
                DatePicker("订阅开始日", selection: Binding(
                    get: { startsOn ?? renewalDate },
                    set: { startsOn = $0 }
                ), displayedComponents: .date)
            }
            let now = Date()
            if let plannedCharge = schedulePreview().nextRenewal(on: now) {
                let dateLabel = LedgerCalendar.current.startOfDay(for: now) > plannedCharge ? LedgerLocalization.text("已逾期扣费") : LedgerLocalization.text("下次计划扣费")
                VStack(alignment: .leading, spacing: 4) {
                    Text(dateLabel)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text(plannedCharge, style: .date)
                        .font(.body.weight(.medium))
                }
                .accessibilityElement(children: .combine)
            }
            Picker("到期提醒", selection: $reminderDays) {
                Text("已关闭").tag(nil as Int?)
                ForEach(0...30, id: \.self) { day in
                    Text(day == 0 ? LedgerLocalization.text("扣费当天") : LedgerLocalization.format("提前 %lld 天", day)).tag(Optional(day))
                }
            }
        }
    }

    private func schedulePreview(amount: Decimal = 0) -> Subscription {
        Subscription(
            id: original?.id ?? UUID(), name: "", amount: amount, currencyCode: currencyCode,
            cycle: cycle, renewalDate: renewalDate, status: status, trialEndDate: trialEndDate,
            startsOn: startsOn, autoRenew: autoRenew, lifecycle: savedLifecycle
        )
    }

    @ViewBuilder
    private var estimateSection: some View {
        if status == .active, cycle != .once, let amount = LedgerValidation.parseAmount(amountText),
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
            if savedLifecycle?.trackingPaused == true {
                Text("已暂停提醒")
            } else if status == .cancelled || status == .completed {
                Text(LedgerLocalization.text("到期提醒") + " · " + LedgerLocalization.text("未开启"))
            } else if reminderDays != nil {
                Text(LedgerLocalization.text("提醒时间") + " · " + RenewalNotifications.timeLabel)
                Text(cycle == .once
                    ? LedgerLocalization.text("一次性扣费可在支付后标为已完成。提醒时间为当地时间上午 9:00。")
                    : LedgerLocalization.text("提醒时间为当地时间上午 9:00。"))
            }
            if let notice = reminderTimingNotice {
                Text(notice)
            }
        }
    }

    private var reminderTimingNotice: String? {
        guard status == .active, savedLifecycle?.trackingPaused != true, let lead = reminderDays else { return nil }
        let calendar = LedgerCalendar.current
        if !isCopying, let original = original, original.status == status, original.cycle == cycle,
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

    private var trialSection: some View {
        Section(header: Text("试用")) {
            Toggle("包含试用", isOn: Binding(
                get: { trialEndDate != nil },
                set: { trialEndDate = $0 ? trialEndDate ?? renewalDate : nil }
            ))
            if let trialEnd = trialEndDate {
                DatePicker("试用结束", selection: Binding(
                    get: { trialEndDate ?? renewalDate },
                    set: { trialEndDate = $0 }
                ), displayedComponents: .date)
                if !LedgerCalendar.current.isDate(renewalDate, inSameDayAs: trialEnd) {
                    Button("将首次扣费设为试用结束日") { renewalDate = trialEnd }
                }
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
            scrollProxy?.scrollTo(invalid, anchor: .center)
            return
        }
        guard let amount = LedgerValidation.parseAmount(amountText) else { return }
        if !allowingDuplicate && hasDuplicate(named: trimmedName) {
            activeAlert = .confirmDuplicate
            return
        }

        let subscription = Subscription(
            id: subscriptionID ?? UUID(),
            name: trimmedName,
            amount: amount,
            currencyCode: currencyCode,
            category: category,
            cycle: cycle,
            renewalDate: renewalDate,
            status: status,
            reminderDays: reminderDays,
            trialEndDate: trialEndDate,
            managementURL: trimmedLink,
            notes: notes,
            planName: optionalText(planName),
            paymentMethod: optionalText(paymentMethod),
            startsOn: startsOn,
            autoRenew: autoRenew,
            lifecycle: savedLifecycle,
            cardTheme: original?.cardTheme,
            appearance: appearance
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
        case name, amount, plan, paymentMethod, link, notes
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
        private var wasProtected = false

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applyProtection()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyProtection()
        }

        func applyProtection() {
            var ancestor = parent
            while let controller = ancestor {
                if controller.presentingViewController?.presentedViewController === controller {
                    if presentation !== controller {
                        restorePresentation()
                        presentation = controller
                        wasProtected = controller.isModalInPresentation
                    }
                    controller.isModalInPresentation = wasProtected || protectsSheet
                    return
                }
                ancestor = controller.parent
            }
            restorePresentation()
        }

        func restorePresentation() {
            presentation?.isModalInPresentation = wasProtected
            presentation = nil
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

    var id: Self { self }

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
                    LedgerLocalization.text(preset.rawValue).localizedStandardContains(word) ||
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
                            Text(LedgerLocalization.text(preset.rawValue))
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
    @Binding var selection: String
    @State private var query = ""

    private static let commonCodes = ["CNY", "HKD", "TWD", "USD", "JPY", "EUR", "GBP", "SGD", "AUD", "CAD"]

    init(selection: Binding<String>) {
        _selection = selection
    }

    private var matchingCodes: [String] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return LedgerValidation.currencyCodes.filter { code in
            search.isEmpty || code.localizedCaseInsensitiveContains(search) || name(for: code).localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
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
                Section(header: Text("常用货币")) {
                    ForEach(Self.commonCodes.filter { matchingCodes.contains($0) }, id: \.self, content: row(for:))
                }
                Section(header: Text("其他货币")) {
                    ForEach(matchingCodes.filter { !Self.commonCodes.contains($0) }, id: \.self, content: row(for:))
                }
            } else if matchingCodes.isEmpty {
                Text("未找到匹配的货币")
                    .foregroundColor(.secondary)
            } else {
                ForEach(matchingCodes, id: \.self, content: row(for:))
            }
        }
        .ledgerGroupedList()
        .navigationTitle("选择货币")
        .ledgerInlineTitle()
    }

    private func name(for code: String) -> String {
        LedgerLocalization.locale.localizedString(forCurrencyCode: code) ?? code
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
                Text(code)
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
