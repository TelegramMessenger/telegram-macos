import Foundation
import Security
import LocalAuthentication

struct WebAppKeychain {
    var copy: ([String: Any]) -> (OSStatus, Any?)
    var add: ([String: Any]) -> OSStatus
    var update: ([String: Any], [String: Any]) -> OSStatus
    var delete: ([String: Any]) -> OSStatus

    static let live = WebAppKeychain(copy: { query in
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result)
    }, add: { SecItemAdd($0 as CFDictionary, nil) }, update: {
        SecItemUpdate($0 as CFDictionary, $1 as CFDictionary)
    }, delete: { SecItemDelete($0 as CFDictionary) })

    static let lock = NSRecursiveLock()

    enum Store {
        case legacyShape
        case dataProtection
    }

    struct Failure: Swift.Error, Equatable {
        let status: OSStatus
    }

    static func query(service: String, account: String, store: Store = .legacyShape) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if case .dataProtection = store, #available(macOS 10.15, *) {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    func accounts(service: String) throws -> [String] {
        let (status, result) = copy([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ])
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw Failure(status: status == errSecSuccess ? errSecDecode : status)
        }
        return try items.map {
            guard let account = $0[kSecAttrAccount as String] as? String else { throw Failure(status: errSecDecode) }
            return account
        }
    }

    func read(service: String, account: String, store: Store = .legacyShape, authentication: LAContext? = nil) throws -> Data? {
        var query = Self.query(service: service, account: account, store: store)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let authentication {
            query[kSecUseAuthenticationContext as String] = authentication
        }
        let (status, result) = copy(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw Failure(status: status == errSecSuccess ? errSecDecode : status)
        }
        return data
    }

    func contains(service: String, account: String, store: Store = .legacyShape) -> Bool {
        return lookup(service: service, account: account, store: store) ?? false
    }

    func lookup(service: String, account: String, store: Store = .legacyShape) -> Bool? {
        var query = Self.query(service: service, account: account, store: store)
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = authentication
        let (status, _) = copy(query)
        switch status {
        case errSecSuccess, errSecInteractionNotAllowed:
            return true
        case errSecItemNotFound:
            return false
        default:
            return nil
        }
    }

    func remove(service: String, account: String, store: Store = .legacyShape) throws {
        let status = delete(Self.query(service: service, account: account, store: store))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
