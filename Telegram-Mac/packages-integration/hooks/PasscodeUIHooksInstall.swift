import Foundation
import SwiftSignalKit
import FeatureScreensUI
import PasscodeCore
import WalletContext
import BuildConfig
import ApiCredentials
import LocalAuthentication

func passcodeCredentialKind(for code: String) -> PasscodeKind {
    let normalized = PasscodeKind.digits4.normalize(code)
    guard normalized.allSatisfy({ $0.isASCII && $0.isNumber }) else { return .alphanumeric }
    return [4: .digits4, 6: .digits6][normalized.count] ?? .alphanumeric
}

private func passcodeRootPath() -> String? {
    return ApiEnvironment.containerURL?.path
}

@available(macOS 10.15, *)
func syncPasscodeCredential(code: String, rootPath: String) {
    let encryption = AppEncryptionParameters(path: rootPath)
    encryption.applyPasscode(code)
    syncPasscodeCredential(code: code, verified: encryption)
}

@available(macOS 10.15, *)
func authenticateWalletBiometricsPrompt(namespace: String, lifetime: PasscodeSession.Lifetime, reason: String, completion: @escaping (PasscodeSession?) -> Void) {
    let laContext = LAContext()
    laContext.localizedReason = reason
    laContext.localizedFallbackTitle = ""
    laContext.touchIDAuthenticationAllowableReuseDuration = 0
    laContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
        Queue.concurrentDefaultQueue().async {
            let value = success ? try? authenticateWalletBiometrics(namespace: namespace, lifetime: lifetime, context: laContext) : nil
            laContext.invalidate()
            completion(value)
        }
    }
}

@available(macOS 10.15, *)
func syncPasscodeCredential(code: String, verified encryption: AppEncryptionParameters) {
    guard encryption.hasPasscode(), encryption.decrypt() != nil else {
        return
    }
    try? adoptPasscodeCredential(code: code)
}

@available(macOS 10.15, *)
func adoptPasscodeCredential(code: String, isNewPasscode: Bool = false) throws {
    let store = PasscodeCredentialStore.shared
    switch try store.managedReference() {
    case .none where !isNewPasscode:
        _ = try store.migrateLegacy(code: code, kind: passcodeCredentialKind(for: code))
    case .none, .some(.none):
        _ = try store.setPasscode(code, kind: passcodeCredentialKind(for: code), session: nil)
    case .some(.some):
        break
    }
    UserDefaults.standard.set(true, forKey: walletPasscodeCredentialManagedKey)
}

private func databaseEncryption(acceptingPasscode code: String) -> AppEncryptionParameters? {
    guard let rootPath = passcodeRootPath(), code != AppEncryptionParameters.defaultKey() else {
        return nil
    }
    let encryption = AppEncryptionParameters(path: rootPath)
    guard encryption.hasPasscode() else {
        return nil
    }
    encryption.applyPasscode(code)
    return encryption.decrypt() != nil ? encryption : nil
}

@available(macOS 10.15, *)
private func passcodeSettingsSession(code: String) throws -> PasscodeSession {
    let database = databaseEncryption(acceptingPasscode: code)
    if database != nil {
        try? adoptPasscodeCredential(code: code)
    }
    do {
        return try PasscodeCredentialStore.shared.verify(code, scope: .settings)
    } catch PasscodeError.invalidCode where database != nil {
        if database?.hasPendingChange() == true {
            throw PasscodeCredentialSyncError.recoveryRequired
        }
        throw PasscodeCredentialSyncError.walletPasscodeMismatch
    }
}

@available(macOS 10.15, *)
private func resetDesynchronizedWalletProtection(current: String?) throws {
    guard let rootPath = passcodeRootPath() else { throw PasscodeCredentialSyncError.failed }
    if let current {
        guard let database = databaseEncryption(acceptingPasscode: current) else { throw PasscodeCredentialSyncError.invalidCode }
        guard !database.hasPendingChange() else { throw PasscodeCredentialSyncError.recoveryRequired }
        do {
            try PasscodeCredentialStore.shared.verify(current, scope: .settings).invalidate()
            return
        } catch PasscodeError.invalidCode, PasscodeError.cooldown {
        } catch {
            throw PasscodeCredentialSyncError.failed
        }
    } else {
        let encryption = AppEncryptionParameters(path: rootPath)
        let isProtected = encryption.hasPasscode()
        guard !encryption.hasPendingChange() else { throw PasscodeCredentialSyncError.recoveryRequired }
        guard !isProtected, encryption.decrypt() != nil else { throw PasscodeCredentialSyncError.failed }
    }
    guard try PasscodeCredentialStore.shared.protectionSettings().passcode != nil else {
        return
    }
    try resetWalletLocalSecrets()
}

