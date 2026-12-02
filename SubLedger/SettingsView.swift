import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject var store: LedgerStore
    let onEditBudget: (String?) -> Void
    @AppStorage("launchesOnCards") private var launchesOnCards = false
    @AppStorage("subscriptionDeckDensity") private var cardDensity = DeckDensity.standard.rawValue
    @AppStorage("privateReminders") private var privateReminders = false
    @State private var showPrivacy = false
    @State private var showImporter = false
    @State private var readingBackup = false
    @State private var preparingExport: LedgerExport?
    @State private var showExporter = false
    @State private var exportDocument: LedgerDocument?
    @State private var backupPreview: BackupPreview?
    @State private var alert: SettingsAlert?

    private var currencyCodes: [String] {
        Set(store.snapshot.subscriptions.map(\.currencyCode))
            .union(store.snapshot.payments.map(\.currencyCode))
            .union(store.snapshot.budgets.keys)
            .sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("设置")
                        .font(.largeTitle.weight(.bold))
                        .foregroundColor(LedgerPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("提醒、预算与账本文件")
                        .font(.subheadline)
                        .foregroundColor(LedgerPalette.muted)
                }
                launchSection
                notificationSection
                budgetSection
                accountSection
                filesSection
                privacySection
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 24)
            .padding(.top, 30)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json], onCompletion: importBackup)
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: exportDocument?.type ?? .json,
            defaultFilename: exportDocument?.filename ?? "订阅账本"
        ) { result in
            if case let .failure(error) = result { alert = .error("导出失败", error.localizedDescription) }
        }
        .onChange(of: showExporter) { isPresented in
            if !isPresented { exportDocument = nil }
        }
        .sheet(item: $backupPreview) { preview in
            BackupPreviewView(preview: preview) {
                try store.replaceWithBackup(preview.incoming, replacing: preview.current)
            }
            .accentColor(LedgerPalette.accent)
        }
        .alert(item: $alert, content: makeAlert)
    }

    private var launchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("显示")
            card {
                HStack {
                    Text("启动页面")
                        .font(.body.weight(.medium))
                    Spacer()
                    Picker("启动页面", selection: $launchesOnCards) {
                        Text("财务概览").tag(false)
                        Text("订阅卡片").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(MenuPickerStyle())
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                Divider().padding(.leading, 14)
                HStack {
                    Text("订阅卡片密度")
                        .font(.body.weight(.medium))
                    Spacer()
                    Picker("订阅卡片密度", selection: $cardDensity) {
                        ForEach(DeckDensity.allCases) { density in
                            Text(density.title).tag(density.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(MenuPickerStyle())
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
            }
        }
    }

    private var notificationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("续费提醒")
            card {
                Button(action: manageNotifications) {
                    SettingsRow(title: "系统通知", detail: notificationStatus, symbol: "bell", accessory: "chevron.right")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(store.requestingNotifications || notificationsManagedInSystem)
                Divider().padding(.leading, 14)
                Toggle("隐藏通知详情", isOn: $privateReminders)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .onChange(of: privateReminders) { _ in store.refreshNotifications() }
            }
            footnote("提醒在当地时间 09:00 发送。暂停追踪会停用该订阅的提醒，预计扣费仍按计费规则计算。")
            if notificationsManagedInSystem {
                footnote("可在 Mac 的「系统设置 > 通知」中管理订阅账本的通知权限。")
            }
        }
    }

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("每月预算")
            card {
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
            footnote("按币种分别设置预算。总览会用该币种的本月预计扣费与预算对比。")
        }
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("管理订阅")
            if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
                card {
                    Link(destination: url) {
                        SettingsRow(title: "打开 Apple 订阅管理", symbol: "person.crop.circle", accessory: "arrow.up.right")
                    }
                }
            }
            footnote("在 Apple 的页面可更改或取消由 Apple 扣费的订阅。其他服务请到该商家管理。")
        }
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("备份与导出")
            card {
                if let error = store.loadError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.footnote).foregroundColor(LedgerPalette.ink)
                        Button("重新读取账本") {
                            store.reload()
                            store.refreshNotifications()
                        }
                        .foregroundColor(LedgerPalette.accent)
                    }
                    .padding(14)
                    Divider().padding(.leading, 48)
                }
                if store.damagedOriginal != nil {
                    Button { export(.damagedOriginal) } label: {
                        SettingsRow(
                            title: preparingExport == .damagedOriginal ? "正在读取原始文件…" : "保存损坏的原始账本",
                            detail: "将原始文件保存到文件 App",
                            symbol: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(preparingExport != nil || readingBackup)
                    Divider().padding(.leading, 48)
                }
                Group {
                    exportRow(.backup, title: "导出 JSON 备份", symbol: "square.and.arrow.up")
                    Divider().padding(.leading, 48)
                    exportRow(.subscriptions, title: "导出订阅列表（CSV）", symbol: "tablecells")
                    Divider().padding(.leading, 48)
                    exportRow(.payments, title: "导出支付记录（CSV）", symbol: "list.bullet.rectangle")
                }
                Divider().padding(.leading, 48)
                Group {
                    exportRow(.calendar, title: "导出未来 90 天日历（ICS）", symbol: "calendar")
                    Divider().padding(.leading, 48)
                    exportRow(.forecast, title: "导出未来 90 天预测（CSV）", symbol: "tablecells")
                }
                Divider().padding(.leading, 48)
                Button { showImporter = true } label: {
                    SettingsRow(title: readingBackup ? "正在读取备份…" : "导入 JSON 备份", symbol: "square.and.arrow.down")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(readingBackup || preparingExport != nil)
                if let recovery = store.importRecovery, let current = store.readableSnapshot {
                    Divider().padding(.leading, 48)
                    Button { alert = .undoImport(recovery, current: current) } label: {
                        SettingsRow(title: "撤销最近一次导入", symbol: "arrow.uturn.backward")
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(readingBackup || preparingExport != nil)
                }
            }
            footnote("JSON 备份包含订阅、支付、账单状态、生命周期记录和预算。新版备份可在 1.6 或更新版本恢复。")
            if store.importRecovery != nil {
                footnote("可以恢复导入前的账本。保存后续修改后，撤销选项将失效。")
            }
        }
    }

    private func exportRow(_ kind: LedgerExport, title: String, symbol: String) -> some View {
        Button { export(kind) } label: {
            SettingsRow(title: preparingExport == kind ? "正在准备文件…" : title, symbol: symbol)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(store.loadError != nil || preparingExport != nil || readingBackup)
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("关于")
            card {
                DisclosureGroup(isExpanded: $showPrivacy) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("订阅账本无需注册。订阅、预算和备注保存在设备的应用存储中，可能随系统备份保存。开发者不会收集或追踪这些数据。")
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
                Divider().padding(.leading, 48)
                Button { export(.diagnostics) } label: {
                    SettingsRow(
                        title: preparingExport == .diagnostics ? "正在准备诊断摘要…" : "导出诊断摘要",
                        detail: "包含应用版本、账本数量与读取状态",
                        symbol: "doc.text"
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(preparingExport != nil || readingBackup)
            }
        }
    }

    private var notificationStatus: String {
        if store.requestingNotifications { return "正在请求" }
        guard let status = store.authorizationStatus else { return "正在检查" }
        if RenewalNotifications.canDeliver(status) { return "已启用" }
        return status == .denied ? "已关闭" : "未授权"
    }

    private var notificationsManagedInSystem: Bool {
        guard let status = store.authorizationStatus else { return false }
        return status != .notDetermined && LedgerPlatform.notificationsSettings == nil
    }

    private func manageNotifications() {
        if let status = store.authorizationStatus, status != .notDetermined,
           let url = LedgerPlatform.notificationsSettings {
            openURL(url)
        } else if store.authorizationStatus == nil || store.authorizationStatus == .notDetermined {
            store.requestNotificationAccess()
        }
    }

    private func export(_ kind: LedgerExport) {
        guard preparingExport == nil, !readingBackup else { return }
        let original = store.damagedOriginal
        let diagnostics = kind == .diagnostics ? store.diagnostics : nil
        guard diagnostics != nil || (kind == .damagedOriginal ? original != nil : store.readableSnapshot != nil) else { return }
        let snapshot = store.snapshot
        let start = Date()
        preparingExport = kind
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                switch kind {
                case .backup: return try LedgerStorage.encodeBackup(snapshot)
                case .subscriptions: return LedgerStorage.exportCSV(snapshot)
                case .payments: return LedgerStorage.exportPaymentCSV(snapshot)
                case .calendar: return LedgerAnalytics.forecastICalendar(snapshot, startingOn: start)
                case .forecast: return LedgerAnalytics.forecastCSV(snapshot, startingOn: start)
                case .damagedOriginal:
                    guard let original = original else { throw CocoaError(.fileReadNoSuchFile) }
                    return try LedgerStorage.readDamagedOriginal(original)
                case .diagnostics:
                    guard let diagnostics = diagnostics else { throw CocoaError(.fileReadUnknown) }
                    return try LedgerStorage.encodeDiagnostics(diagnostics)
                }
            }
            DispatchQueue.main.async {
                preparingExport = nil
                switch result {
                case .success(let data):
                    exportDocument = LedgerDocument(data: data, type: kind.contentType, filename: kind.filename)
                    showExporter = true
                case .failure(let error):
                    alert = .error("导出失败", error.localizedDescription)
                }
            }
        }
    }

    private func importBackup(_ selection: Result<URL, Error>) {
        switch selection {
        case .failure(let error):
            alert = .error("无法选择备份", error.localizedDescription)
        case .success(let url):
            readingBackup = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try Self.readBackup(at: url) }
                DispatchQueue.main.async {
                    readingBackup = false
                    switch result {
                    case .success(let snapshot):
                        backupPreview = BackupPreview(incoming: snapshot, current: store.readableSnapshot)
                    case .failure(let error): alert = .error("无法导入备份", error.localizedDescription)
                    }
                }
            }
        }
    }

    nonisolated private static func readBackup(at url: URL) throws -> LedgerSnapshot {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<LedgerSnapshot, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result { try LedgerStorage.decodeBackup(from: file) }
        }
        if let result = result { return try result.get() }
        if let error = coordinationError { throw error }
        throw CocoaError(.fileReadUnknown)
    }

    private func makeAlert(_ item: SettingsAlert) -> Alert {
        switch item {
        case .error(let title, let message):
            return Alert(title: Text(title), message: Text(message), dismissButton: .default(Text("知道了")))
        case .undoImport(let recovery, let current):
            return Alert(
                title: Text("撤销最近一次导入？"),
                message: Text("当前账本有 \(counts(current))。\n将恢复导入前的 \(counts(recovery.snapshot))。"),
                primaryButton: .destructive(Text("恢复导入前的账本")) {
                    do { try store.undoImport(recovery.id, replacing: current) }
                    catch {
                        let message = error.localizedDescription
                        DispatchQueue.main.async { alert = .error("无法撤销导入", message) }
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func counts(_ snapshot: LedgerSnapshot) -> String {
        "\(snapshot.subscriptions.count) 项订阅、\(snapshot.payments.count) 笔支付、\(snapshot.billingReviews.count) 条账单状态、\(snapshot.lifecycleEvents.count) 条生命周期记录和 \(snapshot.budgets.count) 项预算"
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundColor(LedgerPalette.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func footnote(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundColor(LedgerPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(RoundedRectangle(cornerRadius: 16).fill(LedgerPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(LedgerPalette.divider, lineWidth: 1).allowsHitTesting(false))
    }
}

private struct BackupPreview: Identifiable {
    let id = UUID()
    let incoming: LedgerSnapshot
    let current: LedgerSnapshot?
}

private struct BackupPreviewView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var errorMessage: String?
    let preview: BackupPreview
    let replace: () throws -> Void

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(header: Text("本机账本")) {
                    if let current = preview.current {
                        details(current)
                    } else {
                        Text("当前账本无法读取。确认恢复后，原始文件会保留在本机。")
                            .foregroundColor(.secondary)
                    }
                }
                Section(header: Text("待导入的备份"), footer: Text("确认后会替换本机账本。")) {
                    details(preview.incoming)
                }
                if let errorMessage = errorMessage {
                    Section { Text(errorMessage).foregroundColor(.red) }
                }
            }
            .navigationTitle("导入预览")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("替换账本", action: confirm).foregroundColor(.red)
                }
            }
        }
    }

    private func details(_ snapshot: LedgerSnapshot) -> some View {
        let currencies = Set(snapshot.subscriptions.map(\.currencyCode))
            .union(snapshot.payments.map(\.currencyCode))
            .union(snapshot.budgets.keys)
            .sorted()
        let byStatus = Dictionary(grouping: snapshot.subscriptions, by: \.status).mapValues(\.count)
        let statuses = SubscriptionStatus.allCases.map { "\($0.title) \(byStatus[$0] ?? 0)" }
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(snapshot.subscriptions.count) 项订阅 · \(snapshot.budgets.count) 项预算")
            Text("\(snapshot.payments.count) 笔支付记录")
            Text("\(snapshot.billingReviews.count) 条账单状态 · \(snapshot.lifecycleEvents.count) 条生命周期记录")
            Text(currencies.isEmpty ? "暂无币种" : "币种 \(currencies.joined(separator: "、"))")
            Text(statuses.joined(separator: " · "))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func confirm() {
        do {
            try replace()
            presentationMode.wrappedValue.dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SettingsRow: View {
    let title: String
    var detail: String? = nil
    let symbol: String
    var accessory: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundColor(LedgerPalette.accent)
                .frame(width: 23)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundColor(LedgerPalette.ink)
                if let detail = detail {
                    Text(detail).font(.footnote).foregroundColor(LedgerPalette.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let accessory = accessory {
                Image(systemName: accessory)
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

    init(initialCode: String?, store: LedgerStore) {
        self.store = store
        let fallback = Locale.current.currencyCode.flatMap { LedgerValidation.currencyCodes.contains($0) ? $0 : nil } ?? "CNY"
        let code = initialCode ?? fallback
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
            error = "请按系统数字格式填写有效的金额。"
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

private enum SettingsAlert: Identifiable {
    case error(String, String)
    case undoImport(LedgerImportRecovery, current: LedgerSnapshot)

    var id: String {
        switch self {
        case .error(let title, let message): return "\(title)-\(message)"
        case .undoImport(let recovery, _): return recovery.id.uuidString
        }
    }
}

private enum LedgerExport {
    case backup, subscriptions, payments, calendar, forecast, damagedOriginal, diagnostics

    var contentType: UTType {
        switch self {
        case .backup, .damagedOriginal, .diagnostics: return .json
        case .subscriptions, .payments, .forecast: return .commaSeparatedText
        case .calendar: return .calendarEvent
        }
    }

    var filename: String {
        switch self {
        case .backup: return "订阅账本-备份"
        case .subscriptions: return "订阅账本-订阅列表"
        case .payments: return "订阅账本-支付记录"
        case .calendar: return "订阅账本-未来90天"
        case .forecast: return "订阅账本-未来90天预测"
        case .damagedOriginal: return "订阅账本-损坏原件"
        case .diagnostics: return "订阅账本-诊断摘要"
        }
    }
}

private struct LedgerDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText, .calendarEvent]

    let data: Data
    let type: UTType
    let filename: String

    init(data: Data, type: UTType, filename: String) {
        self.data = data
        self.type = type
        self.filename = filename
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
        type = configuration.contentType
        filename = configuration.file.preferredFilename ?? "订阅账本"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
