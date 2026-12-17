import Foundation

struct LedgerIssue: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { LedgerLocalization.text(message) }
}

enum LedgerValidation {
    // Older system currency catalogs omit some codes used by portable ledger backups.
    static let currencyCodes = Set(NSLocale.commonISOCurrencyCodes)
        .union(["SLE", "VES", "XCG", "ZWG", "ZWL"]).sorted()
    private static let acceptedCurrencies = Set(currencyCodes)
    private static let maximumAmount: Decimal = 999_999_999

    static func validate(_ subscription: Subscription) throws {
        guard validLabel(subscription.name) else {
            throw LedgerIssue("请填写订阅名称，最多 100 个字符。")
        }
        try validateAmount(subscription.amount, currencyCode: subscription.currencyCode)
        if let family = subscription.family, !family.isValid {
            throw LedgerIssue(featureText("Check the family members, shares and payments.", "请核对家庭成员、份额和付款金额。"))
        }
        if let changes = subscription.priceChanges, !changes.isEmpty {
            guard subscription.cycle != .once, changes.count <= LedgerPriceChange.limit else {
                throw LedgerIssue("调价记录无效，请检查日期和金额。")
            }
            // Reject ambiguous schedules on import instead of guessing which
            // of two quotes on the same civil day should win.
            var previous = (0, 0, 0)
            for change in changes {
                let date = change.effectiveOn
                let key = (date.year, date.month, date.day)
                guard date.isValid, key > previous else {
                    throw LedgerIssue("调价记录无效，请检查日期和金额。")
                }
                try validateAmount(change.amount, currencyCode: subscription.currencyCode)
                previous = key
            }
        }
        guard subscription.notes.count <= 2_000 else {
            throw LedgerIssue("备注最多可填写 2,000 个字符。")
        }
        if let planName = subscription.planName, !validLabel(planName) {
            throw LedgerIssue("请填写有效的套餐名称，最多 100 个字符。")
        }
        try validatePaymentMethod(subscription.paymentMethod)
        guard subscription.managementURL.isEmpty || parseManagementURL(subscription.managementURL) != nil else {
            throw LedgerIssue("请输入以 https:// 或 http:// 开头的有效管理网址。")
        }
        guard subscription.hasValidCustomSchedule else {
            throw LedgerIssue(featureText("Review the billing schedule and its dates.", "请检查扣费周期和日期。"))
        }
        guard ReminderStage.isValid(subscription), subscription.reminderDays.map({ (0...30).contains($0) }) ?? true else {
            throw LedgerIssue("请将提醒设为扣费当天或提前至多 30 天。")
        }
        guard subscription.hasValidDates else {
            throw LedgerIssue("请填写有效的开始日期、扣费日期和试用结束日期。")
        }
        guard subscription.hasConsistentLifecycleDates else {
            throw LedgerIssue("请核对服务开始、试用或暂停与恢复日期的顺序。")
        }
        guard subscription.appearance?.hasValidValues ?? true else {
            throw LedgerIssue("请检查卡片外观。图片应为不超过 160 KB、最长边不超过 1280 像素的 JPEG。")
        }
    }

    static func validate(_ payment: LedgerPayment) throws {
        guard validLabel(payment.subscriptionName) else {
            throw LedgerIssue("请填写有效的历史订阅名称，最多 100 个字符。")
        }
        guard payment.hasValidDate else {
            throw LedgerIssue("请填写有效的交易日期。")
        }
        try validateAmount(payment.amount, currencyCode: payment.currencyCode)
        guard payment.hasValidSettlement else {
            throw LedgerIssue(featureText("Check the settlement amount and currency.", "请检查结算金额和币种。"))
        }
        try validatePaymentMethod(payment.paymentMethod)
        if let sourceID = payment.refundOf {
            guard payment.kind == .refund, sourceID != payment.id else {
                throw LedgerIssue("找不到对应的原付款，请先处理关联退款。")
            }
            guard payment.amount > 0 else {
                throw LedgerIssue("退款金额必须大于零且不能超过可退余额。")
            }
        }
    }

    // Validate the final ledger, irrespective of row order. This also catches
    // edits to an original payment and deletion while a refund still refers to it.
    static func validatePayments(_ payments: [LedgerPayment]) throws {
        for payment in payments { try validate(payment) }
        let index = LedgerRefundIndex(payments: payments)
        guard !index.hasDuplicateIDs else { throw LedgerIssue("备份含有重复的支付记录。") }
        for refund in payments where refund.refundOf != nil {
            guard let paid = index.source(for: refund) else {
                throw LedgerIssue("找不到对应的原付款，请先处理关联退款。")
            }
            guard refund.subscriptionID == paid.subscriptionID, refund.currencyCode == paid.currencyCode,
                  refund.billingDay == paid.billingDay else {
                throw LedgerIssue("退款必须与原付款的订阅、币种和账单日期一致。")
            }
            let day = refund.transactionDay, original = paid.transactionDay
            guard (day.year, day.month, day.day) >= (original.year, original.month, original.day) else {
                throw LedgerIssue("退款日期不能早于原付款日期。")
            }
            guard refund.amount <= index.remaining(for: paid, excluding: refund.id) else {
                throw LedgerIssue("退款金额必须大于零且不能超过可退余额。")
            }
        }
    }

    static func validate(_ review: LedgerBillingReview) throws {
        try validateAmount(review.amount, currencyCode: review.currencyCode)
        guard review.hasValidDates else { throw LedgerIssue("账单重试与宽限日期不能早于预计扣费日。") }
        guard (review.note?.count ?? 0) <= 2_000 else { throw LedgerIssue("账单备注最多可填写 2,000 个字符。") }
    }