private func walletCredentialOperation(_ completion: @escaping PasscodeCredentialSyncCompletion, _ operation: @escaping () throws -> Void) {
    passcodeCredentialOperation(completion) {
        do {
            try operation()
        } catch PasscodeError.invalidCode {
            throw PasscodeCredentialSyncError.invalidCode
        } catch let PasscodeError.cooldown(seconds) {
            throw PasscodeCredentialSyncError.cooldown(seconds)
        }
    }
}

func installPasscodeUIHooks() {
    var hooks = PasscodeCredentialHooks.database(rootPath: passcodeRootPath, encryption: { appDelegate?.appEncryption })
    guard #available(macOS 10.15, *) else { return PasscodeCredentialHooks.install(hooks) }
    hooks.passcodeInstalled = { code, completion in
        walletCredentialOperation(completion) {
            guard code != AppEncryptionParameters.defaultKey() else { throw PasscodeCredentialSyncError.invalidCode }
            try updateDatabasePasscode(rootPath: passcodeRootPath(), current: nil, code: code, requestingRotation: true) { identifier in
                do {
                    _ = try PasscodeCredentialStore.shared.setPasscode(code, kind: passcodeCredentialKind(for: code), session: nil, databaseTransactionId: identifier)
                } catch PasscodeError.authenticationRequired {
                    throw PasscodeCredentialSyncError.walletPasscodeWithoutDatabasePasscode
                }
            }
            UserDefaults.standard.set(true, forKey: walletPasscodeCredentialManagedKey)
        }
    }
    hooks.passcodeChanged = { current, code, completion in
        walletCredentialOperation(completion) {
            guard code != AppEncryptionParameters.defaultKey() else { throw PasscodeCredentialSyncError.invalidCode }
            let session = try passcodeSettingsSession(code: current)
            defer { session.invalidate() }
            try updateDatabasePasscode(rootPath: passcodeRootPath(), current: current, code: code, requestingRotation: true) { identifier in
                _ = try PasscodeCredentialStore.shared.setPasscode(code, kind: passcodeCredentialKind(for: code), session: session, databaseTransactionId: identifier)
            }
        }
    }
    hooks.passcodeDisabled = { current, completion in
        walletCredentialOperation(completion) {
            let session = try passcodeSettingsSession(code: current)
            defer { session.invalidate() }
            try updateDatabasePasscode(rootPath: passcodeRootPath(), current: current, code: AppEncryptionParameters.defaultKey()) { identifier in
                try PasscodeCredentialStore.shared.disablePasscode(session: session, databaseTransactionId: identifier)
            }
        }
    }
    hooks.resetWalletProtection = { current, completion in
        walletCredentialOperation(completion) {
            try resetDesynchronizedWalletProtection(current: current)
        }
    }
    hooks.passcodeMigrated = { code, migrated in
        Queue.concurrentDefaultQueue().async {
            syncPasscodeCredential(code: code, verified: migrated)
        }
    }
    let unlocked = hooks.passcodeUnlocked
    hooks.passcodeUnlocked = { code, verified in
        unlocked(code, verified)
        Queue.concurrentDefaultQueue().async {
            syncPasscodeCredential(code: code, verified: verified)
        }
    }
    hooks.walletProtection = {
        return (Signal<Void, NoError>.single(Void()) |> then(PasscodeCredentialStore.shared.changes)) |> mapToSignal { _ -> Signal<PasscodeWalletProtection?, NoError> in
            return Signal { subscriber in
                let settings = try? walletProtectionSettings()
                subscriber.putNext(settings.map { PasscodeWalletProtection(enabled: $0.enabled, biometricsEnabled: $0.biometricsEnabled) })
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(Queue.concurrentDefaultQueue())
        }
    }
    hooks.setWalletProtection = { enabled, code, completion in
        walletCredentialOperation(completion) {
            let session = try passcodeSettingsSession(code: code)
            defer { session.invalidate() }
            try setWalletProtectionEnabled(enabled, session: session)
        }
    }
    hooks.setWalletBiometrics = { enabled, code, completion in
        walletCredentialOperation(completion) {
            let session = try passcodeSettingsSession(code: code)
            let laContext = LAContext()
            laContext.localizedReason = L.wallet.biometricsEnableReason
            laContext.localizedFallbackTitle = ""
            laContext.touchIDAuthenticationAllowableReuseDuration = 0
            defer {
                laContext.invalidate()
                session.invalidate()
            }
            try setWalletBiometricsEnabled(enabled, session: session, context: laContext)
        }
    }
    PasscodeCredentialHooks.install(hooks)
}
