import Foundation
import PlatformServices

public struct SecretServiceItem: Hashable {
    public let path: String
    public let isLocked: Bool

    public init(path: String, isLocked: Bool) {
        self.path = path
        self.isLocked = isLocked
    }
}

public enum SecretServiceStep: Hashable {
    case done(String)
    case prompt(String)
}

public protocol SecretServiceBus: AnyObject {
    func openSession() throws -> String
    func defaultCollection() throws -> String?
    func isLocked(collection: String) throws -> Bool
    func search(attributes: [String: String]) throws -> [SecretServiceItem]
    func attributes(item: String) throws -> [String: String]
    func secret(item: String, session: String) throws -> Data
    func setSecret(_ secret: Data, item: String, session: String) throws
    func create(collection: String, label: String, attributes: [String: String], secret: Data, session: String) throws -> SecretServiceStep
    func unlock(_ objects: [String]) throws -> SecretServiceStep
    func delete(item: String) throws -> SecretServiceStep
    func complete(prompt: String) throws -> Bool
}

public final class SecretServiceSecrets: PlatformSecrets {
    public static let schema = "org.telegram.desktop.Secret"

    private let bus: SecretServiceBus
    private let lock = NSLock()
    private var session: String?

    public init(bus: SecretServiceBus) {
        self.bus = bus
    }

    public func services(prefix: String) throws -> [String] {
        try locked {
            let services = try items([:]).compactMap { try bus.attributes(item: $0.path)["service"] }
            return Set(services.filter { $0.utf8.starts(with: prefix.utf8) }).sorted()
        }
    }

    public func accounts(service: String) throws -> [String] {
        try locked {
            var accounts = Set<String>()
            for item in try items(["service": service]) {
                guard let account = try bus.attributes(item: item.path)["account"] else { continue }
                accounts.insert(account)
            }
            return accounts.sorted()
        }
    }

    public func read(service: String, account: String) throws -> Data? {
        try locked {
            guard let item = try unlockedItem(service: service, account: account) else { return nil }
            return try withSession { try bus.secret(item: item, session: $0) }
        }
    }

    public func add(_ secret: Data, service: String, account: String) throws {
        try locked {
            guard try items(["service": service, "account": account]).isEmpty else { throw PlatformSecretsError.duplicate }
            guard let collection = try bus.defaultCollection() else { throw PlatformSecretsError.unavailable }
            if try bus.isLocked(collection: collection) { try finish(bus.unlock([collection])) }
            let attributes = Self.attributes(["service": service, "account": account])
            try finish(withSession {
                try bus.create(collection: collection, label: "Telegram", attributes: attributes, secret: secret, session: $0)
            })
        }
    }

    public func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try locked {
            guard let item = try unlockedItem(service: service, account: account) else { return false }
            try withSession { try bus.setSecret(secret, item: item, session: $0) }
            return true
        }
    }

    public func remove(service: String, account: String) throws {
        try locked {
            for item in try items(["service": service, "account": account]) {
                if item.isLocked { try finish(bus.unlock([item.path])) }
                try finish(bus.delete(item: item.path))
            }
        }
    }

    private static func attributes(_ values: [String: String]) -> [String: String] {
        values.merging(["xdg:schema": schema]) { value, _ in value }
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        try lock.withLock {
            do {
                return try body()
            } catch let error as PlatformSecretsError {
                throw error
            } catch {
                throw PlatformSecretsError.failed
            }
        }
    }

    private func items(_ values: [String: String]) throws -> [SecretServiceItem] {
        try bus.search(attributes: Self.attributes(values)).sorted { $0.path < $1.path }
    }

    private func unlockedItem(service: String, account: String) throws -> String? {
        let found = try items(["service": service, "account": account])
        guard found.count < 2 else { throw PlatformSecretsError.failed }
        guard let item = found.first else { return nil }
        if item.isLocked { try finish(bus.unlock([item.path])) }
        return item.path
    }

    private func withSession<T>(_ body: (String) throws -> T) throws -> T {
        if let session {
            do {
                return try body(session)
            } catch PlatformSecretsError.cancelled {
                throw PlatformSecretsError.cancelled
            } catch {
                self.session = nil
            }
        }
        let opened = try bus.openSession()
        let result = try body(opened)
        session = opened
        return result
    }

    private func finish(_ step: SecretServiceStep) throws {
        guard case let .prompt(prompt) = step else { return }
        guard try bus.complete(prompt: prompt) else { throw PlatformSecretsError.cancelled }
    }
}
