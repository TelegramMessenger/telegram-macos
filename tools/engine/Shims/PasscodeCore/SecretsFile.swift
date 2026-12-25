import Foundation
import PlatformServices
import PortableCrypto

public protocol SecretsFileAccess: AnyObject {
    func contents() throws -> Data?
    func save(_ data: Data) throws
    func remove() throws
    func locked<Value>(_ body: () throws -> Value) throws -> Value
}

public final class SecretsFile: PlatformSecrets {
    struct Wrap: Codable {
        static let open = "open"

        var kind: String
        var salt: Data
        var secret: Data?
        var hash: PasscodeHash?
        var key: Data
    }

    struct Envelope: Codable {
        static let version = 1

        var version = Self.version
        var wrap: Wrap
        var items: Data
    }

    private typealias Items = [Data: [Data: Data]]
    private static let itemsContext = "org.telegram.secrets.items.v1"

    private let file: SecretsFileAccess
    private let lock = NSLock()

    public init(file: SecretsFileAccess) {
        self.file = file
    }

    public func erase() throws {
        try self.exclusively {
            try self.file.remove()
            guard try self.file.contents() == nil else {
                throw PlatformSecretsError.failed
            }
        }
    }

    public func services(prefix: String) throws -> [String] {
        return try self.reading { Self.names($0.keys.filter { $0.starts(with: prefix.utf8) }) }
    }

    public func accounts(service: String) throws -> [String] {
        return try self.reading { Self.names(($0[Data(service.utf8)] ?? [:]).keys) }
    }

    public func read(service: String, account: String) throws -> Data? {
        return try self.reading { $0[Data(service.utf8)]?[Data(account.utf8)] }
    }

    public func add(_ secret: Data, service: String, account: String) throws {
        let (service, account) = (Data(service.utf8), Data(account.utf8))
        try self.changing { items in
            guard items[service]?[account] == nil else {
                throw PlatformSecretsError.duplicate
            }
            items[service, default: [:]][account] = secret
            return true
        }
    }

    public func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        let (service, account) = (Data(service.utf8), Data(account.utf8))
        return try self.changing { items in
            guard items[service]?[account] != nil else {
                return false
            }
            items[service]?[account] = secret
            return true
        }
    }

    public func remove(service: String, account: String) throws {
        let (service, account) = (Data(service.utf8), Data(account.utf8))
        try self.changing { items in
            guard items[service]?.removeValue(forKey: account) != nil else {
                return false
            }
            if items[service]?.isEmpty == true {
                items[service] = nil
            }
            return true
        }
    }

    private func reading<Value>(_ body: (Items) throws -> Value) throws -> Value {
        return try self.exclusively {
            guard let data = try self.file.contents() else {
                return try body([:])
            }
            return try body(Self.open(data).items)
        }
    }

    @discardableResult
    private func changing(_ body: (inout Items) throws -> Bool) throws -> Bool {
        return try self.exclusively {
            let previous = try self.file.contents()
            var (wrap, key, items) = try previous.map(Self.open) ?? Self.create()
            defer {
                key.resetBytes(in: 0 ..< key.count)
            }
            guard try body(&items) else {
                return false
            }
            let changed = try Self.seal(items, wrap: wrap, key: key)
            var failure: Error = PlatformSecretsError.failed
            do {
                try self.file.save(changed)
            } catch {
                failure = error
            }
            guard try self.file.contents() == changed else {
                throw failure
            }
            return true
        }
    }

    private func exclusively<Value>(_ body: () throws -> Value) throws -> Value {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        do {
            return try self.file.locked(body)
        } catch let error as PlatformSecretsError {
            throw error
        } catch {
            throw PlatformSecretsError.failed
        }
    }

    private static func names<Names: Sequence>(_ names: Names) -> [String] where Names.Element == Data {
        return names.map { String(decoding: $0, as: UTF8.self) }.sorted()
    }

    private static func context(_ wrap: Wrap) -> String {
        return "org.telegram.secrets.key.v1:\(wrap.kind)"
    }

    private static func outerKey(_ wrap: Wrap) throws -> Data {
        guard wrap.kind == Wrap.open, wrap.hash == nil, let secret = wrap.secret, secret.count == 32, wrap.salt.count == 32 else {
            throw PlatformSecretsError.failed
        }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: wrap.salt, info: Data(self.context(wrap).utf8), outputByteCount: 32).data
    }

    private static func create() throws -> (wrap: Wrap, key: Data, items: Items) {
        let key = try PasscodeCrypto.random(32)
        var wrap = Wrap(kind: Wrap.open, salt: try PasscodeCrypto.random(32), secret: try PasscodeCrypto.random(32), key: Data())
        var outer = try self.outerKey(wrap)
        defer {
            outer.resetBytes(in: 0 ..< outer.count)
        }
        wrap.key = try PasscodeCrypto.seal(key, key: outer, context: self.context(wrap))
        return (wrap, key, [:])
    }

    private static func open(_ data: Data) throws -> (wrap: Wrap, key: Data, items: Items) {
        let envelope = try PropertyListDecoder().decode(Envelope.self, from: data)
        guard envelope.version == Envelope.version else {
            throw PlatformSecretsError.failed
        }
        var outer = try self.outerKey(envelope.wrap)
        defer {
            outer.resetBytes(in: 0 ..< outer.count)
        }
        let key = try PasscodeCrypto.open(envelope.wrap.key, key: outer, context: self.context(envelope.wrap))
        guard key.count == 32 else {
            throw PlatformSecretsError.failed
        }
        var items = try PasscodeCrypto.open(envelope.items, key: key, context: self.itemsContext)
        defer {
            items.resetBytes(in: 0 ..< items.count)
        }
        return (envelope.wrap, key, try PropertyListDecoder().decode(Items.self, from: items))
    }

    private static func seal(_ items: Items, wrap: Wrap, key: Data) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        var plain = try encoder.encode(items)
        defer {
            plain.resetBytes(in: 0 ..< plain.count)
        }
        return try encoder.encode(Envelope(wrap: wrap, items: PasscodeCrypto.seal(plain, key: key, context: self.itemsContext)))
    }
}
