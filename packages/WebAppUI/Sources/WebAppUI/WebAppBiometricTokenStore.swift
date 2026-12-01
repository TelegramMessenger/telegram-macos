import Foundation
import Security
import LocalAuthentication

final class WebAppBiometricTokenState {
    struct Saved: Equatable {
        var scoped: Bool
        var legacyPending: Bool
    }

    static let shared = WebAppBiometricTokenState()

    private let lock = NSLock()
    private var values: [String: Saved] = [:]

    func value(_ account: String) -> Saved? {
        lock.lock()
        defer { lock.unlock() }
        return values[account]
    }

    func insertIfAbsent(_ saved: Saved, account: String) -> Saved {
        lock.lock()
        defer { lock.unlock() }
        if let current = values[account] { return current }
        values[account] = saved
        return saved
    }

    func set(_ saved: Saved?, account: String) {
        lock.lock()
        defer { lock.unlock() }
        values[account] = saved
    }
}

struct WebAppBiometricTokenStore {
    static let service = "TelegramMiniApp.v2"
    static let legacyService = "TelegramMiniApp"
    static let migrationService = "TelegramMiniApp.migration.v1"
    static let lock = NSRecursiveLock()
    let keychain: WebAppKeychain
    let testingEnvironment: Bool
    let state: WebAppBiometricTokenState

    init(keychain: WebAppKeychain = .live, testingEnvironment: Bool = false, state: WebAppBiometricTokenState = .shared) {
        self.keychain = keychain
        self.testingEnvironment = testingEnvironment
        self.state = state
    }

    static func account(accountId: Int64, botId: Int64, testingEnvironment: Bool = false) -> String {
        return "\(testingEnvironment ? "test" : "production")_account_\(accountId)_bot_\(botId)"
    }

    private func account(accountId: Int64, botId: Int64) -> String {
        return Self.account(accountId: accountId, botId: botId, testingEnvironment: testingEnvironment)
    }

    func contains(accountId: Int64, botId: Int64) -> Bool {
        return keychain.contains(service: Self.service, account: account(accountId: accountId, botId: botId), store: .dataProtection)
    }

    func containsLegacy(accountId: Int64, botId: Int64) -> Bool {
        return legacyPending(accountId: accountId, botId: botId) ?? false
    }

    private func legacyPending(accountId: Int64, botId: Int64) -> Bool? {
        do {
            guard try keychain.read(service: Self.migrationService, account: account(accountId: accountId, botId: botId)) == nil else { return false }
            return keychain.lookup(service: Self.legacyService, account: "bot_id_\(botId)")
        } catch {
            return nil
        }
    }

    func saved(accountId: Int64, botId: Int64) -> WebAppBiometricTokenState.Saved {
        let account = account(accountId: accountId, botId: botId)
        if let saved = state.value(account) { return saved }
        let scoped = keychain.lookup(service: Self.service, account: account, store: .dataProtection)
        let legacyPending = legacyPending(accountId: accountId, botId: botId)
        let saved = WebAppBiometricTokenState.Saved(scoped: scoped ?? false, legacyPending: legacyPending ?? false)
        guard scoped != nil, legacyPending != nil else { return saved }
        return state.insertIfAbsent(saved, account: account)
    }

    func tokenSaved(accountId: Int64, botId: Int64, legacyOwner: Bool) -> Bool {
        let saved = saved(accountId: accountId, botId: botId)
        return saved.scoped || (saved.legacyPending && legacyOwner)
    }

    func read(accountId: Int64, botId: Int64, accessGranted: Bool, authentication: LAContext? = nil) throws -> Data? {
        guard accessGranted else { throw WebAppKeychain.Failure(status: errSecAuthFailed) }
        return try keychain.read(service: Self.service, account: account(accountId: accountId, botId: botId), store: .dataProtection, authentication: authentication)
    }

    func set(_ token: Data?, accountId: Int64, botId: Int64, accessGranted: Bool, isCurrent: () -> Bool = { true }) throws {
        guard accessGranted else { throw WebAppKeychain.Failure(status: errSecAuthFailed) }
        if let token, token.count > 1024 { throw WebAppKeychain.Failure(status: errSecParam) }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard isCurrent() else { throw WebAppKeychain.Failure(status: errSecUserCanceled) }
        try write(token, account: account(accountId: accountId, botId: botId))
    }

    private func write(_ token: Data?, account: String) throws {
        state.set(nil, account: account)
        guard let token else {
            try markLegacyHandled(account: account)
            try keychain.remove(service: Self.service, account: account, store: .dataProtection)
            state.set(.init(scoped: false, legacyPending: false), account: account)
            return
        }
        let query = WebAppKeychain.query(service: Self.service, account: account, store: .dataProtection)
        let status = keychain.update(query, [kSecValueData as String: token])
        if status == errSecSuccess {
            try markLegacyHandled(account: account)
            state.set(.init(scoped: true, legacyPending: false), account: account)
            return
        }
        guard status == errSecItemNotFound else { throw WebAppKeychain.Failure(status: status) }
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil) else {
            throw WebAppKeychain.Failure(status: errSecParam)
        }
        var insert = query
        insert[kSecAttrAccessControl as String] = access
        insert[kSecValueData as String] = token
        let added = keychain.add(insert)
        guard added == errSecSuccess else { throw WebAppKeychain.Failure(status: added) }
        try markLegacyHandled(account: account)
        state.set(.init(scoped: true, legacyPending: false), account: account)
    }

    func importLegacy(accountId: Int64, botId: Int64, reason: String, accessGranted: Bool, userConfirmed: Bool, isCurrent: () -> Bool = { true }) throws -> Data {
        guard accessGranted, userConfirmed else { throw WebAppKeychain.Failure(status: errSecAuthFailed) }
        let account = account(accountId: accountId, botId: botId)
        let authentication = LAContext()
        authentication.localizedReason = reason
        if let current = try keychain.read(service: Self.service, account: account, store: .dataProtection, authentication: authentication) {
            return current
        }
        guard let token = try keychain.read(service: Self.legacyService, account: "bot_id_\(botId)", authentication: authentication) else {
            throw WebAppKeychain.Failure(status: errSecItemNotFound)
        }
        authentication.interactionNotAllowed = true
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard isCurrent() else { throw WebAppKeychain.Failure(status: errSecUserCanceled) }
        if let current = try keychain.read(service: Self.service, account: account, store: .dataProtection, authentication: authentication) {
            return current
        }
        try write(token, account: account)
        guard try keychain.read(service: Self.service, account: account, store: .dataProtection, authentication: authentication) == token else {
            throw WebAppKeychain.Failure(status: errSecDecode)
        }
        return token
    }

    private func markLegacyHandled(account: String) throws {
        var query = WebAppKeychain.query(service: Self.migrationService, account: account)
        query[kSecValueData as String] = Data([1])
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        let status = keychain.add(query)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw WebAppKeychain.Failure(status: status) }
    }
}
