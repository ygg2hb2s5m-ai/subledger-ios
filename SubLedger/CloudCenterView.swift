import CloudKit
import Combine
import CryptoKit
import Network
import SwiftUI
import UIKit

private enum CloudProblem: Error {
    case account, identity, damaged, changed, missing, unavailable
}

/// Two independent records in the user's private database. A normal sync
/// never touches the explicit recovery point. Only encrypted system transport
/// and CloudKit storage protection apply; this is not a password export.
private struct LedgerCloudRemote {
    enum Slot: String {
        case head = "billing-ledger-v1"
        case recovery = "billing-recovery-v1"

        var id: CKRecord.ID { CKRecord.ID(recordName: rawValue) }
    }

    struct Copy {
        let record: CKRecord
        let ledger: LedgerSnapshot
    }

    let container: CKContainer
    let owner: String

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func connect() async throws -> Self {
        #if targetEnvironment(simulator)
        // An unsigned simulator has no CloudKit identity or entitlements.
        guard FileManager.default.ubiquityIdentityToken != nil else { throw CloudProblem.unavailable }
        #endif
        guard let identifier = Bundle.main.bundleIdentifier else { throw CloudProblem.unavailable }
        let container = CKContainer(identifier: "iCloud." + identifier)
        let id = try await account(in: container)
        return Self(container: container, owner: id)
    }

    private static func account(in container: CKContainer) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            container.fetchUserRecordID { record, error in
                if let record = record {
                    continuation.resume(returning: digest(Data(record.recordName.utf8)))
                } else {
                    continuation.resume(throwing: error ?? CloudProblem.account)
                }
            }
        }
    }

    func verifyAccount() async throws {
        try Task.checkCancellation()
        guard try await Self.account(in: container) == owner else { throw CloudProblem.identity }
        try Task.checkCancellation()
    }

    /// A foreground check normally reads only the record change tag. The
    /// ledger asset can include photos and must not be polled on every tick.
    func metadata(_ slot: Slot) async throws -> CKRecord? {
        try await withCheckedThrowingContinuation { continuation in
            let id = slot.id
            let operation = CKFetchRecordsOperation(recordIDs: [id])
            operation.desiredKeys = ["sha256"]
            operation.fetchRecordsCompletionBlock = { records, error in
                if let record = records?[id] {
                    continuation.resume(returning: record)
                    return
                }
                let detail = (error as? CKError)?.partialErrorsByItemID?[id] ?? error
                if (detail as? CKError)?.code == .unknownItem {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(throwing: detail ?? CloudProblem.missing)
                }
            }
            container.privateCloudDatabase.add(operation)
        }
    }

    func read(_ slot: Slot) async throws -> Copy? {
        try await withCheckedThrowingContinuation { continuation in
            container.privateCloudDatabase.fetch(withRecordID: slot.id) { record, error in
                if let error = error {
                    if (error as? CKError)?.code == .unknownItem { continuation.resume(returning: nil) }
                    else { continuation.resume(throwing: error) }
                    return
                }
                do {
                    guard let record = record, record.recordType == "OrbidueLedger",
                          let asset = record["payload"] as? CKAsset, let url = asset.fileURL,
                          let checksum = record["sha256"] as? String else { throw CloudProblem.damaged }
                    let data = try LedgerStorage.readJSON(from: url, maximumSize: LedgerStorage.maximumBackupSize)
                    guard Self.digest(data) == checksum else { throw CloudProblem.damaged }
                    let ledger = try LedgerStorage.decodeBackup(data)
                    continuation.resume(returning: Copy(record: record, ledger: ledger))
                } catch {
                    continuation.resume(throwing: CloudProblem.damaged)
                }
            }
        }
    }

    func write(_ ledger: LedgerSnapshot, slot: Slot, replacing prior: CKRecord?) async throws -> CKRecord {
        let data = try LedgerStorage.encodeBackup(ledger)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try await verifyAccount()
        let record = prior ?? CKRecord(recordType: "OrbidueLedger", recordID: slot.id)
        guard record.recordID == slot.id else { throw CloudProblem.changed }
        record["sha256"] = Self.digest(data) as NSString
        record["payload"] = CKAsset(fileURL: url)
        let operation = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
        operation.savePolicy = .ifServerRecordUnchanged
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                operation.modifyRecordsCompletionBlock = { saved, _, error in
                    if let saved = saved?.first {
                        continuation.resume(returning: saved)
                    } else {
                        let detail = (error as? CKError)?.partialErrorsByItemID?[slot.id] ?? error
                        continuation.resume(throwing: detail ?? CloudProblem.changed)
                    }
                }
                container.privateCloudDatabase.add(operation)
            }
        }, onCancel: { operation.cancel() })
    }
}

