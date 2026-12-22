import ClientPlatform
import Foundation
import Postbox
import TelegramCore

struct ClientStorageKey: Codable {
    let key: Data
    let salt: Data

    static func load(root: String) throws -> ClientStorageKey {
        let url = URL(fileURLWithPath: root).appendingPathComponent("storage.key")
        if FileManager.default.fileExists(atPath: url.path) {
            let stored = try opened(Data(contentsOf: url))
            return try JSONDecoder().decode(ClientStorageKey.self, from: stored)
        }
        let made = ClientStorageKey(key: ClientStorageKey.random(32), salt: ClientStorageKey.random(16))
        try protected(JSONEncoder().encode(made)).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return made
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
