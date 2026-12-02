import Foundation

private struct LedgerIssue: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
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
        guard subscription.reminderDays.map({ (0...30).contains($0) }) ?? true else {
            throw LedgerIssue("请将提醒设为扣费当天或提前至多 30 天。")
        }
        guard subscription.hasValidDates else {
            throw LedgerIssue("请填写有效的开始日期、扣费日期和试用结束日期。")
        }
        guard subscription.hasConsistentLifecycleDates else {
            throw LedgerIssue("请核对服务开始、试用或暂停与恢复日期的顺序。")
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
        try validatePaymentMethod(payment.paymentMethod)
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

    static func parseAmount(_ text: String, locale: Locale = .current) -> Decimal? {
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
    private static let maximumBackupSize = 32 * 1_024 * 1_024
    private static let maximumStoredSize = maximumBackupSize + 128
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

    func save(_ snapshot: LedgerSnapshot, discardingRecovery id: UUID? = nil) throws {
        let data = try Self.encodeBackup(snapshot)
        let url = try destination()
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        discardRecovery(id, nextTo: url)
    }

    func restoreBackup(_ backup: LedgerSnapshot, replacing expected: LedgerSnapshot?) throws -> LedgerImportRecovery? {
        let url = try destination()
        let previous: StoredLedger?
        do {
            previous = try readLedger(at: url)
        } catch is LedgerIssue where expected == nil {
            previous = nil
        }
        guard previous?.snapshot == expected else { throw Self.changedSincePreview }

        let backupData = try Self.encodeBackup(backup)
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

    private func readLedger(at url: URL) throws -> StoredLedger {
        let data: Data
        do {
            data = try Self.readJSON(from: url, maximumSize: Self.maximumStoredSize)
        } catch {
            let readError = error as NSError
            let missingFile = (readError.domain == NSCocoaErrorDomain
                               && [CocoaError.fileReadNoSuchFile.rawValue, CocoaError.fileNoSuchFile.rawValue]
                                   .contains(readError.code))
                || (readError.domain == NSPOSIXErrorDomain && readError.code == Int(POSIXErrorCode.ENOENT.rawValue))
            if missingFile { return StoredLedger(snapshot: LedgerSnapshot(), recoveryID: nil) }
            throw error
        }
        return try Self.decodeStoredLedger(data)
    }

    private static func decodeStoredLedger(_ data: Data) throws -> StoredLedger {
        guard let ledger = try? JSONDecoder().decode(StoredLedger.self, from: data) else {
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

    private static func readJSON(from url: URL, maximumSize: Int) throws -> Data {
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
        guard let snapshot = try? decoder.decode(LedgerSnapshot.self, from: data) else {
            throw LedgerIssue("无法读取备份。请选择由订阅账本导出的 JSON 文件。")
        }
        try validate(snapshot)
        return snapshot
    }

    static func exportCSV(_ snapshot: LedgerSnapshot) -> Data {
        let header = ["名称", "金额", "币种", "分类", "周期", "首次扣费日", "状态", "提前提醒天数", "试用结束日期", "管理网址", "备注"]
        let records = snapshot.subscriptions.map { record in
            [record.name, NSDecimalNumber(decimal: record.amount).stringValue, record.currencyCode,
             record.category.title, record.cycle.title, record.renewalDateText, record.status.title,
             record.reminderDays.map(String.init) ?? "", record.trialEndDateText ?? "", record.managementURL, record.notes]
        }
        return encodeCSV(header: header, records: records)
    }

    static func exportPaymentCSV(_ snapshot: LedgerSnapshot) -> Data {
        let header = ["日期", "类型", "订阅名称", "币种", "金额", "支付方式"]
        let records = snapshot.payments.map { payment in
            [payment.dateText, payment.kind.title, payment.subscriptionName, payment.currencyCode,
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
        guard ids.count == snapshot.subscriptions.count else {
            throw LedgerIssue("备份含有重复的订阅记录。")
        }
        for record in snapshot.subscriptions {
            try LedgerValidation.validate(record)
        }
        let paymentIDs = Set(snapshot.payments.map(\.id))
        guard paymentIDs.count == snapshot.payments.count else {
            throw LedgerIssue("备份含有重复的支付记录。")
        }
        for payment in snapshot.payments {
            try LedgerValidation.validate(payment)
        }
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