    static func validate(_ event: LedgerLifecycleEvent) throws {
        guard validLabel(event.subscriptionName), event.recordedAt.utf8.count <= 64, event.hasValidDates else {
            throw LedgerIssue("生命周期记录的服务名称或日期无效。")
        }
        guard [event.note, event.before, event.after].allSatisfy({ ($0?.count ?? 0) <= 2_000 }) else {
            throw LedgerIssue("生命周期记录文字最多可填写 2,000 个字符。")
        }
    }

    static func validatePaymentMethod(_ text: String?) throws {
        guard let text = text else { return }
        guard validLabel(text) else {
            throw LedgerIssue("请填写有效的支付方式名称，最多 100 个字符。")
        }

        var digits = 0
        for scalar in text.unicodeScalars {
            if CharacterSet.decimalDigits.contains(scalar) {
                digits += 1
                if digits >= 12 {
                    throw LedgerIssue("支付方式只填写名称或卡号后四位。")
                }
            } else if !CharacterSet.whitespacesAndNewlines.contains(scalar) && scalar.properties.generalCategory != .dashPunctuation {
                digits = 0
            }
        }
    }

    static func validateBudget(_ amount: Decimal, currencyCode: String) throws {
        try validateAmount(amount, currencyCode: currencyCode)
    }

    static func parseAmount(_ text: String) -> Decimal? {
        let locale = LedgerLocalization.locale
        if let amount = parseAmount(text, locale: locale) { return amount }
        let device = Locale.current
        return device.identifier == locale.identifier ? nil : parseAmount(text, locale: device)
    }

    static func parseAmount(_ text: String, locale: Locale) -> Decimal? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        let separator = formatter.decimalSeparator ?? "."
        let components = input.components(separatedBy: separator)
        guard !input.isEmpty, input.count <= 15, components.count <= 2,
              components.count != 2 || components[1].count <= 4,
              let ascii = asciiDigits(components), !ascii.allSatisfy(\.isEmpty),
              let parsed = Decimal(string: ascii.joined(separator: "."), locale: Locale(identifier: "en_US_POSIX")),
              parsed <= maximumAmount else { return nil }
        return parsed
    }

    static func parseManagementURL(_ text: String) -> URL? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.count <= 2_048,
              input.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let components = URLComponents(string: input),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        return components.url
    }

    private static func validLabel(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 100
    }

    private static func asciiDigits(_ components: [String]) -> [String]? {
        var result: [String] = []
        for component in components {
            var digits = ""
            for character in component {
                guard character.unicodeScalars.count == 1,
                      let scalar = character.unicodeScalars.first, CharacterSet.decimalDigits.contains(scalar),
                      let digit = character.wholeNumberValue else { return nil }
                digits.append(String(digit))
            }
            result.append(digits)
        }
        return result
    }

    private static func validateAmount(_ amount: Decimal, currencyCode: String) throws {
        guard !amount.isNaN, amount >= 0, amount <= maximumAmount else {
            throw LedgerIssue("请输入 0 至 999,999,999 之间的金额。")
        }
        var original = amount
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &original, 4, .plain)
        guard rounded == amount else {
            throw LedgerIssue("金额最多可填写四位小数。")
        }
        guard acceptedCurrencies.contains(currencyCode) else {
            throw LedgerIssue("请选择有效的币种。")
        }
    }
}

struct LedgerImportRecovery {
    let id: UUID
    let snapshot: LedgerSnapshot
}

struct LedgerDamagedOriginal {
    fileprivate let url: URL
    fileprivate let isCurrent: Bool
}

enum LedgerCheckpointRetention: Int, CaseIterable {
    case seven = 7
    case fifteen = 15
    case thirty = 30
    case ninety = 90
}

enum LedgerCheckpointKind: String {
    case daily, manual, update
}

struct LedgerCheckpoint: Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    let kind: LedgerCheckpointKind
    let byteCount: Int
}

struct LedgerIntegrityReport {
    let checkedAt: Date
    let ledgerByteCount: Int?
    let detachedPaymentCount: Int
    let detachedReviewCount: Int
    let detachedEventCount: Int
    let invalidPaymentLinkCount: Int
    let invalidEventLinkCount: Int
    let unreadableCheckpointCount: Int
}

struct LedgerDiagnostics: Encodable {
    let appVersion: String?
    let appBuild: String?
    let ledgerFormatVersion: Int?
    let storageState: String
    let subscriptionCount: Int?
    let budgetCount: Int?
    let importUndoAvailable: Bool
    let damagedOriginalAvailable: Bool

    init(appVersion: String?, appBuild: String?, snapshot: LedgerSnapshot?,
         importUndoAvailable: Bool, damagedOriginalAvailable: Bool) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        ledgerFormatVersion = snapshot?.version
        storageState = snapshot == nil ? "unreadable" : "ready"
        subscriptionCount = snapshot?.subscriptions.count
        budgetCount = snapshot?.budgets.count
        self.importUndoAvailable = importUndoAvailable
        self.damagedOriginalAvailable = damagedOriginalAvailable
    }
}

