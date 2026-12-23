import CryptoKit
import Foundation

/// The code the user keeps in case the Keychain item is lost. It is 24 characters, 120 random
/// bits, so it needs no slow key derivation. Clippy never stores the code, only the history
/// key wrapped with it.
struct RecoveryCode: Equatable, Sendable {
    /// Crockford's base 32: no I, L, O or U, so nothing in it is easily misread.
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let length = 24

    /// The bare characters.
    let characters: String

    static func random() -> RecoveryCode {
        var generator = SystemRandomNumberGenerator()
        return RecoveryCode(valid: String((0..<length).map { _ in alphabet.randomElement(using: &generator) ?? "0" }))
    }

    private init(valid: String) { characters = valid }

    /// Reads a typed code: case, spaces and dashes do not matter, nor does O for 0 or I and L for 1.
    init?(typed: String) {
        var cleaned = ""
        for character in typed.uppercased() where !character.isWhitespace && !"-\u{2013}\u{2014}".contains(character) {
            switch character {
            case "O": cleaned.append("0")
            case "I", "L": cleaned.append("1")
            default:
                guard Self.alphabet.contains(character) else { return nil }
                cleaned.append(character)
            }
        }
        guard cleaned.count == Self.length else { return nil }
        characters = cleaned
    }

    /// `XXXX-XXXX-XXXX-XXXX-XXXX-XXXX`.
    var formatted: String {
        stride(from: 0, to: Self.length, by: 4).map { offset in
            String(characters.dropFirst(offset).prefix(4))
        }.joined(separator: "-")
    }

    private func wrappingKey(salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(characters.utf8)), salt: salt,
                               info: Data("clippy.history.recovery.v1".utf8), outputByteCount: 32)
    }

    func wrap(_ key: HistoryKey) throws -> WrappedHistoryKey {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        guard let sealed = try AES.GCM.seal(key.bytes, using: wrappingKey(salt: salt)).combined else {
            throw HistoryEncryptionError.unreadableState
        }
        return WrappedHistoryKey(salt: salt, sealed: sealed)
    }

    func unwrap(_ wrapped: WrappedHistoryKey) throws -> HistoryKey {
        guard let box = try? AES.GCM.SealedBox(combined: wrapped.sealed),
              let bytes = try? AES.GCM.open(box, using: wrappingKey(salt: wrapped.salt)),
              let key = HistoryKey(bytes: bytes) else { throw HistoryEncryptionError.wrongRecoveryCode }
        return key
    }
}

/// The history key, encrypted with a recovery code.
struct WrappedHistoryKey: Codable, Equatable, Sendable {
    var salt: Data
    var sealed: Data
}
