import Foundation
import PasscodeCore
import PlatformServices

extension WalletEngineStorageError {
    init(_ error: PlatformSecretsError) {
        switch error {
        case .unavailable:
            self = .keychainStatus(-25291)
        case .cancelled:
            self = .keychainStatus(-128)
        case .duplicate:
            self = .keychainStatus(-25299)
        case .failed:
            self = .keychainStatus(-1)
        }
    }
}

struct WalletSecrets {
    let credentials: PasscodeCredentialStore
    private let secrets: PlatformSecrets

    init(secrets: PlatformSecrets = UnavailableSecrets(), credentials: PasscodeCredentialStore = .shared) {
        self.secrets = secrets
        self.credentials = credentials
    }

    func contains(service: String, account: String) throws -> Bool {
        return try self.perform { try $0.accounts(service: service).contains(account) }
    }

    func read(service: String, account: String) throws -> Data? {
        return try self.perform { try $0.read(service: service, account: account) }
    }

    func write(_ data: Data, service: String, account: String) throws {
        try self.perform { try $0.save(data, service: service, account: account) }
    }

    func remove(service: String, account: String) throws {
        try self.perform { try $0.remove(service: service, account: account) }
    }

    func removeAll(servicePrefix: String) throws {
        do {
            try self.secrets.removeAll(servicePrefix: servicePrefix)
        } catch let error as PlatformSecretsError {
            throw PasscodeError(error)
        }
    }

    private func perform<Value>(_ body: (PlatformSecrets) throws -> Value) throws -> Value {
        do {
            return try body(self.secrets)
        } catch let error as PlatformSecretsError {
            throw WalletEngineStorageError(error)
        }
    }
}
