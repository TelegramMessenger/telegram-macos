import Foundation

public final class DeviceSpecificEncryptionParameters {
    public var key = Data()
    public var salt = Data()
    public var previousKey: Data?
    public var previousSalt: Data?

    public init() {}
}

public enum DatabaseDeviceKeyStatus: Int {
    case available = 0
    case missing = 1
    case unavailable = 2
    case damaged = 3
}

public final class DatabaseDeviceKey {
    public let status: DatabaseDeviceKeyStatus
    public let key: Data?

    private init(status: DatabaseDeviceKeyStatus, key: Data? = nil) {
        self.status = status
        self.key = key
    }

    public static func available(_ key: Data) -> DatabaseDeviceKey { DatabaseDeviceKey(status: .available, key: key) }
    public static func missing() -> DatabaseDeviceKey { DatabaseDeviceKey(status: .missing) }
    public static func unavailable() -> DatabaseDeviceKey { DatabaseDeviceKey(status: .unavailable) }
    public static func damaged() -> DatabaseDeviceKey { DatabaseDeviceKey(status: .damaged) }

    var bytes: [UInt8]? {
        guard status == .available, let key, key.count == DatabaseKeyEnvelope.keyLength else { return nil }
        return [UInt8](key)
    }
}

public enum AppPasscodeState: Int {
    case notSet = 0
    case set = 1
    case unknown = 2
}

public enum AppEncryptionStatus: Int {
    case ok = 0
    case wrongPasscode = 1
    case deviceKeyUnavailable = 2
    case deviceKeyMissing = 3
    case recoveryPending = 4
    case damaged = 5
    case deviceKeyMismatch = 6
    case deviceKeyDamaged = 7
    case databaseUnavailable = 8
}