struct LedgerStorage {
    static let maximumBackupSize = 32 * 1_024 * 1_024
    private static let maximumStoredSize = maximumBackupSize + 128
    private static let checkpointLock = NSLock()
    private let fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
    }

    func load() throws -> LedgerSnapshot {
        try readLedger(at: destination()).snapshot
    }

    func loadWithRecovery() throws -> (snapshot: LedgerSnapshot, recovery: LedgerImportRecovery?) {
        let url = try destination()
        let ledger = try readLedger(at: url)
        let recovery = ledger.recoveryID.flatMap { id in
            try? recoverySnapshot(id, nextTo: url)
        }
        return (ledger.snapshot, recovery)
    }

    func damagedOriginal(currentIsUnreadable: Bool) -> LedgerDamagedOriginal? {
        guard let url = try? destination() else { return nil }
        if currentIsUnreadable && Self.isReadableOriginal(url) {
            return LedgerDamagedOriginal(url: url, isCurrent: true)
        }
        return Self.latestDamagedArchive(nextTo: url).map { LedgerDamagedOriginal(url: $0, isCurrent: false) }
    }

    static func readDamagedOriginal(_ original: LedgerDamagedOriginal) throws -> Data {
        guard isReadableOriginal(original.url) else { throw LedgerIssue("原始文件已无法读取。") }
        let data = try Data(contentsOf: original.url, options: .mappedIfSafe)
        if original.isCurrent, data.count <= maximumStoredSize, (try? decodeStoredLedger(data)) != nil {
            // Another window may have restored the ledger while this export was being prepared.
            guard let archive = latestDamagedArchive(nextTo: original.url) else {
                throw LedgerIssue("原始文件已不可用。")
            }
            return try Data(contentsOf: archive, options: .mappedIfSafe)
        }
        return data
    }

    func save(_ snapshot: LedgerSnapshot, replacing expected: LedgerSnapshot? = nil, discardingRecovery id: UUID? = nil,
              checkpointRetention: LedgerCheckpointRetention = .fifteen) throws {
        let data = try Self.encodeBackup(snapshot)
        let url = try destination()
        try checkpointBeforeMigration(at: url, retaining: checkpointRetention, replacing: expected)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        discardRecovery(id, nextTo: url)
    }

    func restoreBackup(_ backup: LedgerSnapshot, replacing expected: LedgerSnapshot?,
                       checkpointRetention: LedgerCheckpointRetention = .fifteen) throws -> LedgerImportRecovery? {
        let url = try destination()
        let previous: StoredLedger?
        do {
            previous = try readLedger(at: url)
        } catch is LedgerIssue where expected == nil {
            previous = nil
        }
        guard previous?.snapshot == expected else { throw Self.changedSincePreview }

        let backupData = try Self.encodeBackup(backup)
        if previous != nil {
            try checkpointBeforeMigration(at: url, retaining: checkpointRetention)
        }
        let recovery = previous.map { LedgerImportRecovery(id: UUID(), snapshot: $0.snapshot) }
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let retained: URL
        let imported: Data
        if let recovery = recovery {
            imported = try Self.encoder().encode(StoredLedger(snapshot: backup, recoveryID: recovery.id))
            retained = recoveryURL(recovery.id, nextTo: url)
            try Self.encodeBackup(recovery.snapshot).write(to: retained, options: .atomic)
        } else {
            imported = backupData
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw LedgerIssue("无法保留现有账本文件。")
            }
            let timestamp = Int64(Date().timeIntervalSince1970 * 1_000)
            let token = UUID().uuidString
            retained = directory.appendingPathComponent("\(url.lastPathComponent)-unreadable-\(timestamp)_\(token)")
            let staged = directory.appendingPathComponent(".subledger-copy-\(token)")
            defer { try? manager.removeItem(at: staged) }
            try manager.copyItem(at: url, to: staged)
            try manager.moveItem(at: staged, to: retained)
        }
        // The atomic ledger write is the commit point. The prior recovery stays valid until it succeeds.
        do {
            try imported.write(to: url, options: .atomic)
        } catch {
            try? manager.removeItem(at: retained)
            throw error
        }
        discardRecovery(previous?.recoveryID, nextTo: url)
        return recovery
    }

    func undoImport(_ id: UUID, replacing expected: LedgerSnapshot) throws -> LedgerSnapshot {
        let url = try destination()
        let current = try readLedger(at: url)
        guard current.recoveryID == id, current.snapshot == expected else { throw Self.changedSincePreview }
        let recovery = try recoverySnapshot(id, nextTo: url)
        try Self.encodeBackup(recovery.snapshot).write(to: url, options: .atomic)
        discardRecovery(id, nextTo: url)
        return recovery.snapshot
    }

    func checkpoints() throws -> [LedgerCheckpoint] {
        try withCheckpoints { directory in
            try checkpointFiles(in: directory).map(\.checkpoint)
        }
    }

    func createCheckpoint(retaining retention: LedgerCheckpointRetention, at date: Date = Date()) throws -> LedgerCheckpoint {
        let url = try destination()
        return try withCheckpoints { directory in
            let source = try diskCheckpointData(at: url) ?? Self.encodeBackup(LedgerSnapshot())
            let saved = try writeCheckpoint(source, kind: .manual, at: date, in: directory)
            try pruneCheckpointFiles(in: directory, retaining: retention, keeping: [saved.id])
            return saved
        }
    }

    func checkpointOnStartup(automatic: Bool, retaining retention: LedgerCheckpointRetention,
                             previousBuild: String?, currentBuild: String?, at date: Date = Date()) throws {
        let url = try destination()
        try withCheckpoints { directory in
            guard let source = try diskCheckpointData(at: url) else { return }
            let onDiskVersion = try JSONDecoder().decode(CheckpointVersion.self, from: Self.withoutUTF8BOM(source)).version
            let isUpgrade = previousBuild != nil && currentBuild != nil && previousBuild != currentBuild
            let isMigration = onDiskVersion < LedgerSnapshot.formatVersion
            guard automatic || isUpgrade || isMigration else { return }
            let files = try checkpointFiles(in: directory)
            var protected: Set<UUID> = []

            if isUpgrade || isMigration {
                let tag = isMigration ? migrationTag(onDiskVersion) : updateTag(previousBuild ?? "", currentBuild ?? "")
                let checksum = isMigration ? CheckpointChecksum.hex(source) : nil
                let matching = files.first { file in
                    file.checkpoint.kind == .update && file.tag == tag && (checksum == nil || file.checksum == checksum)
                        && (try? checkpointData(file)) != nil
                }
                let saved = try matching?.checkpoint ?? writeCheckpoint(source, kind: .update, tag: tag, at: date, in: directory)
                protected.insert(saved.id)
            }

            if automatic {
                var calendar = LedgerCalendar.current
                calendar.timeZone = .current
                let day = BillingDay(date, calendar: calendar).isoString
                let matching = files.contains { file in
                    file.checkpoint.kind == .daily && file.tag == day && (try? checkpointData(file)) != nil
                }
                if !matching {
                    let saved = try writeCheckpoint(source, kind: .daily, tag: day, at: date, in: directory)
                    protected.insert(saved.id)
                }
            }
            try pruneCheckpointFiles(in: directory, retaining: retention, keeping: protected)
        }
    }

    func pruneCheckpoints(retaining retention: LedgerCheckpointRetention) throws {
        try withCheckpoints { directory in
            try pruneCheckpointFiles(in: directory, retaining: retention, keeping: [])
        }
    }

    func checkpointSnapshot(_ checkpoint: LedgerCheckpoint) throws -> LedgerSnapshot {
        try withCheckpoints { directory in
            guard let file = try checkpointFiles(in: directory).first(where: { $0.checkpoint == checkpoint }) else {
                throw LedgerIssue("此备份已不存在或发生变化，请刷新列表后再试。")
            }
            return try checkpointData(file)
        }
    }

    func integrityReport(at date: Date = Date()) throws -> LedgerIntegrityReport {
        let url = try destination()
        let snapshot = try readLedger(at: url).snapshot
        let ledgerByteCount = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let subscriptions = Set(snapshot.subscriptions.map(\.id) + snapshot.recentlyDeleted.map(\.id))
        let payments = Dictionary(uniqueKeysWithValues: snapshot.payments.map { ($0.id, $0.subscriptionID) })
        let reviews = Dictionary(uniqueKeysWithValues: snapshot.billingReviews.map { ($0.id, $0.currencyCode) })
        let linkedPayments = snapshot.payments.filter { payment in
            guard let billingDate = payment.billingDate else { return false }
            let day = BillingDay(billingDate, calendar: LedgerCalendar.current)
            let key = "\(payment.subscriptionID.uuidString)-\(day.isoString)"
            return reviews[key].map { $0 != payment.currencyCode } ?? false
        }
        let linkedEvents = snapshot.lifecycleEvents.filter { event in
            guard let id = event.linkedPaymentID, let owner = payments[id] else { return false }
            return owner != event.subscriptionID
        }
        let unreadable = try withCheckpoints { directory in
            try checkpointFiles(in: directory).filter { (try? checkpointData($0)) == nil }.count
        }
        return LedgerIntegrityReport(
            checkedAt: date,
            ledgerByteCount: ledgerByteCount,
            detachedPaymentCount: snapshot.payments.filter { !subscriptions.contains($0.subscriptionID) }.count,
            detachedReviewCount: snapshot.billingReviews.filter { !subscriptions.contains($0.subscriptionID) }.count,
            detachedEventCount: snapshot.lifecycleEvents.filter { !subscriptions.contains($0.subscriptionID) }.count,
            invalidPaymentLinkCount: linkedPayments.count,
            invalidEventLinkCount: linkedEvents.count,
            unreadableCheckpointCount: unreadable
        )
    }

    private func withCheckpoints<T>(_ action: (URL) throws -> T) throws -> T {
        let ledger = try destination()
        let directory = ledger.deletingLastPathComponent().appendingPathComponent("\(ledger.lastPathComponent)-checkpoints", isDirectory: true)
        Self.checkpointLock.lock()
        defer { Self.checkpointLock.unlock() }
        return try action(directory)
    }

    private func diskCheckpointData(at url: URL) throws -> Data? {
        do {
            let data = try Self.readJSON(from: url, maximumSize: Self.maximumStoredSize)
            _ = try Self.decodeStoredLedger(data)
            // Keep the original format available before the first upgraded save.
            return data
        } catch where Self.isMissingFile(error) {
            return nil
        }
    }

    private func checkpointBeforeMigration(at url: URL, retaining retention: LedgerCheckpointRetention,
                                           replacing expected: LedgerSnapshot? = nil) throws {
        let data: Data
        do {
            data = try Self.readJSON(from: url, maximumSize: Self.maximumStoredSize)
        } catch where Self.isMissingFile(error) {
            if let expected, expected != LedgerSnapshot() { throw Self.changedSincePreview }
            return
        }
        if let expected {
            guard try Self.decodeStoredLedger(data).snapshot == expected else { throw Self.changedSincePreview }
        }
        let version = try JSONDecoder().decode(CheckpointVersion.self, from: Self.withoutUTF8BOM(data)).version
        if version == LedgerSnapshot.formatVersion { return }
        if expected == nil { _ = try Self.decodeStoredLedger(data) }
        let tag = migrationTag(version)
        let checksum = CheckpointChecksum.hex(data)
        try withCheckpoints { directory in
            let matching = try checkpointFiles(in: directory).first { file in
                file.checkpoint.kind == .update && file.tag == tag && file.checksum == checksum
                    && (try? checkpointData(file)) != nil
            }
            let saved = try matching?.checkpoint ?? writeCheckpoint(data, kind: .update, tag: tag, at: Date(), in: directory)
            // A write can proceed once the prior bytes are recoverable, even if stale backups could not be pruned.
            try? pruneCheckpointFiles(in: directory, retaining: retention, keeping: [saved.id])
        }
    }

    private func migrationTag(_ version: Int) -> String {
        updateTag("format:\(version)", "format:\(LedgerSnapshot.formatVersion)")
    }

    private func updateTag(_ previous: String, _ current: String) -> String {
        CheckpointChecksum.hex(Data("\(previous)\u{0}\(current)".utf8))
    }

    private func checkpointFiles(in directory: URL) throws -> [CheckpointFile] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let properties = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isDirectory == true, properties.isSymbolicLink != true else {
            throw LedgerIssue("备份目录不可用。")
        }
        let files = try manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        return files.compactMap(CheckpointFile.init(url:)).sorted { left, right in
            if left.checkpoint.createdAt != right.checkpoint.createdAt {
                return left.checkpoint.createdAt > right.checkpoint.createdAt
            }
            return left.checkpoint.id.uuidString > right.checkpoint.id.uuidString
        }
    }

    private func checkpointData(_ file: CheckpointFile) throws -> LedgerSnapshot {
        guard Self.isReadableOriginal(file.url) else { throw LedgerIssue("此备份无法读取。") }
        let data = try Self.readJSON(from: file.url, maximumSize: Self.maximumStoredSize)
        guard CheckpointChecksum.hex(data) == file.checksum else {
            throw LedgerIssue("备份校验失败，请选择其他版本。")
        }
        return try Self.decodeStoredLedger(data).snapshot
    }

    private func writeCheckpoint(_ data: Data, kind: LedgerCheckpointKind, tag: String = "-",
                                 at date: Date, in directory: URL) throws -> LedgerCheckpoint {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let properties = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard properties.isDirectory == true, properties.isSymbolicLink != true else {
            throw LedgerIssue("备份目录不可用。")
        }
        let id = UUID()
        let milliseconds = Int64((date.timeIntervalSince1970 * 1_000).rounded(.down))
        let file = directory.appendingPathComponent("v1_\(milliseconds)_\(kind.rawValue)_\(id.uuidString)_\(CheckpointChecksum.hex(data))_\(tag).json")
        try data.write(to: file, options: .atomic)
        return LedgerCheckpoint(id: id, createdAt: Date(timeIntervalSince1970: Double(milliseconds) / 1_000),
                                kind: kind, byteCount: data.count)
    }

    private func pruneCheckpointFiles(in directory: URL, retaining retention: LedgerCheckpointRetention,
                                      keeping protected: Set<UUID>) throws {
        let files = try checkpointFiles(in: directory)
        guard files.count > retention.rawValue else { return }
        let ordinary = files.filter { !protected.contains($0.checkpoint.id) }
        let keepCount = retention.rawValue - protected.count
        // A protected checkpoint was just created or verified by the caller.
        guard !protected.isEmpty || ordinary.prefix(keepCount).contains(where: { (try? checkpointData($0)) != nil }) else {
            throw LedgerIssue("近期备份未能通过完整性检查。其余历史版本已保留。")
        }
        for old in ordinary.dropFirst(keepCount) {
            try FileManager.default.removeItem(at: old.url)
        }
    }

    private func readLedger(at url: URL) throws -> StoredLedger {
        let data: Data
        do {
            data = try Self.readJSON(from: url, maximumSize: Self.maximumStoredSize)
        } catch where Self.isMissingFile(error) {
            return StoredLedger(snapshot: LedgerSnapshot(), recoveryID: nil)
        }
        return try Self.decodeStoredLedger(data)
    }

    private static func isMissingFile(_ error: Error) -> Bool {
        let failure = error as NSError
        return (failure.domain == NSCocoaErrorDomain
                && [CocoaError.fileReadNoSuchFile.rawValue, CocoaError.fileNoSuchFile.rawValue].contains(failure.code))
            || (failure.domain == NSPOSIXErrorDomain && failure.code == Int(POSIXErrorCode.ENOENT.rawValue))
    }

    private static func decodeStoredLedger(_ data: Data) throws -> StoredLedger {
        guard let ledger = try? JSONDecoder().decode(StoredLedger.self, from: withoutUTF8BOM(data)) else {
            throw LedgerIssue("无法读取账本文件。")
        }
        try Self.validate(ledger.snapshot)
        if ledger.recoveryID == nil { try Self.checkBackupSize(data.count) }
        return ledger
    }

    private static func latestDamagedArchive(nextTo url: URL) -> URL? {
        let directory = url.deletingLastPathComponent()
        let prefix = "\(url.lastPathComponent)-unreadable-"
        let candidates = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        )) ?? []
        return candidates.compactMap { file -> (date: Int64, file: URL)? in
            let name = file.lastPathComponent
            guard name.hasPrefix(prefix), isReadableOriginal(file) else { return nil }
            let suffix = name.dropFirst(prefix.count).split(separator: "_", maxSplits: 1)
            guard let token = suffix.last, UUID(uuidString: String(token)) != nil else { return nil }
            let timestamp = suffix.count == 2 ? Int64(suffix[0]) : 0
            guard let timestamp = timestamp else { return nil }
            return (timestamp, file)
        }.max { left, right in
            if left.date != right.date { return left.date < right.date }
            return left.file.lastPathComponent < right.file.lastPathComponent
        }?.file
    }

    private static func isReadableOriginal(_ url: URL) -> Bool {
        guard let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              properties.isRegularFile == true, properties.isSymbolicLink != true else { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    private static let changedSincePreview = LedgerIssue("确认前账本已发生变化，请重新查看当前账本。")

    private func recoverySnapshot(_ id: UUID, nextTo url: URL) throws -> LedgerImportRecovery {
        let snapshot = try Self.decodeBackup(from: recoveryURL(id, nextTo: url))
        return LedgerImportRecovery(id: id, snapshot: snapshot)
    }

    private func recoveryURL(_ id: UUID, nextTo url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent)-before-import-\(id.uuidString)")
    }

    private func discardRecovery(_ id: UUID?, nextTo url: URL) {
        if let id = id { try? FileManager.default.removeItem(at: recoveryURL(id, nextTo: url)) }
    }

    static func encodeBackup(_ snapshot: LedgerSnapshot) throws -> Data {
        try validate(snapshot)
        let data = try encoder().encode(snapshot)
        try checkBackupSize(data.count)
        return data
    }

    static func encodeDiagnostics(_ diagnostics: LedgerDiagnostics) throws -> Data {
        try encoder().encode(diagnostics)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static func decodeBackup(from url: URL) throws -> LedgerSnapshot {
        try decodeBackup(readJSON(from: url, maximumSize: maximumBackupSize))
    }

    static func readJSON(from url: URL, maximumSize: Int) throws -> Data {
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true else {
            throw LedgerIssue("请选择一个账本 JSON 文件。")
        }
        if let size = properties.fileSize { try checkBackupSize(size, maximumSize: maximumSize) }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        let readLimit = maximumSize + 1
        while data.count < readLimit {
            let readLength = min(64 * 1_024, readLimit - data.count)
            guard let chunk = try file.read(upToCount: readLength), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        try checkBackupSize(data.count, maximumSize: maximumSize)
        return data
    }

    static func decodeBackup(_ data: Data) throws -> LedgerSnapshot {
        try checkBackupSize(data.count)
        let decoder = JSONDecoder()
        guard let snapshot = try? decoder.decode(LedgerSnapshot.self, from: withoutUTF8BOM(data)) else {
            throw LedgerIssue("无法读取备份。请选择由订阅账本导出的 JSON 文件。")
        }
        try validate(snapshot)
        return snapshot
    }

    static func withoutUTF8BOM(_ data: Data) -> Data {
        let marker: [UInt8] = [0xEF, 0xBB, 0xBF]
        return data.starts(with: marker) ? data.dropFirst(marker.count) : data
    }

    static func exportCSV(_ snapshot: LedgerSnapshot) -> Data {
        // Keep the base price, column positions and existing exports intact.
        let schedules = snapshot.subscriptions.contains { $0.priceChanges?.isEmpty == false }
        var header = ["名称", "金额", "币种", "分类", "周期", "首次扣费日", "状态", "提前提醒天数", "试用结束日期", "管理网址", "备注"]
        if schedules { header.append("调价记录") }
        let records = snapshot.subscriptions.map { record in
            var fields = [record.name, NSDecimalNumber(decimal: record.amount).stringValue, record.currencyCode,
                          record.category.titleKey, record.scheduleDescription, record.renewalDateText, record.status.titleKey,
                          record.reminderDays.map(String.init) ?? "", record.trialEndDateText ?? "", record.managementURL, record.notes]
            if schedules {
                let schedule = (record.priceChanges ?? []).map { change in
                    change.effectiveOn.isoString + " = " + NSDecimalNumber(decimal: change.amount).stringValue
                }
                fields.append(schedule.joined(separator: " | "))
            }
            return fields
        }
        return encodeCSV(header: header, records: records)
    }

    static func exportPaymentCSV(_ snapshot: LedgerSnapshot) -> Data {
        let header = ["日期", "类型", "订阅名称", "币种", "金额", "支付方式"]
        let records = snapshot.payments.map { payment in
            [payment.dateText, payment.kind.titleKey, payment.subscriptionName, payment.currencyCode,
             NSDecimalNumber(decimal: payment.amount).stringValue, payment.paymentMethod ?? ""]
        }
        return encodeCSV(header: header, records: records)
    }

    private static func encodeCSV(header: [String], records: [[String]]) -> Data {
        let csv = ([header] + records).map { row in
            row.map(LedgerFormatting.csvCell).joined(separator: ",")
        }.joined(separator: "\r\n")
        return Data(("\u{FEFF}" + csv + "\r\n").utf8)
    }

    private func destination() throws -> URL {
        if let fileURL = fileURL { return fileURL }
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw LedgerIssue("无法找到保存账本的位置。")
        }
        return support.appendingPathComponent("SubLedger", isDirectory: true)
            .appendingPathComponent("ledger.json", isDirectory: false)
    }

    private static func validate(_ snapshot: LedgerSnapshot) throws {
        guard snapshot.version == LedgerSnapshot.formatVersion else {
            throw LedgerIssue("这个备份使用了其他版本的账本格式。")
        }
        let ids = Set(snapshot.subscriptions.map(\.id))
        let deletedIDs = Set(snapshot.recentlyDeleted.map(\.id))
        guard ids.count == snapshot.subscriptions.count, deletedIDs.count == snapshot.recentlyDeleted.count,
              ids.isDisjoint(with: deletedIDs) else {
            throw LedgerIssue("备份含有重复的订阅记录。")
        }
        for record in snapshot.subscriptions {
            try LedgerValidation.validate(record)
        }
        for record in snapshot.recentlyDeleted {
            guard record.hasValidDate else { throw LedgerIssue("备份含有无效的订阅删除日期。") }
            try LedgerValidation.validate(record.subscription)
        }
        guard snapshot.actionCenter?.hasValidPreferences ?? true else {
            throw LedgerIssue("备份含有无效的待办中心设置。")
        }
        try LedgerValidation.validatePayments(snapshot.payments)
        let reviewIDs = Set(snapshot.billingReviews.map(\.id))
        guard reviewIDs.count == snapshot.billingReviews.count else {
            throw LedgerIssue("备份含有重复的账单状态记录。")
        }
        for review in snapshot.billingReviews { try LedgerValidation.validate(review) }
        let eventIDs = Set(snapshot.lifecycleEvents.map(\.id))
        guard eventIDs.count == snapshot.lifecycleEvents.count else {
            throw LedgerIssue("备份含有重复的生命周期记录。")
        }
        for event in snapshot.lifecycleEvents { try LedgerValidation.validate(event) }
        for (code, amount) in snapshot.budgets {
            try LedgerValidation.validateBudget(amount, currencyCode: code)
        }
    }

    private static func checkBackupSize(_ size: Int, maximumSize: Int = maximumBackupSize) throws {
        guard size <= maximumSize else {
            throw LedgerIssue("账本文件超过 32 MB。")
        }
    }
}

private struct CheckpointVersion: Decodable {
    let version: Int
}

private struct CheckpointFile {
    let checkpoint: LedgerCheckpoint
    let url: URL
    let checksum: String
    let tag: String

    init?(url: URL) {
        guard url.pathExtension == "json" else { return nil }
        let tokens = url.deletingPathExtension().lastPathComponent.split(separator: "_")
        guard tokens.count == 6, tokens[0] == "v1", let milliseconds = Int64(tokens[1]),
              let kind = LedgerCheckpointKind(rawValue: String(tokens[2])),
              let id = UUID(uuidString: String(tokens[3])), CheckpointChecksum.isHex(tokens[4]),
              let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink != true, let bytes = attributes.fileSize else {
            return nil
        }
        switch kind {
        case .manual: guard tokens[5] == "-" else { return nil }
        case .daily: guard BillingDay(isoString: String(tokens[5])) != nil else { return nil }
        case .update: guard CheckpointChecksum.isHex(tokens[5]) else { return nil }
        }
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
        checkpoint = LedgerCheckpoint(id: id, createdAt: date, kind: kind, byteCount: bytes)
        self.url = url
        checksum = String(tokens[4])
        tag = String(tokens[5])
    }
}

// CRC-32 detects an incomplete or accidentally changed local file. Password export uses authenticated encryption separately.
private enum CheckpointChecksum {
    private static let table: [UInt32] = (0..<256).map { index in
        var entry = UInt32(index)
        for _ in 0..<8 {
            entry = (entry >> 1) ^ (entry & 1 == 1 ? 0xEDB8_8320 : 0)
        }
        return entry
    }

    static func hex(_ data: Data) -> String {
        let value = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> UInt32 in
            var crc = UInt32.max
            for byte in bytes {
                crc = (crc >> 8) ^ table[Int((crc ^ UInt32(byte)) & 255)]
            }
            return ~crc
        }
        return String(format: "%08x", value)
    }

    static func isHex(_ key: Substring) -> Bool {
        key.utf8.count == 8 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

// The local file may carry an undo ID. Portable exports still use LedgerSnapshot directly.
private struct StoredLedger: Codable {
    let snapshot: LedgerSnapshot
    let recoveryID: UUID?

    private enum CodingKeys: String, CodingKey {
        case recoveryID = "_subledgerImportRecoveryID"
    }

    init(snapshot: LedgerSnapshot, recoveryID: UUID?) {
        self.snapshot = snapshot
        self.recoveryID = recoveryID
    }

    init(from decoder: Decoder) throws {
        snapshot = try LedgerSnapshot(from: decoder)
        let metadata = try decoder.container(keyedBy: CodingKeys.self)
        recoveryID = try? metadata.decode(UUID.self, forKey: .recoveryID)
    }

    func encode(to encoder: Encoder) throws {
        try snapshot.encode(to: encoder)
        var metadata = encoder.container(keyedBy: CodingKeys.self)
        try metadata.encodeIfPresent(recoveryID, forKey: .recoveryID)
    }
}

/// A draft follows the same calendar rules as a saved subscription. Always ask
/// the original schedule for the next date so February cannot shift a 31st anchor.
struct LedgerDraftSchedule {
    private(set) var charge: Date
    private(set) var end: Date?
    private(set) var length: Int?

    // Only explicit shortcuts link a charge to a trial. Matching saved dates
    // alone never imply a link: the anchor may have years of linked payments.
    private var chargeBeforeLink: Date?
    private var disabledTrial: (end: Date, length: Int?, linkedCharge: Date?)?

    init(charge: Date, end: Date?) {
        self.charge = charge
        self.end = end
    }

    mutating func setCharge(_ date: Date) {
        disabledTrial = nil
        chargeBeforeLink = nil
        charge = date
    }

    mutating func setEnd(_ date: Date) {
        length = nil
        end = date
        if chargeBeforeLink != nil { charge = date }
    }

    mutating func alignCharge() {
        guard let end = end else { return }
        if chargeBeforeLink == nil { chargeBeforeLink = charge }
        charge = end
    }

    mutating func selectTrial(_ days: Int, starting start: Date, calendar: Calendar) {
        guard let date = Self.trialEnd(after: days, starting: start, calendar: calendar) else { return }
        length = days
        end = date
        alignCharge()
    }

    mutating func updateStart(_ date: Date, calendar: Calendar) {
        guard let days = length, let adjusted = Self.trialEnd(after: days, starting: date, calendar: calendar) else { return }
        end = adjusted
        if chargeBeforeLink != nil { charge = adjusted }
    }

    mutating func restoreTrial(starting date: Date, calendar: Calendar) {
        guard let previous = disabledTrial else { end = charge; return }
        disabledTrial = nil
        end = previous.end
        length = previous.length
        if previous.linkedCharge != nil { alignCharge() }
        updateStart(date, calendar: calendar)
    }

    mutating func removeTrial() {
        guard let end = end else { return }
        disabledTrial = (end, length, chargeBeforeLink)
        if let prior = chargeBeforeLink { charge = prior }
        self.end = nil
        length = nil
        chargeBeforeLink = nil
    }

    func hasTrialConflict(preserving original: Subscription?, mode: SubscriptionLifecycle.RenewalMode,
                          calendar: Calendar) -> Bool {
        guard let end = end, calendar.startOfDay(for: charge) < calendar.startOfDay(for: end) else { return false }
        // Historical anchors are allowed for recurring subscriptions, e.g.
        // a January 31 plan with a trial through February 28.
        guard let old = original, calendar.isDate(old.renewalDate, inSameDayAs: charge) else { return true }
        if !mode.stopsRepeating { return false }
        // An imported one-off with an invalid historical trial should not
        // prevent unrelated corrections such as a change to its notes.
        return mode != old.renewalMode || old.trialEndDate.map { calendar.isDate($0, inSameDayAs: end) } != true
    }

    static func charges(for subscription: Subscription, on today: Date, calendar: Calendar) -> [Date] {
        var cursor = calendar.startOfDay(for: today)
        var dates: [Date] = []
        while dates.count < 3,
              let date = subscription.nextRenewal(on: cursor, calendar: calendar), date >= cursor {
            dates.append(date)
            guard subscription.cycle != .once,
                  let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { break }
            cursor = next
        }
        return dates
    }

    static func trialEnd(after days: Int, starting date: Date, calendar: Calendar) -> Date? {
        guard days > 0,
              let end = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: date)),
              (1...9999).contains(calendar.component(.year, from: end)) else { return nil }
        return calendar.startOfDay(for: end)
    }
}

