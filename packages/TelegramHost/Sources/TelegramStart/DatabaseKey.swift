import BuildConfig
import Foundation
import PlatformServices
import Postbox

enum DatabaseKey {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case damaged, locked, lost, older, passcode

        var description: String {
            switch self {
            case .damaged: "The key of the databases is damaged"
            case .locked: "The system keyring is locked, unlock it and start again"
            case .lost: "The system keyring doesn't have the key of the databases"
            case .older: "This folder belongs to the earlier Telegram client for Linux and Windows, choose another one"
            case .passcode: "The databases are locked with a passcode, and this version can't ask for it yet"
            }
        }
    }

    static let service = "org.telegram.database.device-key.v1"

    static func open(in folder: URL, secrets: PlatformSecrets, warn: (String) -> Void) throws -> (key: AppEncryptionParameters, encryption: ValueBoxEncryptionParameters) {
        let account = try account(in: folder)
        if case PlatformSecretsError.cancelled? = failure(of: { _ = try secrets.read(service: service, account: account) }) { throw Failure.locked }
        AppEncryptionParameters.setDeviceKeyProvider({ _, create in deviceKey(account, secrets: secrets, create: create) }, owner: true)
        let key = AppEncryptionParameters(path: folder.path)
        guard let opened = key.decrypt() else {
            switch key.status() {
            case .deviceKeyUnavailable: throw Failure.locked
            case .deviceKeyMissing, .deviceKeyMismatch: throw Failure.lost
            case .wrongPasscode: throw Failure.passcode
            default: throw Failure.damaged
            }
        }
        guard let value = ValueBoxEncryptionParameters.Key(data: opened.key), let salt = ValueBoxEncryptionParameters.Salt(data: opened.salt) else { throw Failure.damaged }
        if deviceKey(account, secrets: secrets, create: false).status != .available { warn("The system keyring can't keep the key of the databases, so \(folder.path) holds it unprotected") }
        return (key, ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: value, salt: salt))
    }

    private static func account(in folder: URL) throws -> String {
        let file = folder.appendingPathComponent("device-key.id")
        if let name = try? String(contentsOf: file, encoding: .utf8), UUID(uuidString: name) != nil { return name }
        guard !FileManager.default.fileExists(atPath: file.path) else { throw Failure.damaged }
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("storage.key").path) else { throw Failure.older }
        let name = UUID().uuidString
        try Data(name.utf8).write(to: file, options: .atomic)
        return name
    }

    private static func deviceKey(_ account: String, secrets: PlatformSecrets, create: Bool) -> DatabaseDeviceKey {
        do {
            if let key = try secrets.read(service: service, account: account) { return key.count == 32 ? .available(key) : .damaged() }
            guard create else { return .missing() }
            var generator = SystemRandomNumberGenerator()
            let key = Data((0 ..< 32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            try secrets.add(key, service: service, account: account)
            return try secrets.read(service: service, account: account) == key ? .available(key) : .unavailable()
        } catch {
            return .unavailable()
        }
    }

    private static func failure(of work: () throws -> Void) -> Error? {
        do { try work() } catch { return error }
        return nil
    }
}