/// A hash-checked local merge base. Exclude it from device backups so that a
/// new device never treats a previous device's local state as acknowledged.
private enum CloudAnchor {
    private static func url() throws -> URL {
        let manager = FileManager.default
        var directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true)
            .appendingPathComponent("OrbidueCloud", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        return directory.appendingPathComponent("last-synced.json")
    }

    static func read(_ checksum: String?) async -> LedgerSnapshot? {
        guard let checksum = checksum, let file = try? url(),
              let data = try? LedgerStorage.readJSON(from: file, maximumSize: LedgerStorage.maximumBackupSize),
              LedgerCloudRemote.digest(data) == checksum else { return nil }
        return try? LedgerStorage.decodeBackup(data)
    }

    static func save(_ snapshot: LedgerSnapshot) async throws -> String {
        let data = try LedgerStorage.encodeBackup(snapshot)
        try Task.checkCancellation()
        try data.write(to: url(), options: [.atomic, .completeFileProtection])
        return LedgerCloudRemote.digest(data)
    }

    static func remove() {
        if let file = try? url() { try? FileManager.default.removeItem(at: file) }
    }
}

private struct CloudReview: Identifiable {
    enum Kind { case conflict, restore, restoreHead, archive }
    let id = UUID()
    let owner: String
    let kind: Kind
    let local: LedgerSnapshot?
    let remote: LedgerSnapshot?
    let tag: String?
    let date: Date?
    let combined: LedgerSnapshot?
}

private enum CloudChoice: String, Identifiable {
    case local, remote, combined, archive, restore
    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: return featureText("Use this iPhone’s ledger", "以这台 iPhone 的账本为准")
        case .remote: return featureText("Use the iCloud ledger", "以 iCloud 账本为准")
        case .combined: return featureText("Combine independent edits", "合并互不冲突的修改")
        case .archive: return featureText("Save recovery point", "保存恢复点")
        case .restore: return featureText("Restore to this iPhone", "恢复到这台 iPhone")
        }
    }

    var warning: String {
        switch self {
        case .local: return featureText("This replaces the synchronized ledger in iCloud. Other devices can receive this version.", "这会替换 iCloud 中的同步账本，其他设备也可能接收这个版本。")
        case .remote: return featureText("This replaces this iPhone’s ledger. You can undo the import before your next edit.", "这将替换本机账本。下次编辑前可以撤销本次导入。")
        case .combined: return featureText("Both copies will use the combined ledger. A deletion on one device also applies to the other.", "两边都将使用合并后的账本。一台设备上的删除操作也会在另一台生效。")
        case .archive: return featureText("This replaces the separate iCloud recovery point. Normal sync leaves it untouched.", "这会替换独立的 iCloud 恢复点。日常同步不会更改它。")
        case .restore: return featureText("This replaces this iPhone’s ledger and turns off automatic sync. The synchronized copy stays in iCloud.", "这会替换本机账本并关闭自动同步。iCloud 中的同步版本仍将保留。")
        }
    }
}

