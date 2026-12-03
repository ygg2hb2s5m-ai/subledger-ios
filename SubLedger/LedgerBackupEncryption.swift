import CommonCrypto
import CryptoKit
import Foundation
import Security

enum LedgerBackupInput {
    case plain(LedgerSnapshot)
    case encrypted(LedgerEncryptedBackup)
}

struct LedgerEncryptedBackup {
    fileprivate let envelope: LedgerEncryptedEnvelope

    func decrypt(password: String) throws -> LedgerSnapshot {
        let plaintext = try envelope.open(password: password)
        return try LedgerStorage.decodeBackup(plaintext)
    }
}

enum LedgerBackupEncryption {
    static func read(from url: URL) throws -> LedgerBackupInput {
        let data = try LedgerStorage.readJSON(from: url, maximumSize: LedgerEncryptedEnvelope.fileLimit)
        return try read(data)
    }

    static func read(_ data: Data) throws -> LedgerBackupInput {
        guard data.count <= LedgerEncryptedEnvelope.fileLimit else { throw LedgerEncryptionIssue.malformed }
        let decoder = JSONDecoder()
        let payload = LedgerStorage.withoutUTF8BOM(data)
        let kind = try? decoder.decode(BackupFormat.self, from: payload)
        if kind?.format == LedgerEncryptedEnvelope.formatIdentifier {
            guard let envelope = try? decoder.decode(LedgerEncryptedEnvelope.self, from: payload), envelope.isValid else {
                throw LedgerEncryptionIssue.malformed
            }
            return .encrypted(LedgerEncryptedBackup(envelope: envelope))
        }
        return .plain(try LedgerStorage.decodeBackup(data))
    }

    static func encode(_ snapshot: LedgerSnapshot, password: String) throws -> Data {
        guard LedgerEncryptedEnvelope.validPassword(password) else { throw LedgerEncryptionIssue.invalidPassword }
        let plaintext = try LedgerStorage.encodeBackup(snapshot)
        let salt = try randomBytes(LedgerEncryptedEnvelope.saltSize)
        let nonce = try randomBytes(LedgerEncryptedEnvelope.nonceSize)
        let envelope = try LedgerEncryptedEnvelope.seal(plaintext, password: password, salt: salt, nonce: nonce)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(envelope)
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> OSStatus in
            guard let base = bytes.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else { throw LedgerEncryptionIssue.encryptionFailed }
        return data
    }

    private struct BackupFormat: Decodable {
        let format: String?
    }
}

fileprivate struct LedgerEncryptedEnvelope: Codable {
    static let formatIdentifier = "subledger-encrypted-backup"
    static let iterations = 600_000
    static let saltSize = 16
    static let nonceSize = 12
    private static let tagSize = 16
    private static let keySize = 32
    private static let kdfIdentifier = "pbkdf2-sha256"
    private static let authentication = Data("SubLedger backup v1".utf8)
    static let fileLimit = ((LedgerStorage.maximumBackupSize + tagSize + 2) / 3) * 4 + 1_024

    let format: String
    let version: Int
    let kdf: String
    let iterations: Int
    let salt: Data
    let nonce: Data
    let ciphertext: Data

    var isValid: Bool {
        format == Self.formatIdentifier && version == 1 && kdf == Self.kdfIdentifier && iterations == Self.iterations
            && salt.count == Self.saltSize && nonce.count == Self.nonceSize
            && ciphertext.count > Self.tagSize && ciphertext.count <= LedgerStorage.maximumBackupSize + Self.tagSize
    }

    static func validPassword(_ password: String) -> Bool { (1...1_024).contains(password.utf8.count) }

    static func seal(_ plaintext: Data, password: String, salt: Data, nonce: Data) throws -> Self {
        let key = try deriveKey(password: password, salt: salt)
        let iv = try AES.GCM.Nonce(data: nonce)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: iv, authenticating: authentication)
        return Self(format: formatIdentifier, version: 1, kdf: kdfIdentifier, iterations: iterations,
                    salt: salt, nonce: nonce, ciphertext: sealed.ciphertext + sealed.tag)
    }

    func open(password: String) throws -> Data {
        guard isValid else { throw LedgerEncryptionIssue.malformed }
        guard Self.validPassword(password) else { throw LedgerEncryptionIssue.authenticationFailed }
        do {
            let key = try Self.deriveKey(password: password, salt: salt)
            let iv = try AES.GCM.Nonce(data: nonce)
            let box = try AES.GCM.SealedBox(nonce: iv, ciphertext: ciphertext.dropLast(Self.tagSize),
                                           tag: ciphertext.suffix(Self.tagSize))
            return try AES.GCM.open(box, using: key, authenticating: Self.authentication)
        } catch {
            throw LedgerEncryptionIssue.authenticationFailed
        }
    }

    private static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        let passwordBytes = Data(password.utf8)
        var derived = Data(count: keySize)
        let status = derived.withUnsafeMutableBytes { (key: UnsafeMutableRawBufferPointer) -> Int32 in
            passwordBytes.withUnsafeBytes { (secret: UnsafeRawBufferPointer) in
                salt.withUnsafeBytes { (saltBytes: UnsafeRawBufferPointer) in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        secret.bindMemory(to: Int8.self).baseAddress, secret.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, saltBytes.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                        key.bindMemory(to: UInt8.self).baseAddress, key.count
                    )
                }
            }
        }
        guard status == 0 else { throw LedgerEncryptionIssue.encryptionFailed }
        return SymmetricKey(data: derived)
    }
}

private enum LedgerEncryptionIssue: LocalizedError {
    case malformed, invalidPassword, encryptionFailed, authenticationFailed

    var errorDescription: String? {
        switch self {
        case .malformed: return LedgerLocalization.text("无法读取加密备份，文件格式或版本无效。")
        case .invalidPassword: return LedgerLocalization.text("请输入备份密码，密码长度上限为 1024 个 UTF-8 字节。")
        case .encryptionFailed: return LedgerLocalization.text("无法创建加密备份。")
        case .authenticationFailed: return LedgerLocalization.text("密码不正确或备份已损坏。")
        }
    }
}