/// Gross list prices only. The comparison keeps every billing date (including
/// skipped months) fixed, so its difference comes exclusively from the price.
struct LedgerPriceProjection {
    struct Month: Identifiable {
        var id: Date { start }
        let start: Date
        let amount: Decimal
        let baseline: Decimal
        let count: Int
    }

    let months: [Month]
    var total: Decimal { months.reduce(0) { $0 + $1.amount } }
    var difference: Decimal { total - months.reduce(0) { $0 + $1.baseline } }

    init(plan: Subscription, on date: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: date)
        var cursor = today
        var result: [Month] = []
        for _ in 0..<12 {
            guard let interval = calendar.dateInterval(of: .month, for: cursor), interval.end > cursor else { break }
            let dates = plan.renewalDates(from: cursor, through: interval.end.addingTimeInterval(-1), calendar: calendar)
            let total = dates.reduce(Decimal.zero) { $0 + plan.price(on: $1, calendar: calendar) }
            result.append(Month(start: interval.start, amount: total, baseline: plan.amount * Decimal(dates.count),
                                count: dates.count))
            cursor = interval.end
        }
        months = result
    }

    /// Editing a date can move a change past another one. Rebuild the order
    /// before previewing it, including the case of an intervening price.
    static func applying(_ change: LedgerPriceChange, replacing old: LedgerPriceChange?,
                         to changes: [LedgerPriceChange]) -> [LedgerPriceChange]? {
        if let old = old, !changes.contains(old) { return nil }
        var result = changes.filter { $0 != old }
        guard result.count < LedgerPriceChange.limit, !result.contains(where: { $0.id == change.id }) else { return nil }
        result.append(change)
        return result.sorted { $0.effectiveOn.isoString < $1.effectiveOn.isoString }
    }

    static func firstCharge(for change: LedgerPriceChange, in draft: Subscription, calendar: Calendar) -> Date? {
        guard let start = change.effectiveOn.date(in: calendar),
              let date = draft.nextRenewal(on: start, calendar: calendar), date >= start,
              let active = draft.priceChanges?.last(where: { $0.effectiveOn.isoString <= BillingDay(date, calendar: calendar).isoString }),
              active.id == change.id else { return nil }
        return date
    }

    static func suggestedDate(in draft: Subscription, on today: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: today)
        let used = Set((draft.priceChanges ?? []).map(\.effectiveOn))
        var cursor = start
        while let next = draft.nextRenewal(on: cursor, calendar: calendar), next >= cursor {
            if !used.contains(BillingDay(next, calendar: calendar)) { return next }
            guard let later = calendar.date(byAdding: .day, value: 1, to: next), later > cursor else { break }
            cursor = later
        }
        cursor = start
        while used.contains(BillingDay(cursor, calendar: calendar)),
              let later = calendar.date(byAdding: .day, value: 1, to: cursor), later > cursor { cursor = later }
        return cursor
    }
}

/// Wall time includes deep sleep. Clock rollback and unknown preferences
/// must never prolong an authenticated session.
enum LedgerLockPolicy {
    static func requiresAuthentication(leftAt: Date, now: Date, seconds: Int) -> Bool {
        let elapsed = now.timeIntervalSince(leftAt)
        return ![60, 300, 900].contains(seconds) || elapsed < 0 || elapsed >= Double(seconds)
    }
}
