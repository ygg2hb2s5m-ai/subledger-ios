import SwiftUI
import UserNotifications

enum LedgerAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let preferenceKey = "ledgerAppearance"
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色模式"
        case .dark: return "深色模式"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor struct SettingsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.sizeCategory) private var sizeCategory
    @ObservedObject var store: LedgerStore
    private enum CurrencyRoute: String, Identifiable {
        case main, newSubscription, rates
        var id: String { rawValue }
    }
    @State private var currencyRoute: CurrencyRoute?
    @AppStorage(LedgerCurrencyPreferences.mainKey) private var mainCode = LedgerCurrencyPreferences.main()
    @AppStorage(LedgerCurrencyPreferences.newSubscriptionKey) private var newCode = ""
    @AppStorage(LedgerCurrencyPreferences.cardConversionKey) private var showCardConversion = true
    let onEditBudget: (String?) -> Void
    let onReplayLaunch: () -> Void
    @AppStorage(LedgerTab.launchPreferenceKey) private var preferredLaunchPage = ""
    @AppStorage(LedgerTab.legacyLaunchPreferenceKey) private var launchesOnCards = true
    @AppStorage(LedgerLocalization.preferenceKey) private var preferredLanguage = ""
    @AppStorage(LedgerAppearance.preferenceKey) private var appearance = LedgerAppearance.dark
    @AppStorage("privateReminders") private var privateReminders = false
    @AppStorage(LedgerPrivacyShield.preferenceKey) private var privatePreview = false
    @AppStorage(LedgerReminderClock.preferenceKey) private var reminderMinutes = LedgerReminderClock.defaultMinutes
    @State private var testNotification: TestNotification?
    @State private var showPrivacy = false
    @State private var showVoice = false
    var showBackup: Binding<Bool>? = nil
    @State private var showsLocalBackup = false
    @State private var showsCardAnimations = false

    init(store: LedgerStore, onEditBudget: @escaping (String?) -> Void,
         onReplayLaunch: @escaping () -> Void, showBackup: Binding<Bool>? = nil) {
        self.store = store
        self.onEditBudget = onEditBudget
        self.onReplayLaunch = onReplayLaunch
        self.showBackup = showBackup
    }

    private var backupNavigation: Binding<Bool> { showBackup ?? $showsLocalBackup }

    private var currencyCodes: [String] {
        let otherCodes = Set(store.snapshot.subscriptions.map(\.currencyCode))
            .union(store.snapshot.payments.map(\.currencyCode))
            .union(store.snapshot.budgets.keys)
            .subtracting([mainCode])
        return [mainCode] + otherCodes.sorted()
    }

    var body: some View {
        if backupNavigation.wrappedValue {
            BackupCenterView(store: store) { backupNavigation.wrappedValue = false }
        } else if showsCardAnimations {
            CardAnimationSettings { showsCardAnimations = false }
        } else {
            #if DEBUG && targetEnvironment(simulator)
            if LedgerSimulatorSmoke.arguments.contains("--reminders-smoke") {
                ScrollViewReader { reader in
                    settingsPage.onAppear {
                        DispatchQueue.main.async { reader.scrollTo("reminder-settings", anchor: .center) }
                    }
                }
            } else {
                settingsPage
            }
            #else
            settingsPage
            #endif
        }
    }

    private var settingsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("设置")
                        .font(.largeTitle.weight(.bold))
                        .foregroundColor(LedgerPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 14) {
                        Image("BrandIcon")
                            .resizable()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("订阅账本")
                                .font(.title3.weight(.semibold))
                                .foregroundColor(LedgerPalette.ink)
                            Button(action: onReplayLaunch) {
                                Label("重播启动动画", systemImage: "play.circle")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(LedgerPalette.accent)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
                launchSection
                currencySection
                notificationSection
                    #if DEBUG && targetEnvironment(simulator)
                    .id("reminder-settings")
                    #endif
                budgetSection
                AccessSettings(store: store)
                settingsCard {
                    Button { showVoice = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "waveform.circle.fill").foregroundColor(LedgerPalette.accent)
                            Text(featureText("Siri & Shortcuts", "Siri 与快捷指令"))
                                .font(.body.weight(.medium)).foregroundColor(LedgerPalette.ink)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Image(systemName: "chevron.forward").foregroundColor(LedgerPalette.muted)
                        }.padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 50)
                    }.buttonStyle(PlainButtonStyle())
                }
                .sheet(isPresented: $showVoice) { LedgerShortcutGuide() }
                accountSection
                backupEntrySection
                privacySection
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 24)
            .padding(.top, 30)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .background(LedgerCanvas().ignoresSafeArea())
        .sheet(item: $currencyRoute) { route in
            LedgerSheetNavigation {
                Group {
                    switch route {
                    case .main:
                        SubscriptionCurrencyPicker(selection: $mainCode)
                    case .newSubscription:
                        SubscriptionCurrencyPicker(selection: $newCode, followMain: mainCode)
                    case .rates:
                        RateOptionsView(store: store)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { currencyRoute = nil } }
                }
            }
        }
    }

    private var launchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading("显示")
            settingsCard {
                displayPicker("界面外观", selection: $appearance, value: Text(appearance.title)) {
                    ForEach(LedgerAppearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Divider().padding(.leading, 14)
                displayPicker("应用语言", selection: languageSelection, value: appLanguageLabel) {
                    Text("跟随系统").tag("")
                    ForEach(LedgerLanguage.allCases) { language in
                        Text(verbatim: language.displayName).tag(language.rawValue)
                    }
                }
                settingsFootnote("网页版支持简体中文、繁体中文和英语，iOS 版支持 13 种语言。")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                Divider().padding(.leading, 14)
                displayPicker("启动页面", selection: launchPageSelection,
                              value: Text(LocalizedStringKey(launchPageSelection.wrappedValue.launchTitleKey))) {
                    ForEach(LedgerTab.launchOptions) { page in
                        Text(LocalizedStringKey(page.launchTitleKey)).tag(page)
                    }
                }
                Divider().padding(.leading, 14)
                Button {
                    showsCardAnimations = true
                } label: {
                    SettingsRow(title: "卡片与动画", detail: "默认主题、堆叠密度和删除效果",
                                symbol: "rectangle.stack", accessory: "chevron.right")
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    private var launchPageSelection: Binding<LedgerTab> {
        Binding(
            get: { LedgerTab.launchPage(preference: preferredLaunchPage, legacyOpensCards: launchesOnCards) },
            set: { preferredLaunchPage = $0.rawValue }
        )
    }

    private var appLanguageLabel: Text {
        if let language = LedgerLanguage(rawValue: preferredLanguage) {
            return Text(verbatim: language.displayName)
        }
        return Text("跟随系统")
    }

    private func displayPicker<Selection: Hashable, Choices: View>(
        _ title: LocalizedStringKey, selection: Binding<Selection>, value: Text, @ViewBuilder choices: () -> Choices
    ) -> some View {
        let label = Text(title).font(.body.weight(.medium)).accessibilityHidden(true)
        let picker = Picker(selection: selection, content: choices) { Text(title) }
        let menu = Menu {
            picker.labelsHidden().pickerStyle(InlinePickerStyle())
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                value
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if sizeCategory.isAccessibilityCategory { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundColor(LedgerPalette.accent)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .frame(minHeight: 44, alignment: .leading)
            .ledgerCapsuleSurface(interactive: true)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(value)

        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 6) {
                    label
                    menu
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                HStack {
                    label
                    Spacer(minLength: 10)
                    menu
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
    }

    private var languageSelection: Binding<String> {
        Binding(get: { LedgerLanguage(rawValue: preferredLanguage)?.rawValue ?? "" },
                set: { preferredLanguage = $0 })
    }

    private func currencyTitle(_ code: String) -> String {
        guard let name = LedgerLocalization.locale.localizedString(forCurrencyCode: code), name != code else { return code }
        return code + " · " + name
    }

    private var currencySection: some View {
        let newLabel = newCode.isEmpty ? LedgerLocalization.text("跟随主显示币种") + " · " + mainCode : currencyTitle(newCode)
        return VStack(alignment: .leading, spacing: 10) {
            settingsHeading("货币与汇率")
            settingsCard {
                Button { currencyRoute = .main } label: {
                    SettingsRow(title: "主显示币种", detail: currencyTitle(mainCode),
                                symbol: "globe", accessory: "chevron.right")
                }.buttonStyle(PlainButtonStyle())
                Divider().padding(.leading, 48)
                Button { currencyRoute = .newSubscription } label: {
                    SettingsRow(title: "新增订阅默认币种", detail: newLabel,
                                symbol: "plus.circle", accessory: "chevron.right")
                }.buttonStyle(PlainButtonStyle())
                Divider().padding(.leading, 48)
                Toggle("卡片显示折算金额", isOn: $showCardConversion)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                Divider().padding(.leading, 48)
                Button { currencyRoute = .rates } label: {
                    SettingsRow(title: "汇率与换算", symbol: "dollarsign.circle", accessory: "chevron.right")
                }.buttonStyle(PlainButtonStyle())
            }
            settingsFootnote("更改语言不会更改币种。原始扣款金额和已保存的结算保持不变。")
        }
    }

    private var reminderTime: Binding<Date> {
        let calendar = LedgerCalendar.current
        return Binding(
            get: {
                let anchor = Date(timeIntervalSinceReferenceDate: 0)
                return LedgerReminderClock(minutes: reminderMinutes).date(for: anchor, lead: 0, calendar: calendar) ?? anchor
            },
            set: { value in
                reminderMinutes = calendar.component(.hour, from: value) * 60 + calendar.component(.minute, from: value)
            }
        )
    }

    private var notificationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading("续费提醒")
            settingsCard {
                Button(action: manageNotifications) {
                    SettingsRow(title: "系统通知", detail: notificationStatus, symbol: "bell", accessory: "chevron.right")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(store.requestingNotifications)
                Divider().padding(.leading, 14)
                DatePicker("提醒时间", selection: reminderTime, displayedComponents: .hourAndMinute)
                    .datePickerStyle(CompactDatePickerStyle())
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .onChange(of: reminderMinutes) { _ in store.refreshNotifications() }
                Divider().padding(.leading, 14)
                Toggle("隐藏通知详情", isOn: $privateReminders)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .onChange(of: privateReminders) { _ in store.refreshNotifications() }
                Divider().padding(.leading, 14)
                Button(action: sendTestNotification) {
                    SettingsRow(title: "发送测试通知", detail: canReceiveNotifications ? testNotification?.rawValue : nil,
                                symbol: "paperplane")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(!canSendTest)
                .opacity(canReceiveNotifications ? 1 : 0.55)
            }
            settingsFootnote(notificationSummary)
            ReminderCoverageView(store: store)
        }
    }

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading("每月预算")
            settingsCard {
                ForEach(currencyCodes, id: \.self) { code in
                    Button {
                        onEditBudget(code)
                    } label: {
                        SettingsRow(
                            title: code,
                            detail: store.snapshot.budgets[code].map { LedgerFormatting.amount($0, currencyCode: code) } ?? "未设置",
                            symbol: "creditcard",
                            accessory: "chevron.right"
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    Divider().padding(.leading, 48)
                }
                Button {
                    onEditBudget(nil)
                } label: {
                    SettingsRow(title: "设置币种预算", symbol: "plus.circle", accessory: "chevron.right")
                }
                .buttonStyle(PlainButtonStyle())
            }
            .disabled(store.loadError != nil)
            settingsFootnote("各币种预算会折算为主显示币种后合计。")
        }
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading("管理订阅")
            if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                settingsCard {
                    Link(destination: url) {
                        SettingsRow(title: "打开 Apple 订阅管理", symbol: "person.crop.circle", accessory: "arrow.up.right")
                    }
                }
            }
            settingsFootnote("在 Apple 的页面可更改或取消由 Apple 扣费的订阅。其他服务请到该商家管理。")
        }
    }

    private var backupEntrySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading("账本")
            settingsCard {
                Button { backupNavigation.wrappedValue = true } label: {
                    SettingsRow(
                        title: "数据与备份", detail: store.loadError == nil ? "自动备份、历史版本和数据检查" : "账本无法读取，可查看恢复选项",
                        symbol: "externaldrive", accessory: "chevron.right"
                    )
                }
                .buttonStyle(PlainButtonStyle())
                Divider().padding(.leading, 14)
                Toggle(isOn: $privatePreview) {
                    Text("在 App 切换器中隐藏账本")
                        .font(.body.weight(.medium))
                        .foregroundColor(LedgerPalette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 48)
            }
            settingsFootnote("切换到其他 App 时，用星回图标遮住账本预览。返回后自动显示。")
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading("关于")
            settingsCard {
                DisclosureGroup(isExpanded: $showPrivacy) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(featureText("Your ledger stays on this iPhone unless you choose iCloud or export a copy. Recognition runs on device. Optional rate updates download a public table without sending your ledger.", "账本默认保存在这部 iPhone，支持自选 iCloud 或导出副本。识别在本机完成。可选汇率更新只下载公开汇率表，不发送账本。"))
                        Text("通知由设备安排。你可在系统设置中控制通知；导出的文件会保存到你选择的位置。打开 Apple 或商家链接后，适用对方的隐私政策。")
                        Text("你可以删除记录，也可以通过 iOS 的“删除 App”移除本机账本。已导出的副本由你在文件存放位置管理。")
                    }
                    .font(.footnote)
                    .foregroundColor(LedgerPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
                } label: {
                    Label("隐私政策", systemImage: "lock.shield")
                        .font(.body.weight(.medium))
                        .foregroundColor(LedgerPalette.ink)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)

            }
        }
    }

    private var notificationStatus: String {
        if store.requestingNotifications { return "正在请求" }
        guard let status = store.authorizationStatus else { return "正在检查" }
        if status == .provisional { return "静默送达" }
        if RenewalNotifications.canDeliver(status) { return "已启用" }
        return status == .denied ? "已关闭" : "未授权"
    }

    private var canReceiveNotifications: Bool {
        store.authorizationStatus.map(RenewalNotifications.canDeliver) == true
    }

    private var notificationSummary: String {
        if store.authorizationStatus == .denied { return "要接收提醒，请在 iPhone 设置中允许通知。" }
        if store.authorizationStatus == .notDetermined { return "轻点“系统通知”以允许提醒。" }
        guard canReceiveNotifications, let plan = store.notificationPlan else { return "轻点提醒即可查看对应的订阅。" }
        if plan.failed { return TestNotification.failed.rawValue }
        guard let next = plan.next else { return "暂无已安排的提醒" }
        let date = LedgerLocalization.date(next, dateStyle: .medium, timeStyle: .short)
        return LedgerLocalization.format("下次提醒 · %@", date)
    }

    private enum TestNotification: String {
        case scheduling = "正在安排测试通知"
        case scheduled = "测试通知已安排，约 5 秒后发送。"
        case failed = "通知未能安排，请检查系统通知设置后重试。"
    }

    private var canSendTest: Bool {
        canReceiveNotifications && !store.requestingNotifications && testNotification != .scheduling && testNotification != .scheduled
    }

    private func sendTestNotification() {
        guard canSendTest else { return }
        testNotification = .scheduling
        store.sendTestNotification { scheduled in
            let result: TestNotification = scheduled ? .scheduled : .failed
            testNotification = result
            LedgerPlatform.announce(LedgerLocalization.text(result.rawValue))
            if scheduled {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { testNotification = nil }
            }
        }
    }

    private func manageNotifications() {
        if let status = store.authorizationStatus, status != .notDetermined,
           let url = LedgerPlatform.notificationsSettings {
            openURL(url)
        } else if store.authorizationStatus == nil || store.authorizationStatus == .notDetermined {
            store.requestNotificationAccess()
        }
    }

}

private struct CardAnimationSettings: View {
    let onBack: () -> Void
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""
    @AppStorage("subscriptionDeckDensity") private var cardDensity = DeckDensity.standard.rawValue
    @AppStorage("cardDynamicBackgrounds") private var dynamicBackgrounds = true
    @AppStorage("cardGloss") private var gloss = true
    @AppStorage("cardHaptics") private var haptics = true
    @AppStorage("cardSounds") private var sounds = false
    @AppStorage("cardReduceOnLowPower") private var reduceOnLowPower = true
    @AppStorage("cardDeleteEffect") private var deleteEffect = "shred"
    @AppStorage("cardAnimationSpeed") private var animationSpeed = "standard"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onBack) { Label("返回设置", systemImage: layoutDirection.ledgerBackChevron).frame(minHeight: 44) }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.cancelAction)
                .foregroundColor(LedgerPalette.accent)
                .padding(.horizontal, 22)
            Form {
                Section(header: Text("卡片外观")) {
                    Picker("默认主题", selection: Binding(
                        get: { CardBackgroundCatalog.canonicalID(defaultPreset) },
                        set: { defaultPreset = $0 }
                    )) {
                        Text("随订阅分类").tag("")
                        ForEach(CardBackgroundCatalog.presets, id: \.id) { preset in
                            Text(preset.title).tag(preset.id)
                        }
                    }
                    Picker("堆叠密度", selection: $cardDensity) {
                        ForEach(DeckDensity.allCases) { density in Text(density.title).tag(density.rawValue) }
                    }
                }
                Section(header: Text("视觉反馈")) {
                    Toggle("动态背景", isOn: $dynamicBackgrounds)
                    Toggle("材质光泽", isOn: $gloss)
                    Toggle("触觉反馈", isOn: $haptics)
                    Toggle("低电量模式下降低动效", isOn: $reduceOnLowPower)
                }
                Section(header: Text("删除反馈"), footer: Group {
                    if deleteEffect == "shred" {
                        Text("选择光轨封面后，删除时会播放对应的消散效果。")
                    }
                }) {
                    Picker("删除动画", selection: $deleteEffect) {
                        Text("随封面消散").tag("shred")
                        Text("像素消散").tag("pixel")
                        Text("纸片分解").tag("paper")
                        Text("简洁淡出").tag("fade")
                        Text("无动画").tag("none")
                    }
                    Picker("动画速度", selection: $animationSpeed) {
                        Text("简洁").tag("simple")
                        Text("标准").tag("standard")
                        Text("沉浸").tag("immersive")
                    }
                    Toggle("删除音效", isOn: $sounds)
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerCanvas().ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("卡片与动画"))
    }
}

