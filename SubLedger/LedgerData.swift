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
        let name = subscription.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, subscription.name.count <= 100 else {
            throw LedgerIssue("请填写订阅名称，最多 100 个字符。")
        }
        try validateAmount(subscription.amount, currencyCode: subscription.currencyCode)
        guard subscription.notes.count <= 2_000 else {
            throw LedgerIssue("备注最多可填写 2,000 个字符。")
        }
        guard subscription.managementURL.isEmpty || parseManagementURL(subscription.managementURL) != nil else {
            throw LedgerIssue("请输入以 https:// 或 http:// 开头的有效管理网址。")
        }
        guard subscription.reminderDays.map({ (0...30).contains($0) }) ?? true else {
            throw LedgerIssue("请将提醒设为扣费当天或提前至多 30 天。")
        }
        guard subscription.hasValidDates else {
            throw LedgerIssue("请填写有效的扣费日期和试用结束日期。")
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

struct LedgerStorage {
    private static let maximumBackupSize = 32 * 1_024 * 1_024
    private let fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
    }

    func load() throws -> LedgerSnapshot {
        do {
            return try Self.decodeBackup(from: destination())
        } catch {
            let readError = error as NSError
            let missingFile = (readError.domain == NSCocoaErrorDomain
                               && [CocoaError.fileReadNoSuchFile.rawValue, CocoaError.fileNoSuchFile.rawValue]
                                   .contains(readError.code))
                || (readError.domain == NSPOSIXErrorDomain && readError.code == Int(POSIXErrorCode.ENOENT.rawValue))
            if missingFile { return LedgerSnapshot() }
            throw error
        }
    }

    func save(_ snapshot: LedgerSnapshot) throws {
        let data = try Self.encodeBackup(snapshot)
        let url = try destination()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func encodeBackup(_ snapshot: LedgerSnapshot) throws -> Data {
        try validate(snapshot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try checkBackupSize(data.count)
        return data
    }

    static func decodeBackup(from url: URL) throws -> LedgerSnapshot {
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true else {
            throw LedgerIssue("请选择一个账本 JSON 文件。")
        }
        if let size = properties.fileSize { try checkBackupSize(size) }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        let readLimit = maximumBackupSize + 1
        while data.count < readLimit {
            let readLength = min(64 * 1_024, readLimit - data.count)
            guard let chunk = try file.read(upToCount: readLength), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        return try decodeBackup(data)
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
        let csv = ([header] + records).map { row in
            row.map(csvCell).joined(separator: ",")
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
        guard snapshot.version == 1 else {
            throw LedgerIssue("这个备份使用了其他版本的账本格式。")
        }
        let ids = Set(snapshot.subscriptions.map(\.id))
        guard ids.count == snapshot.subscriptions.count else {
            throw LedgerIssue("备份含有重复的订阅记录。")
        }
        for record in snapshot.subscriptions {
            try LedgerValidation.validate(record)
        }
        for (code, amount) in snapshot.budgets {
            try LedgerValidation.validateBudget(amount, currencyCode: code)
        }
    }

    private static func checkBackupSize(_ size: Int) throws {
        guard size <= maximumBackupSize else {
            throw LedgerIssue("账本文件超过 32 MB。")
        }
    }

    private static func csvCell(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
        let isFormula = trimmed.first.map { "=+-@＝＋－＠".contains($0) } ?? false
        let startsWithControl = value.first.map { "\t\r\n".contains($0) || $0 == "\r\n" } ?? false
        let safeValue = isFormula || startsWithControl ? "'" + value : value
        return "\"" + safeValue.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
