import ClientNative
import Foundation

public enum ClientSeal {
    static let overhead = 69
    static let passcodeKind: UInt8 = 1

    static func seal(_ data: Data, passcode: String, rounds: UInt32) -> Data? { rounds == 0 ? nil : make(data, bytes(passcode), rounds) }

    static func open(_ record: Data, passcode: String) -> Data? { read(record, bytes(passcode), isPasscode: true) }

    public static func seal(_ data: Data, key: Data) -> Data? { make(data, [UInt8](key), 0) }

    public static func open(_ record: Data, key: Data) -> Data? { read(record, [UInt8](key), isPasscode: false) }

    private static func bytes(_ passcode: String) -> [UInt8] { [UInt8](passcode.precomposedStringWithCanonicalMapping.utf8) }

    private static func make(_ data: Data, _ secret: [UInt8], _ rounds: UInt32) -> Data? {
        var record = [UInt8](repeating: 0, count: data.count + overhead)
        guard !secret.isEmpty, client_vault_seal(secret, secret.count, rounds, [UInt8](data), data.count, &record, record.count) else { return nil }
        return Data(record)
    }

    private static func read(_ record: Data, _ secret: [UInt8], isPasscode: Bool) -> Data? {
        guard !secret.isEmpty, record.count >= overhead else { return nil }
        var data = [UInt8](repeating: 0, count: record.count - overhead)
        guard client_vault_open(secret, secret.count, isPasscode, [UInt8](record), record.count, &data, data.count) else { return nil }
        return Data(data)
    }
}