@MainActor final class LedgerCloudSync: ObservableObject {
    private enum Key {
        static let enabled = "orbidue.cloud.sync"
        static let owner = "orbidue.cloud.owner"
        static let lastSync = "orbidue.cloud.lastSync"
        static let anchor = "orbidue.cloud.anchor"
        static let tag = "orbidue.cloud.tag"
    }

    private enum Job {
        case sync
        case preview(CloudReview.Kind)
        case apply(CloudReview, CloudChoice)
    }

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: Key.enabled)
    @Published private(set) var working = false
    @Published private(set) var lastSync = UserDefaults.standard.object(forKey: Key.lastSync) as? Date
    @Published private(set) var identityChanged = false
    @Published private(set) var detail: String?
    @Published fileprivate var review: CloudReview?

    private weak var store: LedgerStore?
    private var observed: Set<AnyCancellable> = []
    private var network: NWPathMonitor?
    private var deferred: DispatchWorkItem?
    private var running: Task<Void, Never>?
    private var runID = UUID()
    private var retry = false
    private var applyingImport = false
    fileprivate var reviewingCloud = false
    private let defaults = UserDefaults.standard

    var summary: String {
        if working { return featureText("Checking iCloud…", "正在检查 iCloud…") }
        if review?.kind == .conflict { return featureText("Choose which ledger to keep", "请核对两个账本") }
        if let detail = detail { return detail }
        if !enabled { return featureText("Automatic sync is off", "自动同步已关闭") }
        if let date = lastSync {
            return featureText("Last sync", "上次同步") + " · " + LedgerLocalization.date(date, timeStyle: .short)
        }
        return featureText("Waiting for first sync", "等待首次同步")
    }

    func activate(store: LedgerStore) {
        if self.store !== store {
            self.store = store
            observed.removeAll()
            store.$snapshot.dropFirst().sink { [weak self] _ in
                guard let self = self, !self.applyingImport else { return }
                self.review = nil
                self.schedule(delay: 2)
            }.store(in: &observed)
            NotificationCenter.default.publisher(for: .CKAccountChanged)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self = self, self.enabled || self.working || self.review != nil else { return }
                    self.pauseForRestore()
                    self.detail = featureText("iCloud account changed. Reconnect to sync.", "iCloud 账户发生变化。请重新连接以同步。")
                }
                .store(in: &observed)
            Timer.publish(every: 300, on: .main, in: .common).autoconnect()
                .sink { [weak self] _ in self?.schedule(delay: 0) }
                .store(in: &observed)
        }
        if enabled {
            monitorNetwork()
            schedule(delay: 0.5)
        }
    }

    private func monitorNetwork() {
        if network != nil { return }
        let network = NWPathMonitor()
        self.network = network
        network.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied {
                DispatchQueue.main.async { self?.schedule(delay: 1) }
            }
        }
        network.start(queue: DispatchQueue(label: "Orbidue.CloudNetwork"))
    }

    private func schedule(delay: TimeInterval) {
        guard enabled, review == nil else { return }
        deferred?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self = self, self.enabled, self.review == nil,
                  UIApplication.shared.applicationState == .active else { return }
            if self.working { self.retry = true; return }
            self.run(.sync)
        }
        deferred = job
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
    }

    func pauseForRestore() {
        deferred?.cancel()
        running?.cancel()
        running = nil
        runID = UUID()
        retry = false
        network?.cancel()
        network = nil
        review = nil
        working = false
        detail = nil
        enabled = false
        defaults.set(false, forKey: Key.enabled)
        // Re-enabling after a manual restore must compare both copies before
        // publishing. Never treat an old anchor as permission to overwrite.
        defaults.removeObject(forKey: Key.anchor)
        defaults.removeObject(forKey: Key.tag)
        CloudAnchor.remove()
    }

    fileprivate func enable() {
        guard !working else { return }
        enabled = true
        defaults.set(true, forKey: Key.enabled)
        monitorNetwork()
        syncNow()
    }

    fileprivate func allowNewAccount() {
        pauseForRestore()
        defaults.removeObject(forKey: Key.owner)
        defaults.removeObject(forKey: Key.lastSync)
        identityChanged = false
        lastSync = nil
    }

    fileprivate func syncNow() { run(.sync) }
    fileprivate func preview(_ kind: CloudReview.Kind) { run(.preview(kind)) }
    fileprivate func apply(_ choice: CloudChoice, to item: CloudReview) {
        guard review?.id == item.id else { return }
        run(.apply(item, choice))
    }

    private func run(_ job: Job) {
        guard !working, let store = store else { return }
        deferred?.cancel()
        let key = UUID()
        runID = key
        working = true
        detail = nil
        review = nil
        running = Task { [weak self] in
            guard let self = self else { return }
            do {
                let remote = try await LedgerCloudRemote.connect()
                try Task.checkCancellation()
                if let owner = self.defaults.string(forKey: Key.owner), owner != remote.owner {
                    throw CloudProblem.identity
                }
                self.defaults.set(remote.owner, forKey: Key.owner)
                self.identityChanged = false
                switch job {
                case .sync: try await self.synchronize(store, remote)
                case .preview(let kind): try await self.openPreview(kind, store, remote)
                case .apply(let item, let choice): try await self.confirm(item, choice, store, remote)
                }
            } catch {
                guard key == self.runID else { return }
                self.report(error)
            }
            guard key == self.runID else { return }
            self.working = false
            self.running = nil
            if self.retry { self.retry = false; self.schedule(delay: 2) }
        }
    }

    private func synchronize(_ store: LedgerStore, _ api: LedgerCloudRemote) async throws {
        guard enabled, let local = store.readableSnapshot else { throw CloudProblem.damaged }
        let base = await CloudAnchor.read(defaults.string(forKey: Key.anchor))
        try Task.checkCancellation()
        if let tag = defaults.string(forKey: Key.tag), local == base,
           try await api.metadata(.head)?.recordChangeTag == tag {
            try Task.checkCancellation()
            if store.readableSnapshot == local { recordSync() }
            return
        }
        let copy = try await api.read(.head)
        try await api.verifyAccount()
        try verifyLocal(store, local)
        let plan = LedgerCloudPlan.decide(local: local, remote: copy?.ledger, ancestor: base,
                                          previouslySynced: lastSync != nil)
        switch plan {
        case .idle:
            detail = featureText("Waiting for the first subscription", "等待添加第一项订阅")
        case .aligned:
            try await remember(local, tag: copy?.record.recordChangeTag)
        case .upload:
            let saved = try await api.write(local, slot: .head, replacing: copy?.record)
            try await remember(local, tag: saved.recordChangeTag)
        case .download, .review:
            // Never invalidate an editor presented by another sheet. A
            // remote-only update can be retried after closing it.
            if plan == .download, let download = copy {
                if (hasOpenSheet && !reviewingCloud) || UIApplication.shared.applicationState != .active {
                    detail = featureText("Close the editor to finish syncing.", "请关闭编辑器以继续同步。")
                    schedule(delay: 15)
                    return
                }
                try install(download.ledger, replacing: local, in: store)
                try await remember(download.ledger, tag: download.record.recordChangeTag)
                return
            }
            let combined = await Task.detached(priority: .utility) {
                copy.flatMap { LedgerCloudPlan.combining(local: local, remote: $0.ledger, ancestor: base) }
            }.value
            try verifyLocal(store, local)
            review = CloudReview(owner: api.owner, kind: .conflict, local: local, remote: copy?.ledger,
                                 tag: copy?.record.recordChangeTag, date: copy?.record.modificationDate, combined: combined)
        }
    }

    private var hasOpenSheet: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    private func remember(_ snapshot: LedgerSnapshot, tag: String?) async throws {
        let hash = try await CloudAnchor.save(snapshot)
        try Task.checkCancellation()
        defaults.set(hash, forKey: Key.anchor)
        defaults.set(tag, forKey: Key.tag)
        recordSync()
    }

    private func recordSync() {
        let date = Date()
        defaults.set(date, forKey: Key.lastSync)
        lastSync = date
    }

    private func verifyLocal(_ store: LedgerStore, _ expected: LedgerSnapshot?) throws {
        try Task.checkCancellation()
        guard store.readableSnapshot == expected else { throw CloudProblem.changed }
    }

    private func install(_ snapshot: LedgerSnapshot, replacing local: LedgerSnapshot?, in store: LedgerStore) throws {
        try verifyLocal(store, local)
        applyingImport = true
        defer { applyingImport = false }
        try store.replaceWithBackup(snapshot, replacing: local)
    }

    private func openPreview(_ kind: CloudReview.Kind, _ store: LedgerStore, _ api: LedgerCloudRemote) async throws {
        let slot: LedgerCloudRemote.Slot = kind == .restoreHead ? .head : .recovery
        let local = store.readableSnapshot
        let copy = try await api.read(slot)
        try await api.verifyAccount()
        try verifyLocal(store, local)
        if kind == .archive && local == nil { throw CloudProblem.damaged }
        if copy == nil && kind != .archive { throw CloudProblem.missing }
        review = CloudReview(owner: api.owner, kind: kind, local: local, remote: copy?.ledger,
                             tag: copy?.record.recordChangeTag, date: copy?.record.modificationDate, combined: nil)
    }

    private func confirm(_ item: CloudReview, _ choice: CloudChoice, _ store: LedgerStore, _ api: LedgerCloudRemote) async throws {
        guard api.owner == item.owner else { throw CloudProblem.identity }
        let slot: LedgerCloudRemote.Slot = item.kind == .archive || item.kind == .restore ? .recovery : .head
        let current = try await api.read(slot)
        guard current?.record.recordChangeTag == item.tag, current?.ledger == item.remote else { throw CloudProblem.changed }
        try await api.verifyAccount()
        try verifyLocal(store, item.local)
        switch choice {
        case .archive:
            guard let local = item.local, item.kind == .archive else { throw CloudProblem.damaged }
            _ = try await api.write(local, slot: .recovery, replacing: current?.record)
            try Task.checkCancellation()
            detail = featureText("Recovery point saved to iCloud", "恢复点已保存到 iCloud")
        case .restore:
            guard let cloud = current?.ledger, item.kind == .restore || item.kind == .restoreHead else {
                throw CloudProblem.missing
            }
            try install(cloud, replacing: item.local, in: store)
            pauseForRestore()
            detail = featureText("Restored. Automatic sync is off.", "恢复完成，自动同步已关闭。")
        case .remote:
            guard let cloud = current?.ledger, item.kind == .conflict else { throw CloudProblem.missing }
            try install(cloud, replacing: item.local, in: store)
            try await remember(cloud, tag: item.tag)
        case .local, .combined:
            guard let chosen = choice == .local ? item.local : item.combined,
                  item.kind == .conflict else { throw CloudProblem.changed }
            let saved = try await api.write(chosen, slot: .head, replacing: current?.record)
            if choice == .combined { try install(chosen, replacing: item.local, in: store) }
            try await remember(chosen, tag: saved.recordChangeTag)
        }
    }

    private func report(_ error: Error) {
        if (error as? CloudProblem) == .identity {
            pauseForRestore()
            identityChanged = true
            detail = featureText("This iCloud account is different. No data was transferred.", "iCloud 账户已更换，未传输账本。")
            return
        }
        if let problem = error as? CloudProblem {
            switch problem {
            case .unavailable, .account:
                detail = featureText("Use an iPhone signed into iCloud with CloudKit enabled.", "请在已登录 iCloud 且启用了 CloudKit 的 iPhone 上使用。")
            case .changed:
                detail = featureText("A ledger changed. Check both versions again.", "账本已变更，请重新核对两个版本。")
            case .damaged:
                detail = featureText("A ledger failed validation. No copy was replaced.", "账本未通过校验，未替换任何版本。")
            case .missing:
                detail = featureText("No copy found in iCloud.", "iCloud 中没有相应副本。")
            case .identity: break
            }
        } else if let issue = error as? CKError {
            switch issue.code {
            case .serverRecordChanged, .unknownItem:
                detail = featureText("The iCloud copy changed. Check again.", "iCloud 副本有变更，请重新检查。")
            case .notAuthenticated:
                detail = featureText("Sign in to iCloud on this iPhone.", "请先在此 iPhone 上登录 iCloud。")
            case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited:
                detail = enabled
                    ? featureText("Edits stay on this iPhone. Sync retries when online.", "修改已留在本机，联网后将重试同步。")
                    : featureText("iCloud is unavailable. Try again when online.", "iCloud 暂不可用，请联网后重试。")
            case .quotaExceeded: detail = featureText("iCloud storage is full.", "iCloud 储存空间已满。")
            default: detail = issue.localizedDescription
            }
        } else {
            detail = error.localizedDescription
        }
    }
}

