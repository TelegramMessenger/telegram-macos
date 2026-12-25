import Foundation

public enum PlatformSecretsError: Error, Hashable {
    case unavailable, cancelled, duplicate, failed
}

public protocol PlatformSecrets: AnyObject {
    func services(prefix: String) throws -> [String]
    func accounts(service: String) throws -> [String]
    func read(service: String, account: String) throws -> Data?
    func add(_ secret: Data, service: String, account: String) throws
    func replace(_ secret: Data, service: String, account: String) throws -> Bool
    func remove(service: String, account: String) throws
}

public final class UnavailableSecrets: PlatformSecrets {
    public init() {}

    public func services(prefix: String) throws -> [String] { throw PlatformSecretsError.unavailable }
    public func accounts(service: String) throws -> [String] { throw PlatformSecretsError.unavailable }
    public func read(service: String, account: String) throws -> Data? { throw PlatformSecretsError.unavailable }
    public func add(_ secret: Data, service: String, account: String) throws { throw PlatformSecretsError.unavailable }
    public func replace(_ secret: Data, service: String, account: String) throws -> Bool { throw PlatformSecretsError.unavailable }
    public func remove(service: String, account: String) throws { throw PlatformSecretsError.unavailable }
}

public extension PlatformSecrets {
    func removeAll(servicePrefix prefix: String) throws {
        for service in try services(prefix: prefix) {
            for account in try accounts(service: service) {
                try remove(service: service, account: account)
            }
        }
        guard try services(prefix: prefix).isEmpty else { throw PlatformSecretsError.failed }
    }

    func save(_ secret: Data, service: String, account: String) throws {
        let previous = try read(service: service, account: account)
        var failure = PlatformSecretsError.failed
        do {
            if try !replace(secret, service: service, account: account) {
                try add(secret, service: service, account: account)
            }
        } catch let error as PlatformSecretsError where error == .failed || error == .unavailable {
            failure = error
        }
        let stored = try? read(service: service, account: account)
        guard stored != secret else { return }
        if let previous, stored != previous { _ = try? replace(previous, service: service, account: account) }
        throw failure
    }
}

public extension PlatformServicing {
    var secrets: PlatformSecrets { UnavailableSecrets() }
}
