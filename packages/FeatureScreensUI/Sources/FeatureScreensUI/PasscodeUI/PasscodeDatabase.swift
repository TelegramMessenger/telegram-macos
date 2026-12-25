import BuildConfig
import SwiftSignalKit

public func passcodeCredentialOperation(_ completion: @escaping PasscodeCredentialSyncCompletion, _ operation: @escaping () throws -> Void) {
    Queue.concurrentDefaultQueue().async {
        let result: Result<Void, PasscodeCredentialSyncError>
        do {
            try operation()
            result = .success(())
        } catch let error as PasscodeCredentialSyncError {
            result = .failure(error)
        } catch {
            result = .failure(.failed)
        }
        Queue.mainQueue().async {
            completion(result)
        }
    }
}

public func updateDatabasePasscode(rootPath: String?, current: String?, code: String, requestingRotation: Bool = false, credentialUpdate: ((String) throws -> Void)? = nil) throws {
    guard let rootPath else { throw PasscodeCredentialSyncError.failed }
    let encryption = AppEncryptionParameters(path: rootPath)
    encryption.applyPasscode(current ?? AppEncryptionParameters.defaultKey())
    guard encryption.decrypt() != nil else { throw PasscodeCredentialSyncError.invalidCode }
    if let credentialUpdate {
        var failure: Error?
        let committed = encryption.change(code, requestingRotation: requestingRotation, credentialUpdate: { identifier in
            do {
                try credentialUpdate(identifier)
                return true
            } catch {
                failure = error
                return false
            }
        })
        guard committed else {
            if encryption.hasPendingChange() { throw PasscodeCredentialSyncError.recoveryRequired }
            throw failure ?? PasscodeCredentialSyncError.failed
        }
    } else {
        guard encryption.change(code) else { throw PasscodeCredentialSyncError.failed }
    }
}

public extension PasscodeCredentialHooks {
    static func database(rootPath: @escaping () -> String?, encryption: @escaping () -> AppEncryptionParameters?) -> PasscodeCredentialHooks {
        var hooks = PasscodeCredentialHooks()
        func update(current: String?, code: String) throws {
            guard code != AppEncryptionParameters.defaultKey() else { throw PasscodeCredentialSyncError.invalidCode }
            try updateDatabasePasscode(rootPath: rootPath(), current: current, code: code)
        }
        hooks.passcodeInstalled = { code, completion in passcodeCredentialOperation(completion) { try update(current: nil, code: code) } }
        hooks.passcodeChanged = { current, code, completion in passcodeCredentialOperation(completion) { try update(current: current, code: code) } }
        hooks.passcodeDisabled = { current, completion in
            passcodeCredentialOperation(completion) { try updateDatabasePasscode(rootPath: rootPath(), current: current, code: AppEncryptionParameters.defaultKey()) }
        }
        hooks.passcodeUnlocked = { code, verified in
            guard let encryption = encryption(), !encryption.adoptCredentials(from: verified) else { return }
            Queue.concurrentDefaultQueue().async {
                if encryption.hasPasscode() { encryption.applyPasscode(code) }
            }
        }
        return hooks
    }
}
