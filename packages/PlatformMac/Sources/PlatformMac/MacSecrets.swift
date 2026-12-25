import Foundation
import PlatformServices
import Security

struct MacKeychain {
    var copy: ([String: Any]) -> (OSStatus, Any?)
    var add: ([String: Any]) -> OSStatus
    var update: ([String: Any], [String: Any]) -> OSStatus
    var delete: ([String: Any]) -> OSStatus

    static let live = MacKeychain(copy: { query in
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result)
    }, add: { SecItemAdd($0 as CFDictionary, nil) }, update: {
        SecItemUpdate($0 as CFDictionary, $1 as CFDictionary)
    }, delete: { SecItemDelete($0 as CFDictionary) })
}

final class MacSecrets: PlatformSecrets {
    private let keychain: MacKeychain

    init(keychain: MacKeychain = .live) {
        self.keychain = keychain
    }

    func services(prefix: String) throws -> [String] {
        let services = try items([:]).compactMap { $0[kSecAttrService as String] as? String }
        return Set(services.filter { $0.utf8.starts(with: prefix.utf8) }).sorted()
    }

    func accounts(service: String) throws -> [String] {
        try items([kSecAttrService as String: service]).map {
            guard let account = $0[kSecAttrAccount as String] as? String else { throw PlatformSecretsError.failed }
            return account
        }
    }

    func read(service: String, account: String) throws -> Data? {
        var query = Self.query(service, account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = keychain.copy(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Self.error(status) }
        return data
    }

    func add(_ secret: Data, service: String, account: String) throws {
        var query = Self.protectedQuery(service, account)
        query[kSecValueData as String] = secret
        let status = keychain.add(query)
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        let query = Self.protectedQuery(service, account)
        let (found, _) = keychain.copy(query)
        if found == errSecItemNotFound { return false }
        guard found == errSecSuccess else { throw Self.error(found) }
        let status = keychain.update(query, [kSecValueData as String: secret])
        guard status == errSecSuccess else { throw Self.error(status) }
        return true
    }

    func remove(service: String, account: String) throws {
        let status = keychain.delete(Self.query(service, account))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    private func items(_ matching: [String: Any]) throws -> [[String: Any]] {
        let (status, result) = keychain.copy(matching.merging([
            kSecClass as String: kSecClassGenericPassword,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]) { $1 })
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw Self.error(status) }
        return items
    }

    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func protectedQuery(_ service: String, _ account: String) -> [String: Any] {
        var query = query(service, account)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        return query
    }

    static func error(_ status: OSStatus) -> PlatformSecretsError {
        switch status {
        case errSecDuplicateItem: return .duplicate
        case errSecUserCanceled: return .cancelled
        case errSecNotAvailable: return .unavailable
        default: return .failed
        }
    }
}
