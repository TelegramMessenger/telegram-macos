import ClientPlatform
import Foundation
import PlatformServices
import Postbox
import TelegramCore

struct ClientStorageKey: Codable, Equatable {
    let key: Data
    let salt: Data

    static let service = "org.telegram.portable.storage"

    private struct Kept: Codable {
        let account: String
    }

    static func load(root: String, secrets: PlatformSecrets? = nil, warn: (String) -> Void = { _ in }) throws -> ClientStorageKey {
        let url = URL(fileURLWithPath: root).appendingPathComponent("storage.key")
        guard FileManager.default.fileExists(atPath: url.path) else {
            let made = ClientStorageKey(key: ClientStorageKey.random(32), salt: ClientStorageKey.random(16))
            do {
                if let secrets {
                    try made.keep(in: secrets, url: url)
                    return made
                }
            } catch PlatformSecretsError.cancelled {
                throw ClientSessionError("the system keyring is locked, unlock it and start again")
            } catch {
                warn("The system keyring can't keep the storage key (\(error)), so \(url.path) holds it unprotected")
            }
            try write(made, to: url)
            return made
        }
        let stored = try opened(Data(contentsOf: url))
        if let kept = try? JSONDecoder().decode(Kept.self, from: stored) {
            return try read(kept.account, from: secrets, root: root)
        }
        let key = try JSONDecoder().decode(ClientStorageKey.self, from: stored)
        do {
            if let secrets, key.parameters != nil {
                try key.keep(in: secrets, url: url)
            }
        } catch {
            warn("The storage key stays unprotected in \(url.path), the system keyring didn't take it (\(error))")
        }
        return key
    }

    private static func read(_ account: String, from secrets: PlatformSecrets?, root: String) throws -> ClientStorageKey {
        let found: Data?
        do {
            found = try (secrets ?? UnavailableSecrets()).read(service: service, account: account)
        } catch PlatformSecretsError.cancelled {
            throw ClientSessionError("the system keyring is locked, unlock it and start again")
        } catch {
            throw ClientSessionError("the storage key of \(root) is in the system keyring, which doesn't answer")
        }
        guard let found else {
            throw ClientSessionError("the system keyring no longer has the storage key of \(root)")
        }
        return try JSONDecoder().decode(ClientStorageKey.self, from: found)
    }

    private func keep(in secrets: PlatformSecrets, url: URL) throws {
        let account = UUID().uuidString, secret = try JSONEncoder().encode(self)
        try secrets.add(secret, service: Self.service, account: account)
        do {
            guard try secrets.read(service: Self.service, account: account) == secret else {
                throw PlatformSecretsError.failed
            }
            try Self.write(Kept(account: account), to: url)
        } catch {
            try? secrets.remove(service: Self.service, account: account)
            throw error
        }
    }

    private static func write(_ value: some Encodable, to url: URL) throws {
        try protected(JSONEncoder().encode(value)).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func protected(_ data: Data) throws -> Data {
        var result = [UInt8](repeating: 0, count: data.count + 1024)
        let count = client_protect([UInt8](data), Int32(data.count), &result, Int32(result.count))
        guard count > 0 else {
            throw ClientSessionError("the storage key could not be protected")
        }
        return Data(result.prefix(Int(count)))
    }

    private static func opened(_ data: Data) throws -> Data {
        var result = [UInt8](repeating: 0, count: data.count + 1024)
        let count = client_unprotect([UInt8](data), Int32(data.count), &result, Int32(result.count))
        guard count > 0 else {
            throw ClientSessionError("the storage key belongs to another user or is damaged")
        }
        return Data(result.prefix(Int(count)))
    }

    private static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
    }

    var parameters: ValueBoxEncryptionParameters? {
        guard let key = ValueBoxEncryptionParameters.Key(data: self.key), let salt = ValueBoxEncryptionParameters.Salt(data: self.salt) else {
            return nil
        }
        return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: key, salt: salt)
    }
}
