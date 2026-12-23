import CryptoKit
import Foundation
import Security

/// The random 256-bit key the history is encrypted with. It never encrypts anything itself:
/// the database and the files each get their own key derived from it.
struct HistoryKey: Equatable, Sendable {
    static let byteCount = 32
    let bytes: Data

    init?(bytes: Data) {
        guard bytes.count == Self.byteCount else { return nil }
        self.bytes = Data(bytes)
    }

    static func random() -> HistoryKey {
        // SAFETY: a 256-bit SymmetricKey always holds exactly 32 bytes.
        HistoryKey(bytes: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })!
    }

    private func derived(_ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: bytes),
                               info: Data(purpose.utf8), outputByteCount: Self.byteCount)
    }

    /// SQLCipher's raw-key form, `x'<64 hex digits>'`. It uses the bytes as they are; any other
    /// form is a passphrase and costs a slow key derivation on every connection.
    var databasePassphrase: String {
        let hex = derived("clippy.history.database.v1").withUnsafeBytes { raw in
            raw.map { String(format: "%02x", $0) }.joined()
        }
        return "x'\(hex)'"
    }

    var fileKey: SymmetricKey { derived("clippy.history.files.v1") }

    /// Tells two keys apart without revealing either.
    var fingerprint: String {
        derived("clippy.history.fingerprint.v1").withUnsafeBytes { raw in
            raw.prefix(16).map { String(format: "%02x", $0) }.joined()
        }
    }
}

/// Encrypts single files (images, stored files, drafts) with AES-256-GCM.
/// A sealed file is `magic`, then the nonce, ciphertext and tag.
struct HistoryCipher: Sendable {
    /// Starts with a byte no text begins with and holds a control character, so nothing a user
    /// copies as text is mistaken for a sealed file.
    static let magic = Data([0x89] + Array("CLPYE".utf8) + [0x1A, 0x01])
    /// Bytes a sealed file is longer than its content: magic, 12-byte nonce, 16-byte tag.
    static let overhead = magic.count + 12 + 16

    private let key: SymmetricKey

    init(key: HistoryKey) { self.key = key.fileKey }

    static func isSealed(_ data: Data) -> Bool { data.starts(with: magic) }

    func seal(_ data: Data) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key, authenticating: Self.magic).combined else {
            throw HistoryEncryptionError.unreadableFile
        }
        return Self.magic + combined
    }

    /// The content of a sealed file. Throws when the key is wrong or a byte changed.
    func open(_ data: Data) throws -> Data {
        guard Self.isSealed(data) else { return data }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.magic.count))
            return try AES.GCM.open(box, using: key, authenticating: Self.magic)
        } catch {
            throw HistoryEncryptionError.unreadableFile
        }
    }
}

enum HistoryEncryptionError: Error, Equatable, LocalizedError {
    /// The history is encrypted and the Keychain has no key for it.
    case keyMissing
    /// The Keychain holds a key, but not the one this history was encrypted with.
    case wrongKey
    /// The Keychain refused (locked, denied); the key may well be there.
    case keychain(OSStatus)
    case wrongRecoveryCode
    case noRecoveryCode
    case unreadableFile
    /// Another program holds the database open, so it cannot be swapped safely.
    case inUse(by: [String])
    case notEnoughSpace(needed: Int64)
    /// The converted copy did not match the original. The original was kept.
    case verificationFailed(String)
    case unreadableState

    var errorDescription: String? {
        switch self {
        case .keyMissing:
            return "The clip history is encrypted and its key is not in your Keychain."
        case .wrongKey:
            return "The key in your Keychain does not match this encrypted clip history."
        case .keychain(let status):
            let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return "The Keychain did not give Clippy the key for the encrypted clip history: \(reason)"
        case .wrongRecoveryCode: return "That recovery code does not unlock this history."
        case .noRecoveryCode: return "This history has no recovery code."
        case .unreadableFile: return "An encrypted file could not be read. It is damaged or was encrypted with another key."
        case .inUse(let names):
            let who = names.isEmpty ? "Another program" : names.formatted(.list(type: .and))
            let hint = names.contains("node")
                ? " \"node\" is probably Clippy's MCP server: quit the app that uses it, such as Claude." : ""
            return "\(who) has the clip history open. Quit it, then try again.\(hint)"
        case .notEnoughSpace(let needed):
            return "There is not enough free disk space. Clippy needs \(needed.formatted(.byteCount(style: .file))) while it converts the history."
        case .verificationFailed(let detail):
            return "The converted copy did not match the original, so Clippy kept the original. (\(detail))"
        case .unreadableState: return "Clippy could not read its encryption settings file."
        }
    }
}
