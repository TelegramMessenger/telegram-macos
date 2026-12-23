import Foundation
import LocalAuthentication
import PlatformServices
import Security

final class MacVerifiedSecrets: PlatformVerifiedSecrets {
    private let keychain: MacKeychain

    init(keychain: MacKeychain = .live) {
        self.keychain = keychain
    }

    func contains(service: String, account: String, store: PlatformVerifiedSecretStore) -> Bool? {
        var query = Self.query(service, account, store)
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = authentication
        switch keychain.copy(query).0 {
        case errSecSuccess, errSecInteractionNotAllowed: return true
        case errSecItemNotFound: return false
        default: return nil
        }
    }

    func makeReader(reason: String?) -> PlatformVerifiedSecretReader {
        MacVerifiedSecretReader(keychain: keychain, authentication: reason.map {
            let authentication = LAContext()
            authentication.localizedReason = $0
            return authentication
        })
    }

    func save(_ secret: Data, service: String, account: String) throws {
        let query = Self.query(service, account, .current)
        let status = keychain.update(query, [kSecValueData as String: secret])
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw MacSecrets.error(status) }
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil) else {
            throw PlatformSecretsError.failed
        }
        let added = keychain.add(query.merging([kSecAttrAccessControl as String: access, kSecValueData as String: secret]) { $1 })
        guard added == errSecSuccess else { throw MacSecrets.error(added) }
    }

    func remove(service: String, account: String) throws {
        let status = keychain.delete(Self.query(service, account, .current))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MacSecrets.error(status) }
    }

    fileprivate static func query(_ service: String, _ account: String, _ store: PlatformVerifiedSecretStore) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if store == .current, #available(macOS 10.15, *) { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }
}

private final class MacVerifiedSecretReader: PlatformVerifiedSecretReader {
    private let keychain: MacKeychain
    private let authentication: LAContext?

    init(keychain: MacKeychain, authentication: LAContext?) {
        self.keychain = keychain
        self.authentication = authentication
    }

    func read(service: String, account: String, store: PlatformVerifiedSecretStore) throws -> Data? {
        var query = MacVerifiedSecrets.query(service, account, store)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let authentication { query[kSecUseAuthenticationContext as String] = authentication }
        let (status, result) = keychain.copy(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw MacSecrets.error(status) }
        return data
    }

    func stopAsking() { authentication?.interactionNotAllowed = true }
}
