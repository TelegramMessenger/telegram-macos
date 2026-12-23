import Foundation

public enum PlatformSecretsError: Error, Hashable {
    case unavailable, cancelled, duplicate, failed
}

public protocol PlatformSecrets: AnyObject {
    func accounts(service: String) throws -> [String]
    func read(service: String, account: String) throws -> Data?
    func add(_ secret: Data, service: String, account: String) throws
    func replace(_ secret: Data, service: String, account: String) throws -> Bool
    func remove(service: String, account: String) throws
}

public final class UnavailableSecrets: PlatformSecrets {
    public init() {}

    public func accounts(service: String) throws -> [String] { throw PlatformSecretsError.unavailable }
    public func read(service: String, account: String) throws -> Data? { throw PlatformSecretsError.unavailable }
    public func add(_ secret: Data, service: String, account: String) throws { throw PlatformSecretsError.unavailable }
    public func replace(_ secret: Data, service: String, account: String) throws -> Bool { throw PlatformSecretsError.unavailable }
    public func remove(service: String, account: String) throws { throw PlatformSecretsError.unavailable }
}

public extension PlatformServicing {
    var secrets: PlatformSecrets { UnavailableSecrets() }
}
