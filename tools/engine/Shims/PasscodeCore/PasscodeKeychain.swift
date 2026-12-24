import Foundation
import LocalAuthentication
import PlatformServices

public enum PasscodeKeychainScope {
    public static let legacyPasscodeService = "org.telegram.passcode.v1"

    public static func service(_ service: String, environment: PasscodeEnvironment = .shared) -> String {
        guard let scope = environment.keychainScope else {
            return service
        }
        return "org.telegram.scoped." + scope + "/" + service
    }
}

public extension PasscodeError {
    init(_ error: PlatformSecretsError) {
        switch error {
        case .unavailable:
            self = .unavailable
        case .cancelled:
            self = .cancelled
        case .duplicate:
            self = .keychain(-25299)
        case .failed:
            self = .keychain(-1)
        }
    }
}

final class PasscodeKeychain: PasscodeStorage {
    private let environment: PasscodeEnvironment
    private let secrets: () -> PlatformSecrets

    init(environment: PasscodeEnvironment = .shared, secrets: @escaping () -> PlatformSecrets = { Platform.current.secrets }) {
        self.environment = environment
        self.secrets = secrets
    }

    func read(_ account: String, context: LAContext? = nil) throws -> Data? {
        guard !Self.isBiometric(account) else {
            throw PasscodeError.biometricsUnavailable
        }
        return try self.perform { secrets, service in
            try secrets.read(service: service, account: account)
        }
    }

    func write(_ data: Data, account: String, biometric: Bool = false) throws {
        guard !biometric, !Self.isBiometric(account) else {
            throw PasscodeError.biometricsUnavailable
        }
        try self.perform { secrets, service in
            if try !secrets.replace(data, service: service, account: account) {
                try secrets.add(data, service: service, account: account)
            }
        }
    }

    func remove(_ account: String) throws {
        guard !Self.isBiometric(account) else {
            return
        }
        try self.perform { secrets, service in
            try secrets.remove(service: service, account: account)
        }
    }

    private static func isBiometric(_ account: String) -> Bool {
        return account.hasPrefix("biometric.")
    }

    private func perform<Value>(_ body: (PlatformSecrets, String) throws -> Value) throws -> Value {
        do {
            return try body(self.secrets(), PasscodeKeychainScope.service(PasscodeKeychainScope.legacyPasscodeService, environment: self.environment))
        } catch let error as PlatformSecretsError {
            throw PasscodeError(error)
        }
    }
}
