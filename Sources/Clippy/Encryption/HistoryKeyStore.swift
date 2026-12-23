import Foundation
import Security

/// Where the history key is kept. The app uses the Keychain; tests use memory.
protocol HistoryKeyStore: Sendable {
    /// Nil only when there is certainly no key. A locked or refusing Keychain throws, so a
    /// refusal is never mistaken for a lost key.
    func read() throws -> HistoryKey?
    /// Stores `key`, replacing another one.
    func save(_ key: HistoryKey) throws
}

/// A generic-password item in the login keychain. macOS lets the app that created it (by its
/// code signature) read it without asking; any other program triggers a prompt.
struct KeychainHistoryKeyStore: HistoryKeyStore {
    var service = "com.bytesavvy.clippy.history"
    var account = "history-key"

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read() throws -> HistoryKey? {
        var query = self.query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let key = HistoryKey(bytes: data) else { throw HistoryEncryptionError.wrongKey }
            return key
        case errSecItemNotFound: return nil
        default: throw HistoryEncryptionError.keychain(status)
        }
    }

    func save(_ key: HistoryKey) throws {
        var item = query
        item[kSecValueData as String] = key.bytes
        item[kSecAttrLabel as String] = "Clippy history key"
        item[kSecAttrDescription as String] = "Encryption key"
        item[kSecAttrComment as String] = "Clippy needs this to read your encrypted clip history. Do not delete it."
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: key.bytes] as CFDictionary)
        }
        guard status == errSecSuccess else { throw HistoryEncryptionError.keychain(status) }
        // Nothing gets encrypted with a key that cannot be read back.
        guard try read() == key else { throw HistoryEncryptionError.keyMissing }
    }
}