@MainActor func settingsHeading(_ title: String) -> some View {
    Text(LocalizedStringKey(title))
        .font(.headline)
        .foregroundColor(LedgerPalette.ink)
        .accessibilityAddTraits(.isHeader)
}

@MainActor func settingsFootnote(_ message: String) -> some View {
    Text(LocalizedStringKey(message))
        .font(.footnote)
        .foregroundColor(LedgerPalette.muted)
        .fixedSize(horizontal: false, vertical: true)
}

@MainActor func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 0, content: content)
        .background(RoundedRectangle(cornerRadius: 16).fill(LedgerPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(LedgerPalette.divider, lineWidth: 1).allowsHitTesting(false))
}

struct SettingsRow: View {
    let title: String
    var detail: String? = nil
    let symbol: String
    var accessory: String? = nil
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 23)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title)).font(.body.weight(.medium)).foregroundColor(LedgerPalette.ink)
                if let detail = detail {
                    Text(LocalizedStringKey(detail)).font(.footnote).foregroundColor(LedgerPalette.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let accessory = accessory {
                Image(systemName: accessory == "chevron.right" ? layoutDirection.ledgerForwardChevron : accessory)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(LedgerPalette.muted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct BudgetEditorView: View {
    @Environment(\.presentationMode) private var presentationMode
    @ObservedObject var store: LedgerStore
    @State private var currencyCode: String
    @State private var amountText: String
    @State private var error: String?

    init(initialCode code: String, store: LedgerStore) {
        self.store = store
        _currencyCode = State(initialValue: code)
        _amountText = State(initialValue: store.snapshot.budgets[code].map { LedgerAmountInput.format($0) } ?? "")
    }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(header: Text("每月支出上限"), footer: Text("留空并保存可移除该币种的预算。")) {
                    NavigationLink(destination: SubscriptionCurrencyPicker(selection: $currencyCode)) {
                        HStack {
                            Text("币种")
                            Spacer()
                            Text(currencyCode).foregroundColor(.secondary)
                        }
                    }
                    TextField("金额", text: $amountText)
                        .ledgerDecimalInput()
                        .accessibilityLabel(Text("预算金额"))
                }
                if let error = error {
                    Text(error).font(.footnote).foregroundColor(.red)
                }
            }
            .navigationTitle("每月预算")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                }
            }
            .onChange(of: currencyCode) { code in
                amountText = store.snapshot.budgets[code].map { LedgerAmountInput.format($0) } ?? ""
                error = nil
            }
        }
    }

    private func save() {
        let input = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = LedgerValidation.parseAmount(input)
        guard input.isEmpty || amount != nil else {
            error = LedgerLocalization.text("请按系统数字格式填写有效的金额。")
            return
        }
        do {
            try store.setBudget(amount, currencyCode: currencyCode)
            presentationMode.wrappedValue.dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
