import Foundation

@main struct BackupEncryptionTests {
    static func main() throws {
        let fixture = try Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/encrypted-v4.subledger"))
        let password = " 互通 password🔒 "
        let encrypted = try readEncrypted(fixture)
        _ = try readEncrypted(Data([0xEF, 0xBB, 0xBF]) + fixture)
        let ledger = try encrypted.decrypt(password: password)
        precondition(ledger.version == LedgerSnapshot.formatVersion && ledger.budgets["CNY"] == Decimal(string: "88.125"))
        precondition(ledger.actionCenter?.disabledKinds == ["trialEnding"])

        let authenticationError = "密码不正确或备份已损坏。"
        expectError(authenticationError) { try encrypted.decrypt(password: "互通 password🔒") }
        let tampered = try change(fixture) { envelope in
            var ciphertext = Data(base64Encoded: envelope["ciphertext"] as! String)!
            ciphertext[ciphertext.startIndex] ^= 1
            envelope["ciphertext"] = ciphertext.base64EncodedString()
        }
        let damaged = try readEncrypted(tampered)
        expectError(authenticationError) { try damaged.decrypt(password: password) }

        let formatError = "无法读取加密备份，文件格式或版本无效。"
        for (field, value) in [("version", 2), ("iterations", 1), ("iterations", Int.max)] {
            let unsupported = try change(fixture) { $0[field] = value }
            expectError(formatError) { try LedgerBackupEncryption.read(unsupported) }
        }
        let shortSalt = try change(fixture) { $0["salt"] = Data([0]).base64EncodedString() }
        expectError(formatError) { try LedgerBackupEncryption.read(shortSalt) }

        // Upgrade a real legacy backup and keep its new price schedule inside
        // the authenticated payload, using the existing encryption envelope.
        var scheduled = ledger
        let renewal = Date(timeIntervalSince1970: 1_735_689_600)
        let rate = LedgerPriceChange(date: renewal, amount: Decimal(91_234) / 10_000)
        scheduled.subscriptions.append(Subscription(name: "Music", amount: 7, renewalDate: renewal, priceChanges: [rate]))
        let first = try LedgerBackupEncryption.encode(scheduled, password: password)
        let second = try LedgerBackupEncryption.encode(scheduled, password: password)
        precondition(first != second)
        let firstEnvelope = try envelope(from: first)
        let secondEnvelope = try envelope(from: second)
        precondition(firstEnvelope["nonce"] as? String != secondEnvelope["nonce"] as? String)
        precondition(firstEnvelope["salt"] as? String != secondEnvelope["salt"] as? String)
        precondition(firstEnvelope["subscriptions"] == nil && firstEnvelope["budgets"] == nil && firstEnvelope["priceChanges"] == nil)
        let opened = try readEncrypted(first).decrypt(password: password)
        precondition(opened == scheduled)

        var invalid = scheduled
        invalid.subscriptions[ledger.subscriptions.count].priceChanges = [rate, rate]
        expectError(LedgerLocalization.text("调价记录无效，请检查日期和金额。")) {
            try LedgerBackupEncryption.encode(invalid, password: password)
        }

        let invalidPassword = "请输入备份密码，密码长度上限为 1024 个 UTF-8 字节。"
        expectError(invalidPassword) { try LedgerBackupEncryption.encode(ledger, password: "") }
        expectError(invalidPassword) {
            try LedgerBackupEncryption.encode(ledger, password: String(repeating: "🔒", count: 257))
        }

        let plainData = try LedgerStorage.encodeBackup(ledger)
        guard case .plain(let plain) = try LedgerBackupEncryption.read(plainData) else {
            preconditionFailure("Portable plain backups must still open")
        }
        precondition(plain == ledger)
        print("Encrypted backup interoperability and authentication tests passed")
    }

    private static func readEncrypted(_ data: Data) throws -> LedgerEncryptedBackup {
        guard case .encrypted(let encrypted) = try LedgerBackupEncryption.read(data) else {
            preconditionFailure("Expected an encrypted backup")
        }
        return encrypted
    }

    private static func envelope(from data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            preconditionFailure("Expected a JSON object")
        }
        return object
    }

    private static func change(_ data: Data, applying mutation: (inout [String: Any]) -> Void) throws -> Data {
        var object = try envelope(from: data)
        mutation(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    private static func expectError<Result>(_ message: String, _ operation: () throws -> Result) {
        do {
            _ = try operation()
            preconditionFailure("An invalid backup operation unexpectedly succeeded")
        } catch {
            precondition(error.localizedDescription == message, "Unexpected error: \(error)")
        }
    }
}
