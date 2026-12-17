import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct BackupCenterView: View {
    @ObservedObject var store: LedgerStore
    let onBack: () -> Void

    @EnvironmentObject private var cloud: LedgerCloudSync
    @State private var showingCloud = false
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage("automaticLedgerBackups") private var automaticBackups = true
    @AppStorage("ledgerBackupRetention") private var retentionCount = 15
    @AppStorage("lastLedgerIntegrityCheck") private var lastIntegrityCheck: Double = 0
    @State private var showImporter = false
    @State private var readingBackup = false
    @State private var preparingExport: LedgerExport?
    @State private var showExporter = false
    @State private var exportDocument: LedgerDocument?
    @State private var backupPreview: BackupPreview?
    @State private var passwordIntent: BackupPasswordIntent?
    @State private var passwordError: String?
    @State private var checkpoints: [LedgerCheckpoint] = []
    @State private var checkpointListIssue: String?
    @State private var loadingCheckpoints = true
    @State private var checkpointLoadID: UUID?
    @State private var checkpointWork: BackupWork?
    @State private var integrity: LedgerIntegrityReport?
    @State private var alert: SettingsAlert?

    init(store: LedgerStore, onBack: @escaping () -> Void) {
        self.store = store
        self.onBack = onBack
    }

    var body: some View {
        Group {
            if let preview = backupPreview {
                BackupPreviewView(preview: preview, onCancel: { backupPreview = nil }) {
                    alert = .restoreFile(preview)
                }
            } else if let intent = passwordIntent {
                BackupPasswordView(intent: intent, waiting: readingBackup || preparingExport != nil, issue: passwordError) {
                    passwordIntent = nil
                    passwordError = nil
                } submit: { password in
                    submitPassword(password, for: intent)
                }
            } else {
                page
            }
        }
        #if DEBUG
        .onAppear { LedgerSimulatorSmoke.mark("backup") }
        #endif
        .onAppear(perform: refreshCheckpoints)
        .sheet(isPresented: $showingCloud, onDismiss: refreshCheckpoints) {
            CloudCenterView(store: store).environmentObject(cloud)
        }
        .onReceive(store.$backupIssue.dropFirst()) { _ in
            if checkpointWork == nil { refreshCheckpoints() }
        }
        .onChange(of: store.readableSnapshot) { _ in integrity = nil }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .encryptedLedgerBackup ?? .data],
            onCompletion: importBackup
        )
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: exportDocument?.type ?? .json,
            defaultFilename: exportDocument?.filename ?? LedgerLocalization.text("订阅账本")
        ) { result in
            if case let .failure(error) = result { alert = .error(LedgerLocalization.text("导出失败"), error.localizedDescription) }
        }
        .onChange(of: showExporter) { isPresented in
            if !isPresented { exportDocument = nil }
        }
        .alert(item: $alert, content: makeAlert)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Button(action: onBack) {
                        Label("返回设置", systemImage: layoutDirection.ledgerBackChevron)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(LedgerPalette.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainButtonStyle())
                    Text("数据与备份")
                        .font(.largeTitle.weight(.bold))
                        .foregroundColor(LedgerPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                settingsCard {
                    Button { showingCloud = true } label: {
                        SettingsRow(title: featureText("iCloud & recovery", "iCloud 与恢复"),
                                    detail: cloud.summary, symbol: "icloud")
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isWorking)
                }
                integritySection
                automaticSection
                historySection
                recentDeletionSection
                filesSection
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .background(LedgerPalette.canvas)
    }

    private var retention: LedgerCheckpointRetention {
        LedgerCheckpointRetention(rawValue: retentionCount) ?? .fifteen
    }

    private var retentionSelection: Binding<Int> {
        Binding(get: { retention.rawValue }, set: { value in
            guard value != retention.rawValue,
                  let next = LedgerCheckpointRetention(rawValue: value) else { return }
            if checkpoints.count > value { alert = .changeRetention(next) }
            else { applyRetention(next) }
        })
    }

    private var isWorking: Bool {
        readingBackup || preparingExport != nil || checkpointWork != nil
    }

    private var integritySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading(LedgerLocalization.text("数据完整性"))
            settingsCard {
                if let issue = store.loadError {
                    SettingsRow(title: LedgerLocalization.text("账本无法读取"), detail: issue, symbol: "exclamationmark.circle")
                } else if let snapshot = store.readableSnapshot {
                    SettingsRow(title: LedgerLocalization.text("本机账本可读取"), detail: counts(snapshot), symbol: "checkmark.circle")
                }
                if let integrity = integrity {
                    Divider().padding(.leading, 48)
                    SettingsRow(title: LedgerLocalization.text("已完成完整性检查"), detail: dateAndTime(integrity.checkedAt), symbol: "checkmark.shield")
                    integrityDetails(integrity)
                } else if lastIntegrityCheck > 0 {
                    Divider().padding(.leading, 48)
                    SettingsRow(title: LedgerLocalization.text("上次完整性检查"), detail: dateAndTime(Date(timeIntervalSince1970: lastIntegrityCheck)), symbol: "checkmark.shield")
                }
                Divider().padding(.leading, 48)
                Button(action: checkIntegrity) {
                    SettingsRow(title: checkpointWork == .checkIntegrity ? LedgerLocalization.text("正在检查…") : LedgerLocalization.text("检查账本与备份"), symbol: "checkmark.shield")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(isWorking || loadingCheckpoints)
            }
        }
    }

    private func integrityDetails(_ report: LedgerIntegrityReport) -> some View {
        let issues = report.invalidPaymentLinkCount + report.invalidEventLinkCount + report.unreadableCheckpointCount
        let detached = report.detachedPaymentCount + report.detachedReviewCount + report.detachedEventCount
        return VStack(alignment: .leading, spacing: 4) {
            Text(issues == 0 ? LedgerLocalization.text("关联记录和历史备份检查通过。") : LedgerLocalization.format("发现 %lld 项需要核查。", issues))
                .foregroundColor(issues == 0 ? LedgerPalette.muted : LedgerPalette.warning)
            if let byteCount = report.ledgerByteCount {
                Text(LedgerLocalization.format("账本文件 %@", ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)))
            }
            if report.invalidPaymentLinkCount > 0 { Text(LedgerLocalization.format("无效支付关联 %lld 项", report.invalidPaymentLinkCount)) }
            if report.invalidEventLinkCount > 0 { Text(LedgerLocalization.format("无效事件关联 %lld 项", report.invalidEventLinkCount)) }
            if report.unreadableCheckpointCount > 0 { Text(LedgerLocalization.format("无法读取的备份 %lld 个", report.unreadableCheckpointCount)) }
            if detached > 0 { Text(LedgerLocalization.format("保留了 %lld 条独立历史记录，原订阅已移除。", detached)) }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var automaticSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading(LedgerLocalization.text("本机备份"))
            settingsCard {
                Toggle("每日自动备份", isOn: $automaticBackups)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .onChange(of: automaticBackups) { enabled in
                        if enabled { store.refreshAutomaticBackups() }
                    }
                Divider().padding(.leading, 14)
                HStack {
                    Text("保留版本数")
                    Spacer()
                    Picker("保留版本数", selection: retentionSelection) {
                        ForEach(LedgerCheckpointRetention.allCases, id: \.rawValue) { retention in
                            Text(LedgerLocalization.format("%lld 个", retention.rawValue)).tag(retention.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(MenuPickerStyle())
                    .disabled(isWorking || loadingCheckpoints)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                Divider().padding(.leading, 48)
                Button(action: createCheckpoint) {
                    SettingsRow(
                        title: checkpointWork == .create ? LedgerLocalization.text("正在生成备份…") : LedgerLocalization.text("立即备份"),
                        detail: checkpoints.first.map { LedgerLocalization.format("最近备份 %@", dateAndTime($0.createdAt)) }, symbol: "square.and.arrow.down"
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(store.loadError != nil || isWorking || loadingCheckpoints)
            }
            settingsFootnote(LedgerLocalization.text("每日首次打开时备份。本机保留最近的版本。"))
            if let issue = store.backupIssue { settingsFootnote(issue).foregroundColor(LedgerPalette.warning) }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading(LedgerLocalization.text("历史版本"))
            settingsCard {
                if loadingCheckpoints {
                    SettingsRow(title: LedgerLocalization.text("正在读取版本…"), symbol: "clock.arrow.circlepath")
                } else if checkpoints.isEmpty && checkpointListIssue == nil {
                    SettingsRow(title: LedgerLocalization.text("暂无本机备份版本"), symbol: "tray")
                }
                ForEach(checkpoints) { entry in
                    Button { openCheckpoint(entry) } label: {
                        SettingsRow(
                            title: dateAndTime(entry.createdAt),
                            detail: "\(checkpointLabel(entry.kind)) · \(ByteCountFormatter.string(fromByteCount: Int64(entry.byteCount), countStyle: .file))",
                            symbol: "clock.arrow.circlepath", accessory: "chevron.right"
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isWorking || loadingCheckpoints)
                    Divider().padding(.leading, 48)
                }
                Button(action: refreshCheckpoints) {
                    SettingsRow(title: LedgerLocalization.text("刷新历史版本"), symbol: "arrow.clockwise")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(isWorking || loadingCheckpoints)
            }
            if let issue = checkpointListIssue { settingsFootnote(issue).foregroundColor(LedgerPalette.warning) }
        }
    }

    @ViewBuilder private var recentDeletionSection: some View {
        if store.readableSnapshot != nil {
            let recoverable = store.snapshot.recentlyDeleted.filter(isRecentDeletion).sorted { $0.deletedOn > $1.deletedOn }
            VStack(alignment: .leading, spacing: 10) {
                settingsHeading(LedgerLocalization.text("最近删除"))
                settingsCard {
                    if recoverable.isEmpty {
                        SettingsRow(title: LedgerLocalization.text("暂无可恢复的订阅"), symbol: "trash")
                    } else {
                        ForEach(recoverable) { item in
                            Menu {
                                Button("恢复订阅") { alert = .restoreDeleted(item.id, item.subscription.name) }
                                Button("永久清除") { alert = .purgeDeleted(item.id, item.subscription.name) }
                            } label: {
                                SettingsRow(title: item.subscription.name, detail: LedgerLocalization.format("删除于 %@", item.date().map { LedgerLocalization.date($0) } ?? item.deletedOn), symbol: "trash", accessory: "ellipsis")
                            }
                            .disabled(isWorking)
                        }
                    }
                }
                settingsFootnote(LedgerLocalization.text("删除的订阅可在 30 天内恢复。支付历史单独保存。"))
            }
        }
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsHeading(LedgerLocalization.text("备份与导出"))
            settingsCard {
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
                            title: preparingExport == .damagedOriginal ? LedgerLocalization.text("正在读取原始文件…") : LedgerLocalization.text("保存损坏的原始账本"),
                            detail: LedgerLocalization.text("将原始文件保存到指定位置"),
                            symbol: "square.and.arrow.up"
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isWorking)
                    Divider().padding(.leading, 48)
                }
                Group {
                    exportRow(.backup, title: LedgerLocalization.text("导出 JSON 备份"), symbol: "square.and.arrow.up")
                    Divider().padding(.leading, 48)
                    Button {
                        passwordError = nil
                        passwordIntent = .encrypt
                    } label: {
                        SettingsRow(title: LedgerLocalization.text("导出加密备份"), symbol: "lock.shield")
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(store.loadError != nil || isWorking)
                    Divider().padding(.leading, 48)
                    exportRow(.subscriptions, title: LedgerLocalization.text("导出订阅列表（CSV）"), symbol: "tablecells")
                    Divider().padding(.leading, 48)
                    exportRow(.payments, title: LedgerLocalization.text("导出支付记录（CSV）"), symbol: "list.bullet.rectangle")
                }
                Divider().padding(.leading, 48)
                Group {
                    exportRow(.calendar, title: LedgerLocalization.text("导出未来 90 天日历（ICS）"), symbol: "calendar")
                    Divider().padding(.leading, 48)
                    exportRow(.forecast, title: LedgerLocalization.text("导出未来 90 天预测（CSV）"), symbol: "tablecells")
                }
                Divider().padding(.leading, 48)
                Button { showImporter = true } label: {
                    SettingsRow(title: readingBackup ? LedgerLocalization.text("正在读取备份…") : LedgerLocalization.text("从文件导入备份"), symbol: "square.and.arrow.down")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(isWorking)
                if let recovery = store.importRecovery, let current = store.readableSnapshot {
                    Divider().padding(.leading, 48)
                    Button { alert = .undoImport(recovery, current: current) } label: {
                        SettingsRow(title: LedgerLocalization.text("撤销最近一次恢复"), symbol: "arrow.uturn.backward")
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isWorking)
                }
                Divider().padding(.leading, 48)
                Button { export(.diagnostics) } label: {
                    SettingsRow(
                        title: preparingExport == .diagnostics ? LedgerLocalization.text("正在准备诊断摘要…") : LedgerLocalization.text("导出诊断摘要"),
                        detail: LedgerLocalization.text("包含应用版本、账本数量与读取状态"), symbol: "doc.text"
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(isWorking)
            }
            settingsFootnote(LedgerLocalization.text("可将完整备份保存到其他位置。加密备份恢复时需输入导出时设置的密码。"))
            if store.importRecovery != nil {
                settingsFootnote(LedgerLocalization.text("可以恢复替换前的账本。保存后续修改后，撤销选项将失效。"))
            }
        }
    }

    private func exportRow(_ kind: LedgerExport, title: String, symbol: String) -> some View {
        Button { export(kind) } label: {
            SettingsRow(title: preparingExport == kind ? LedgerLocalization.text("正在准备文件…") : title, symbol: symbol)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(store.loadError != nil || isWorking)
    }

    private func refreshCheckpoints() {
        let storage = store.backupStorage
        let loadID = UUID()
        checkpointLoadID = loadID
        loadingCheckpoints = true
        checkpointListIssue = nil
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try storage.checkpoints() }
            DispatchQueue.main.async {
                guard checkpointLoadID == loadID else { return }
                loadingCheckpoints = false
                switch result {
                case .success(let entries): checkpoints = entries
                case .failure(let error): checkpointListIssue = error.localizedDescription
                }
            }
        }
    }

    private func checkIntegrity() {
        integrity = nil
        runBackupWork(.checkIntegrity, title: LedgerLocalization.text("无法检查账本")) { storage in
            try storage.integrityReport(at: Date())
        } success: { report in
            integrity = report
            lastIntegrityCheck = report.checkedAt.timeIntervalSince1970
        }
    }

    private func createCheckpoint() {
        let keeping = retention
        runBackupWork(.create, title: LedgerLocalization.text("无法生成备份")) { storage in
            _ = try storage.createCheckpoint(retaining: keeping, at: Date())
            return try storage.checkpoints()
        } success: { entries in
            checkpoints = entries
            checkpointListIssue = nil
        }
    }

    private func openCheckpoint(_ entry: LedgerCheckpoint) {
        runBackupWork(.open, title: LedgerLocalization.text("无法读取历史版本")) { storage in
            try storage.checkpointSnapshot(entry)
        } success: { snapshot in
            backupPreview = BackupPreview(incoming: snapshot, current: store.readableSnapshot, source: dateAndTime(entry.createdAt))
        }
    }

    private func applyRetention(_ next: LedgerCheckpointRetention) {
        runBackupWork(.retention, title: LedgerLocalization.text("无法更新保留设置")) { storage in
            try storage.pruneCheckpoints(retaining: next)
            return try storage.checkpoints()
        } success: { entries in
            retentionCount = next.rawValue
            checkpoints = entries
            checkpointListIssue = nil
        }
    }

    private func runBackupWork<T>(
        _ work: BackupWork, title: String,
        action: @escaping @Sendable (LedgerStorage) throws -> T, success: @escaping (T) -> Void
    ) {
        guard !isWorking, !loadingCheckpoints else { return }
        let storage = store.backupStorage
        checkpointWork = work
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try action(storage) }
            DispatchQueue.main.async {
                checkpointWork = nil
                switch result {
                case .success(let value): success(value)
                case .failure(let error): alert = .error(title, error.localizedDescription)
                }
            }
        }
    }

    private func checkpointLabel(_ kind: LedgerCheckpointKind) -> String {
        switch kind {
        case .daily: return LedgerLocalization.text("自动备份")
        case .manual: return LedgerLocalization.text("手动备份")
        case .update: return LedgerLocalization.text("更新前备份")
        }
    }

    private func dateAndTime(_ date: Date) -> String {
        LedgerLocalization.date(date, dateStyle: .medium, timeStyle: .short)
    }

    private func isRecentDeletion(_ item: LedgerDeletedSubscription) -> Bool {
        let calendar = LedgerCalendar.current
        guard let date = item.date(in: calendar),
              let expiry = calendar.date(byAdding: .day, value: 30, to: date) else { return false }
        return calendar.startOfDay(for: Date()) < expiry
    }

    private func export(_ kind: LedgerExport, password: String? = nil) {
        guard !isWorking else { return }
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
                case .encryptedBackup:
                    guard let password = password else { throw CocoaError(.fileWriteUnknown) }
                    return try LedgerBackupEncryption.encode(snapshot, password: password)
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
                    passwordIntent = nil
                    exportDocument = LedgerDocument(data: data, type: kind.contentType,
                                                    filename: LedgerLocalization.text(kind.filenameKey))
                    showExporter = true
                case .failure(let error):
                    if kind == .encryptedBackup { passwordError = error.localizedDescription }
                    else { alert = .error(LedgerLocalization.text("导出失败"), error.localizedDescription) }
                }
            }
        }
    }

    private func importBackup(_ selection: Result<URL, Error>) {
        guard !isWorking else { return }
        switch selection {
        case .failure(let error):
            alert = .error(LedgerLocalization.text("无法选择备份"), error.localizedDescription)
        case .success(let url):
            readingBackup = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try Self.readBackup(at: url) }
                DispatchQueue.main.async {
                    readingBackup = false
                    switch result {
                    case .success(.plain(let snapshot)):
                        backupPreview = BackupPreview(incoming: snapshot, current: store.readableSnapshot)
                    case .success(.encrypted(let backup)):
                        passwordError = nil
                        passwordIntent = .decrypt(backup)
                    case .failure(let error): alert = .error(LedgerLocalization.text("无法导入备份"), error.localizedDescription)
                    }
                }
            }
        }
    }

    private func submitPassword(_ password: String, for intent: BackupPasswordIntent) {
        guard !isWorking else { return }
        passwordError = nil
        switch intent {
        case .encrypt:
            export(.encryptedBackup, password: password)
        case .decrypt(let backup):
            readingBackup = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try backup.decrypt(password: password) }
                DispatchQueue.main.async {
                    readingBackup = false
                    switch result {
                    case .success(let snapshot):
                        passwordIntent = nil
                        backupPreview = BackupPreview(incoming: snapshot, current: store.readableSnapshot, source: LedgerLocalization.text("已解密的文件"))
                    case .failure(let error): passwordError = error.localizedDescription
                    }
                }
            }
        }
    }

    nonisolated private static func readBackup(at url: URL) throws -> LedgerBackupInput {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<LedgerBackupInput, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result { try LedgerBackupEncryption.read(from: file) }
        }
        if let result = result { return try result.get() }
        if let error = coordinationError { throw error }
        throw CocoaError(.fileReadUnknown)
    }

    private func makeAlert(_ item: SettingsAlert) -> Alert {
        switch item {
        case .error(let title, let message):
            return Alert(title: Text(title), message: Text(message), dismissButton: .default(Text("知道了")))
        case .restoreFile(let preview):
            return Alert(
                title: Text(LedgerLocalization.text("替换账本")),
                message: Text(featureText("This replaces your ledger and pauses iCloud sync. Keep the original backup file until you verify the result.",
                                          "本机账本将被替换，iCloud 自动同步将关闭。请先保留原始备份文件，核对无误后再处理。")),
                primaryButton: .destructive(Text("替换账本")) {
                    do {
                        try store.replaceWithBackup(preview.incoming, replacing: preview.current)
                        cloud.pauseForRestore()
                        backupPreview = nil
                        integrity = nil
                        refreshCheckpoints()
                    } catch {
                        let message = error.localizedDescription
                        DispatchQueue.main.async { alert = .error(LedgerLocalization.text("无法读取备份。请选择由订阅账本导出的 JSON 文件。"), message) }
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        case .undoImport(let recovery, let current):
            return Alert(
                title: Text("撤销最近一次恢复？"),
                message: Text(LedgerLocalization.format("当前账本有 %@。\n将恢复替换前的 %@。", counts(current), counts(recovery.snapshot))
                              + (cloud.enabled ? "\n" + featureText("Automatic iCloud sync will turn off.", "iCloud 自动同步将关闭。") : "")),
                primaryButton: .destructive(Text("恢复替换前的账本")) {
                    do {
                        try store.undoImport(recovery.id, replacing: current)
                        cloud.pauseForRestore()
                    }
                    catch {
                        let message = error.localizedDescription
                        DispatchQueue.main.async { alert = .error(LedgerLocalization.text("无法撤销恢复"), message) }
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        case .restoreDeleted(let id, let name):
            return Alert(
                title: Text(LedgerLocalization.format("恢复「%@」？", name)),
                message: Text("订阅将回到账本，并按自己的设置参与扣费预测和提醒。"),
                primaryButton: .default(Text("恢复订阅")) { manageDeletion(id, purge: false) },
                secondaryButton: .cancel(Text("取消"))
            )
        case .purgeDeleted(let id, let name):
            return Alert(
                title: Text(LedgerLocalization.format("永久清除「%@」？", name)),
                message: Text("这将从最近删除中移除此订阅。支付历史单独保存。"),
                primaryButton: .destructive(Text("永久清除")) { manageDeletion(id, purge: true) },
                secondaryButton: .cancel(Text("取消"))
            )
        case .changeRetention(let count):
            return Alert(
                title: Text(LedgerLocalization.format("仅保留最近 %lld 份备份？", count.rawValue)),
                message: Text("更早的本机备份将被清除。"),
                primaryButton: .destructive(Text("更改并清理")) { applyRetention(count) },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func manageDeletion(_ id: UUID, purge: Bool) {
        do {
            if purge { try store.purgeDeletedSubscription(id) }
            else { try store.restoreDeletedSubscription(id) }
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async { alert = .error(LedgerLocalization.text("无法更新最近删除"), message) }
        }
    }

    private func counts(_ snapshot: LedgerSnapshot) -> String {
        LedgerLocalization.format("%lld 项订阅、%lld 笔支付、%lld 条账单状态、%lld 条生命周期记录和 %lld 项预算", snapshot.subscriptions.count, snapshot.payments.count, snapshot.billingReviews.count, snapshot.lifecycleEvents.count, snapshot.budgets.count)
    }

}

private struct BackupPreview {
    let incoming: LedgerSnapshot
    let current: LedgerSnapshot?
    var source: String = LedgerLocalization.text("导入的文件")
}

private struct BackupPreviewView: View {
    @State private var canRestore = true
    let preview: BackupPreview
    let onCancel: () -> Void
    let replace: () -> Void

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
                Section(header: Text("将恢复的备份"), footer: Text("确认后会替换本机账本。")) {
                    Text(preview.source).font(.subheadline).foregroundColor(.secondary)
                    details(preview.incoming)
                }
                if let current = preview.current {
                    LedgerChangeSummary(current: current, incoming: preview.incoming)
                }
                RestoreRehearsalView(incoming: preview.incoming, current: preview.current, canRestore: $canRestore)
            }
            .navigationTitle("恢复预览")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("替换账本", action: replace).foregroundColor(.red).disabled(!canRestore)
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
            Text(LedgerLocalization.format("%lld 项订阅 · %lld 项预算", snapshot.subscriptions.count, snapshot.budgets.count))
            Text(LedgerLocalization.format("%lld 笔支付记录", snapshot.payments.count))
            Text(LedgerLocalization.format("%lld 条账单状态 · %lld 条生命周期记录", snapshot.billingReviews.count, snapshot.lifecycleEvents.count))
            Text(currencies.isEmpty ? LedgerLocalization.text("暂无币种") : LedgerLocalization.format("币种 %@", currencies.joined(separator: "、")))
            Text(statuses.joined(separator: " · "))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

}

private struct BackupDelta: Identifiable {
    let label: String
    let added: Int
    let updated: Int
    let removed: Int
    var id: String { label }

    static func comparing(current: LedgerSnapshot, incoming: LedgerSnapshot) -> [Self] {
        [
            difference("订阅", current: keyed(current.subscriptions), incoming: keyed(incoming.subscriptions)),
            difference("支付与退款", current: keyed(current.payments), incoming: keyed(incoming.payments)),
            difference("账单核对", current: keyed(current.billingReviews), incoming: keyed(incoming.billingReviews)),
            difference("生命周期记录", current: keyed(current.lifecycleEvents), incoming: keyed(incoming.lifecycleEvents)),
            difference("预算", current: current.budgets, incoming: incoming.budgets),
            difference("最近删除", current: keyed(current.recentlyDeleted), incoming: keyed(incoming.recentlyDeleted)),
            difference("待办设置", current: current.actionCenter.map { ["settings": $0] } ?? [:],
                       incoming: incoming.actionCenter.map { ["settings": $0] } ?? [:])
        ]
    }

    private static func keyed<Value: Identifiable>(_ values: [Value]) -> [Value.ID: Value] {
        Dictionary(values.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func difference<Key: Hashable, Value: Equatable>(
        _ label: String, current: [Key: Value], incoming: [Key: Value]
    ) -> Self {
        Self(
            label: label,
            added: incoming.keys.filter { current[$0] == nil }.count,
            updated: incoming.filter { key, value in current[key].map { $0 != value } ?? false }.count,
            removed: current.keys.filter { incoming[$0] == nil }.count
        )
    }
}

private enum BackupWork { case create, open, checkIntegrity, retention }

private enum BackupPasswordIntent {
    case encrypt
    case decrypt(LedgerEncryptedBackup)

    var isExport: Bool {
        if case .encrypt = self { return true }
        return false
    }
}

private struct BackupPasswordView: View {
    let intent: BackupPasswordIntent
    let waiting: Bool
    let issue: String?
    let cancel: () -> Void
    let submit: (String) -> Void

    @State private var password = ""
    @State private var confirmation = ""

    private var matches: Bool { password.utf8.elementsEqual(confirmation.utf8) }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(footer: Text(intent.isExport
                    ? LedgerLocalization.text("请妥善保管这个独立密码。恢复此文件时需要用到它。")
                    : LedgerLocalization.text("输入导出此文件时设置的密码。"))) {
                    SecureField(intent.isExport ? LedgerLocalization.text("设置备份密码") : LedgerLocalization.text("备份密码"), text: $password)
                    if intent.isExport {
                        SecureField("再次输入密码", text: $confirmation)
                        if !confirmation.isEmpty && !matches {
                            Text("两次输入的密码不同。")
                                .font(.footnote)
                                .foregroundColor(LedgerPalette.warning)
                        }
                    }
                }
                .disabled(waiting)
                if let issue = issue {
                    Section { Text(issue).foregroundColor(LedgerPalette.warning) }
                }
                if waiting {
                    Section { ProgressView(intent.isExport ? LedgerLocalization.text("正在加密…") : LedgerLocalization.text("正在解密…")) }
                }
            }
            .navigationTitle(intent.isExport ? LedgerLocalization.text("加密备份") : LedgerLocalization.text("解密备份"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).disabled(waiting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(intent.isExport ? LedgerLocalization.text("导出") : LedgerLocalization.text("解密")) {
                        submit(password)
                        password = ""
                        confirmation = ""
                    }
                    .disabled(waiting || password.isEmpty || (intent.isExport && !matches))
                }
            }
        }
    }
}

private enum SettingsAlert: Identifiable {
    case error(String, String)
    case restoreFile(BackupPreview)
    case undoImport(LedgerImportRecovery, current: LedgerSnapshot)
    case restoreDeleted(UUID, String)
    case purgeDeleted(UUID, String)
    case changeRetention(LedgerCheckpointRetention)

    var id: String {
        switch self {
        case .error(let title, let message): return "\(title)-\(message)"
        case .restoreFile: return "restoreFile"
        case .undoImport(let recovery, _): return recovery.id.uuidString
        case .restoreDeleted(let id, _): return "restore-\(id.uuidString)"
        case .purgeDeleted(let id, _): return "purge-\(id.uuidString)"
        case .changeRetention(let count): return "retention-\(count.rawValue)"
        }
    }
}

private enum LedgerExport {
    case backup, encryptedBackup, subscriptions, payments, calendar, forecast, damagedOriginal, diagnostics

    var contentType: UTType {
        switch self {
        case .backup, .damagedOriginal, .diagnostics: return .json
        case .encryptedBackup: return .encryptedLedgerBackup ?? .json
        case .subscriptions, .payments, .forecast: return .commaSeparatedText
        case .calendar: return .calendarEvent
        }
    }

    var filenameKey: String {
        switch self {
        case .backup: return "订阅账本-备份"
        case .encryptedBackup: return "订阅账本-加密备份"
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
        + (UTType.encryptedLedgerBackup.map { [$0] } ?? [])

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
        filename = configuration.file.preferredFilename ?? LedgerLocalization.text("订阅账本")
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private extension UTType {
    static let encryptedLedgerBackup = UTType(filenameExtension: "subledger", conformingTo: .json)
}

struct RestoreRehearsalView: View {
    let incoming: LedgerSnapshot
    let current: LedgerSnapshot?
    @Binding var canRestore: Bool
    @State private var running = false
    @State private var result: String?

    var body: some View {
        Section(footer: Text(featureText("Checks a temporary copy by loading the ledger, restoring the backup and undoing the restore. Your ledger stays unchanged.",
                                         "在临时副本上检查读写、恢复备份和撤销恢复。本机账本不会变更。"))) {
            Button(action: rehearse) {
                HStack {
                    Label(featureText("Test restore", "恢复演练"), systemImage: "checkmark.shield")
                    if running { Spacer(); ProgressView() }
                }
            }
            .disabled(running)
            if let result = result {
                Text(result).font(.subheadline).foregroundColor(canRestore ? LedgerPalette.muted : LedgerPalette.warning)
            }
        }
    }

    private func rehearse() {
        guard !running else { return }
        let candidate = incoming
        let original = current
        running = true
        canRestore = false
        result = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let success = (try? LedgerRecoveryDrill.run(incoming: candidate, current: original)) != nil
            DispatchQueue.main.async {
                running = false
                canRestore = success
                result = success
                    ? featureText("Restore and undo verified.", "恢复与撤销验证通过。")
                    : featureText("Test failed. Check available storage or try another backup.", "演练失败。请检查可用储存空间，或选择其他备份。")
            }
        }
    }
}

struct LedgerChangeSummary: View {
    let current: LedgerSnapshot
    let incoming: LedgerSnapshot

    private var details: [String] {
        var rows: [String] = []
        let currentCards = Dictionary(uniqueKeysWithValues: current.subscriptions.map { ($0.id, $0) })
        let newCards = Dictionary(uniqueKeysWithValues: incoming.subscriptions.map { ($0.id, $0) })
        func describe(_ item: Subscription) -> String {
            item.name + " · " + LedgerFormatting.amount(item.amount, currencyCode: item.currencyCode) + " · " + item.cycle.title
        }
        for item in incoming.subscriptions {
            if let old = currentCards[item.id] {
                if old != item {
                    let prior = describe(old), next = describe(item)
                    rows.append("↻ " + (prior == next ? item.name : prior + " → " + next))
                }
            } else {
                rows.append("+ " + describe(item))
            }
        }
        for item in current.subscriptions where newCards[item.id] == nil {
            rows.append("− " + describe(item))
        }
        let previous = Set(currentCards.keys).intersection(newCards.keys)
        if current.subscriptions.map(\.id).filter(previous.contains) != incoming.subscriptions.map(\.id).filter(previous.contains) {
            rows.append(featureText("Card order will change.", "卡片顺序将变更。"))
        }
        return rows
    }

    var body: some View {
        let names = details
        return Section(header: Text("恢复变更")) {
            ForEach(BackupDelta.comparing(current: current, incoming: incoming)) { delta in
                VStack(alignment: .leading, spacing: 4) {
                    Text(LedgerLocalization.text(delta.label)).font(.body.weight(.medium))
                    Text(LedgerLocalization.format("新增 %lld · 覆盖 %lld · 删除 %lld", delta.added, delta.updated, delta.removed))
                        .font(.subheadline)
                        .foregroundColor(delta.removed == 0 ? LedgerPalette.muted : LedgerPalette.warning)
                }
                .accessibilityElement(children: .combine)
            }
            if !names.isEmpty {
                DisclosureGroup(featureText("Changed subscriptions", "变更的订阅")) {
                    ForEach(names.indices, id: \.self) { index in
                        Text(names[index]).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
