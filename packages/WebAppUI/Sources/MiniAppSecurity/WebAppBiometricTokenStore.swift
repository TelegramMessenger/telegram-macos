import Foundation
import PlatformServices

package final class WebAppBiometricTokenState {
    package struct Saved: Equatable {
        var scoped: Bool
        package var legacyPending: Bool
    }

    package static let shared = WebAppBiometricTokenState()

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

package struct WebAppBiometricTokenStore {
    static let service = "TelegramMiniApp.v2"
    static let legacyService = "TelegramMiniApp"
    static let migrationService = "TelegramMiniApp.migration.v1"
    static let lock = NSRecursiveLock()
    let verified: PlatformVerifiedSecrets
    let secrets: PlatformSecrets
    let testingEnvironment: Bool
    let state: WebAppBiometricTokenState

    package init(verified: PlatformVerifiedSecrets = Platform.current.verifiedSecrets, secrets: PlatformSecrets = Platform.current.secrets, testingEnvironment: Bool = false, state: WebAppBiometricTokenState = .shared) {
        self.verified = verified
        self.secrets = secrets
        self.testingEnvironment = testingEnvironment
        self.state = state
    }

    static func account(accountId: Int64, botId: Int64, testingEnvironment: Bool = false) -> String {
        return "\(testingEnvironment ? "test" : "production")_account_\(accountId)_bot_\(botId)"
    }

    private func account(accountId: Int64, botId: Int64) -> String {
        return Self.account(accountId: accountId, botId: botId, testingEnvironment: testingEnvironment)
    }

    private func legacyPending(accountId: Int64, botId: Int64) -> Bool? {
        let found = verified.contains(service: Self.legacyService, account: "bot_id_\(botId)", store: .legacy)
        guard found != false else { return false }
        do {
            return try secrets.read(service: Self.migrationService, account: account(accountId: accountId, botId: botId)) == nil ? found : false
        } catch {
            return nil
        }
    }

    package func saved(accountId: Int64, botId: Int64) -> WebAppBiometricTokenState.Saved {
        let account = account(accountId: accountId, botId: botId)
        if let saved = state.value(account) { return saved }
        let scoped = verified.contains(service: Self.service, account: account, store: .current)
        let legacyPending = legacyPending(accountId: accountId, botId: botId)
        let saved = WebAppBiometricTokenState.Saved(scoped: scoped ?? false, legacyPending: legacyPending ?? false)
        guard scoped != nil, legacyPending != nil else { return saved }
        return state.insertIfAbsent(saved, account: account)
    }

    package func tokenSaved(accountId: Int64, botId: Int64, legacyOwner: Bool) -> Bool {
        let saved = saved(accountId: accountId, botId: botId)
        return saved.scoped || (saved.legacyPending && legacyOwner)
    }

    package func read(accountId: Int64, botId: Int64, accessGranted: Bool, reason: String? = nil) throws -> Data? {
        guard accessGranted else { throw PlatformSecretsError.failed }
        return try verified.makeReader(reason: reason).read(service: Self.service, account: account(accountId: accountId, botId: botId), store: .current)
    }

    package func set(_ token: Data?, accountId: Int64, botId: Int64, accessGranted: Bool, isCurrent: () -> Bool = { true }) throws {
        guard accessGranted else { throw PlatformSecretsError.failed }
        if let token, token.count > 1024 { throw PlatformSecretsError.failed }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard isCurrent() else { throw PlatformSecretsError.cancelled }
        try write(token, account: account(accountId: accountId, botId: botId))
    }

    private func write(_ token: Data?, account: String) throws {
        state.set(nil, account: account)
        guard let token else {
            try markLegacyHandled(account: account)
            try verified.remove(service: Self.service, account: account)
            state.set(.init(scoped: false, legacyPending: false), account: account)
            return
        }
        try verified.save(token, service: Self.service, account: account)
        try markLegacyHandled(account: account)
        state.set(.init(scoped: true, legacyPending: false), account: account)
    }

    package func importLegacy(accountId: Int64, botId: Int64, reason: String, accessGranted: Bool, userConfirmed: Bool, isCurrent: () -> Bool = { true }) throws -> Data {
        guard accessGranted, userConfirmed else { throw PlatformSecretsError.failed }
        let account = account(accountId: accountId, botId: botId)
        let reader = verified.makeReader(reason: reason)
        if let current = try reader.read(service: Self.service, account: account, store: .current) {
            return current
        }
        guard let token = try reader.read(service: Self.legacyService, account: "bot_id_\(botId)", store: .legacy) else {
            throw PlatformSecretsError.failed
        }
        reader.stopAsking()
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard isCurrent() else { throw PlatformSecretsError.cancelled }
        if let current = try reader.read(service: Self.service, account: account, store: .current) {
            return current
        }
        try write(token, account: account)
        guard try reader.read(service: Self.service, account: account, store: .current) == token else {
            throw PlatformSecretsError.failed
        }
        return token
    }

    private func markLegacyHandled(account: String) throws {
        do {
            try secrets.add(Data([1]), service: Self.migrationService, account: account)
        } catch PlatformSecretsError.duplicate {}
    }
}
