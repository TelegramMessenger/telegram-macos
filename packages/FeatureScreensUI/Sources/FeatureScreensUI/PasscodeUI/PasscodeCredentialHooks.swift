import SwiftSignalKit
import BuildConfig

public enum PasscodeCredentialSyncError: Error, Equatable {
    case invalidCode
    case cooldown(Int)
    case failed, recoveryRequired, walletPasscodeWithoutDatabasePasscode, walletPasscodeMismatch
    public var requiresWalletProtectionReset: Bool {
        switch self {
        case .walletPasscodeWithoutDatabasePasscode, .walletPasscodeMismatch: return true
        default: return false
        }
    }
}

public struct PasscodeWalletProtection: Equatable {
    public let enabled, biometricsEnabled: Bool
    public init(enabled: Bool, biometricsEnabled: Bool) { (self.enabled, self.biometricsEnabled) = (enabled, biometricsEnabled) }
}

public typealias PasscodeCredentialSyncCompletion = (Result<Void, PasscodeCredentialSyncError>) -> Void

public struct PasscodeCredentialHooks {
    public var passcodeInstalled: (String, @escaping PasscodeCredentialSyncCompletion) -> Void = { _, completion in completion(.failure(.failed)) }
    public var passcodeChanged: (String, String, @escaping PasscodeCredentialSyncCompletion) -> Void = { _, _, completion in completion(.failure(.failed)) }
    public var passcodeDisabled: (String, @escaping PasscodeCredentialSyncCompletion) -> Void = { _, completion in completion(.failure(.failed)) }
    public var passcodeUnlocked: (String, AppEncryptionParameters) -> Void = { _, _ in }
    public var passcodeMigrated: (String, AppEncryptionParameters) -> Void = { _, _ in }
    public var resetWalletProtection: (String?, @escaping PasscodeCredentialSyncCompletion) -> Void = { _, completion in completion(.failure(.failed)) }
    public var walletProtection: () -> Signal<PasscodeWalletProtection?, NoError> = { .single(nil) }
    public var setWalletProtection: (Bool, String, @escaping PasscodeCredentialSyncCompletion) -> Void = { _, _, completion in completion(.failure(.failed)) }
    public var setWalletBiometrics: (Bool, String, @escaping PasscodeCredentialSyncCompletion) -> Void = { _, _, completion in completion(.failure(.failed)) }
    public init() {
    }

    func retryAfterWalletProtectionReset(current: String?, operation: @escaping (@escaping PasscodeCredentialSyncCompletion) -> Void, completion: @escaping PasscodeCredentialSyncCompletion) {
        resetWalletProtection(current) { reset in
            guard case .success = reset else { return completion(reset) }
            operation { result in
                if case let .failure(error) = result, error.requiresWalletProtectionReset { completion(.failure(.failed)) } else { completion(result) }
            }
        }
    }

    public private(set) static var shared = PasscodeCredentialHooks()
    public static func install(_ hooks: PasscodeCredentialHooks) { shared = hooks }
}