@MainActor struct CloudCenterView: View {
    @ObservedObject var store: LedgerStore
    @EnvironmentObject private var cloud: LedgerCloudSync
    @Environment(\.presentationMode) private var presentation
    @State private var prompt: CloudPrompt?
    @State private var canRestore = true

    private enum CloudPrompt: Identifiable {
        case link, confirm(CloudChoice, CloudReview)
        var id: String {
            switch self {
            case .link: return "link"
            case .confirm(let choice, let item): return choice.id + item.id.uuidString
            }
        }
    }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                if let item = cloud.review {
                    comparison(item)
                } else {
                    controlSection
                    recoverySection
                }
            }
            .navigationTitle(featureText("iCloud & recovery", "iCloud 与恢复"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LedgerLocalization.text("关闭")) { presentation.wrappedValue.dismiss() }
                }
            }
            .alert(item: $prompt, content: confirmation)
        }
        .onAppear {
            cloud.reviewingCloud = true
            cloud.activate(store: store)
        }
        .onChange(of: cloud.review?.id) { _ in canRestore = true }
        .onDisappear { cloud.reviewingCloud = false }
    }

    private var controlSection: some View {
        Section(header: Text(featureText("Private iCloud database", "私人 iCloud 数据库")),
                footer: Text(featureText("When enabled, your ledger, including notes, payments and cover photos, syncs through your iCloud account while the app is active. iCloud protects this data separately from password exports. Turning sync off leaves the iCloud copy in place.",
                                         "启用后，账本、备注、付款和封面照片会在应用位于前台时通过你的 iCloud 账户同步。iCloud 提供储存保护，不使用导出备份密码。关闭同步会保留 iCloud 中的副本。"))) {
            Toggle(featureText("Sync automatically", "自动同步"), isOn: Binding(
                get: { cloud.enabled },
                set: { value in
                    if value { cloud.enable() }
                    else { cloud.pauseForRestore() }
                }
            ))
            .disabled(cloud.working || cloud.identityChanged)
            HStack(spacing: 10) {
                if cloud.working { ProgressView() } else { Image(systemName: "icloud") }
                Text(cloud.summary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(LedgerPalette.muted)
            if cloud.identityChanged {
                Button(featureText("Use current iCloud account", "改用当前 iCloud 账户")) { prompt = .link }
            } else if cloud.enabled {
                Button(featureText("Sync now", "立即同步")) { cloud.syncNow() }
                    .disabled(cloud.working || store.readableSnapshot == nil)
            }
        }
    }

    private var recoverySection: some View {
        Section(header: Text(featureText("Independent recovery point", "独立恢复点")),
                footer: Text(featureText("Keep one separate point in iCloud. New edits and automatic sync cannot replace it. You can preview and test a restore before replacing anything.",
                                         "在 iCloud 中单独保留一个恢复点，日常编辑和自动同步不会替换它。恢复前可以先预览并演练。"))) {
            Button { cloud.preview(.archive) } label: {
                Label(featureText("Save a recovery point", "保存恢复点"), systemImage: "icloud.and.arrow.up")
            }
            .disabled(store.readableSnapshot == nil)
            Button { cloud.preview(.restore) } label: {
                Label(featureText("Review recovery point", "预览恢复点"), systemImage: "clock.arrow.circlepath")
            }
            Button { cloud.preview(.restoreHead) } label: {
                Label(featureText("Review synced ledger", "预览同步账本"), systemImage: "icloud.and.arrow.down")
            }
        }
        .disabled(cloud.working || cloud.identityChanged)
    }

    @ViewBuilder private func comparison(_ item: CloudReview) -> some View {
        let archiving = item.kind == .archive
        let conflicting = item.kind == .conflict
        Section(header: Text(conflicting ? featureText("Review both ledgers", "核对两个账本")
            : archiving ? featureText("Save a recovery point", "保存恢复点") : LedgerLocalization.text("恢复预览"))) {
            if let date = item.date {
                Text("iCloud · " + LedgerLocalization.date(date, timeStyle: .short))
                    .foregroundColor(.secondary)
            } else {
                Text(featureText("No copy in iCloud", "iCloud 中没有副本"))
            }
            if let local = item.local { summary(local, title: LedgerLocalization.text("本机账本")) }
            if let remote = item.remote { summary(remote, title: "iCloud") }
            if let combined = item.combined {
                summary(combined, title: featureText("Combined", "合并后"))
            }
        }
        if let local = item.local, let remote = item.remote {
            LedgerChangeSummary(current: archiving ? remote : local, incoming: archiving ? local : remote)
        }
        if !archiving, let incoming = item.remote {
            RestoreRehearsalView(incoming: incoming, current: item.local, canRestore: $canRestore).id(item.id)
        }
        Section {
            if conflicting {
                if item.combined != nil { choose(.combined, item) }
                if item.remote != nil { choose(.remote, item) }
                choose(.local, item)
            } else {
                choose(archiving ? .archive : .restore, item)
            }
            Button(LedgerLocalization.text("取消")) { cloud.review = nil }
        }
    }

    private func summary(_ ledger: LedgerSnapshot, title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(LedgerLocalization.format("%lld 项订阅 · %lld 项预算", ledger.subscriptions.count, ledger.budgets.count))
            Text(LedgerLocalization.format("%lld 笔支付记录", ledger.payments.count))
        }
        .accessibilityElement(children: .combine)
    }

    private func choose(_ choice: CloudChoice, _ item: CloudReview) -> some View {
        Button(choice.title) { prompt = .confirm(choice, item) }.disabled(!canRestore && choice != .local)
    }

    private func confirmation(_ prompt: CloudPrompt) -> Alert {
        switch prompt {
        case .link:
            return Alert(title: Text(featureText("Change iCloud account?", "更换 iCloud 账户？")),
                         message: Text(featureText("Automatic sync stays off. If you turn it on again, this iPhone’s ledger may be uploaded to the new account.",
                                                   "自动同步将保持关闭。重新开启时，本机账本可能会上传到新账户。")),
                         primaryButton: .default(Text(featureText("Change account", "更换账户"))) { cloud.allowNewAccount() },
                         secondaryButton: .cancel(Text("取消")))
        case .confirm(let choice, let item):
            return Alert(title: Text(choice.title), message: Text(choice.warning),
                         primaryButton: .destructive(Text(choice.title)) { cloud.apply(choice, to: item) },
                         secondaryButton: .cancel(Text("取消")))
        }
    }
}
