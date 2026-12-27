import ClientNative
import Dispatch
import Foundation
import PlatformServices

public final class MTGzip {
    private static func take(_ bytes: OpaquePointer?) -> Data? {
        guard let bytes = bytes else {
            return nil
        }
        var result = [UInt8](repeating: 0, count: pc_bytes_length(bytes))
        pc_bytes_take(bytes, &result, result.count)
        return Data(result)
    }

    public static func decompress(_ data: Data) -> Data? {
        return data.isEmpty ? nil : self.take(pc_gzip_decompress([UInt8](data), data.count, 32 * 1024 * 1024))
    }

    public static func compress(_ data: Data) -> Data? {
        return data.isEmpty ? data : self.take(pc_gzip_compress([UInt8](data), data.count))
    }
}

public protocol MTKeychain: AnyObject {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!)
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]?
    func number(forKey aKey: String!, group: String!) -> NSNumber?
    func removeObject(forKey aKey: String!, group: String!)
}

private let archivedClasses: [(String, AnyClass)] = [
    ("MTDatacenterAddress", MTDatacenterAddress.self),
    ("MTDatacenterAddressSet", MTDatacenterAddressSet.self),
    ("MTDatacenterAuthKey", MTDatacenterAuthKey.self),
    ("MTDatacenterAuthInfo", MTDatacenterAuthInfo.self),
    ("MTDatacenterSaltInfo", MTDatacenterSaltInfo.self),
    ("MTProxySecretType0", MTProxySecretType0.self),
    ("MTProxySecretType1", MTProxySecretType1.self),
    ("MTProxySecretType2", MTProxySecretType2.self),
]

public final class MTDeprecated {
    private static let registered: Void = {
        for (name, type) in archivedClasses {
            NSKeyedArchiver.setClassName(name, for: type)
            NSKeyedUnarchiver.setClass(type, forClassName: name)
        }
    }()

    public static func perform(objCTry block: () -> Void) {
        _ = self.registered
        block()
    }

    public static func unarchiveDeprecated(with data: Data) -> Any? {
        _ = self.registered
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        unarchiver.requiresSecureCoding = false
        unarchiver.decodingFailurePolicy = .setErrorAndReturn
        defer {
            unarchiver.finishDecoding()
        }
        return unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
    }
}

private final class LogState {
    static let shared = LogState()

    private let lock = NSLock()
    private var enabled = false
    private var function: ((String) -> Void)?

    func with<T>(_ body: (LogState) -> T) -> T {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return body(self)
    }

    var isEnabled: Bool {
        get { return self.with { $0.enabled } }
        set { self.with { $0.enabled = newValue } }
    }

    var log: ((String) -> Void)? {
        get { return self.with { $0.function } }
        set { self.with { $0.function = newValue } }
    }
}

public func MTLogEnabled() -> Bool {
    return LogState.shared.isEnabled
}

public func MTLog(_ text: @autoclosure () -> String) {
    if MTLogEnabled() {
        LogState.shared.log?(text())
    }
}

public func MTLogSetLoggingFunction(_ function: @escaping (String) -> Void) {
    LogState.shared.log = function
}

public func MTLogSetEnabled(_ value: Bool) {
    LogState.shared.isEnabled = value
}

public protocol MTNetworkAvailabilityDelegate: AnyObject {
    func networkAvailabilityChanged(_ networkAvailability: MTNetworkAvailability!, networkIsAvailable: Bool)
}

public final class MTNetworkAvailability {
    public weak var delegate: MTNetworkAvailabilityDelegate?
    private let renewWebProxy: () -> Void
    private var isAvailable = true
    private var address: Data?
    private var observations: [PlatformObservation] = []

    public init!(delegate: MTNetworkAvailabilityDelegate!, renewWebProxy: @escaping () -> Void = pc_web_proxy_renew) {
        self.delegate = delegate
        self.renewWebProxy = renewWebProxy
        let queue = DispatchQueue(label: "org.telegram.network-availability")
        self.observations = [
            Platform.current.network.observePath(on: queue) { [weak self] in self?.follow($0) },
            Platform.current.workspace.observe(.didWake) { [weak self] in queue.async { [weak self] in self?.wake() } },
        ]
    }

    private func wake() {
        if self.isAvailable {
            self.report()
        }
    }

    private func follow(_ path: PlatformNetworkPath) {
        let isAnother = path.address != nil && self.address != nil && path.address != self.address
        self.address = path.address ?? self.address
        if isAnother || self.isAvailable != path.hasWayOut {
            self.isAvailable = path.hasWayOut
            self.report()
        }
    }

    private func report() {
        if self.isAvailable {
            self.renewWebProxy()
        }
        self.delegate?.networkAvailabilityChanged(self, networkIsAvailable: self.isAvailable)
    }
}

public final class MTOutputStream {
    private var bytes = Data()

    public init() {
    }

    public func currentBytes() -> Data! {
        return self.bytes
    }

    public func write(_ value: Int32) {
        self.append(UInt32(bitPattern: value))
    }

    public func writeBytes(_ data: Data!) {
        let data = data ?? Data()
        let start = self.bytes.count
        if data.count >= 254 {
            self.bytes.append(contentsOf: [254, UInt8(truncatingIfNeeded: data.count), UInt8(truncatingIfNeeded: data.count >> 8), UInt8(truncatingIfNeeded: data.count >> 16)])
        } else {
            self.bytes.append(UInt8(data.count))
        }
        self.bytes.append(data)
        self.bytes.append(Data(count: (4 - (self.bytes.count - start) % 4) % 4))
    }

    private func append<T: FixedWidthInteger>(_ value: T) {
        for shift in stride(from: 0, to: T.bitWidth, by: 8) {
            self.bytes.append(UInt8(truncatingIfNeeded: value >> T(shift)))
        }
    }
}

public final class MTQueue: NSObject {
    private static let key = DispatchSpecificKey<ObjectIdentifier>()

    private let queue: DispatchQueue

    public init!(name: String) {
        self.queue = DispatchQueue(label: name)
        super.init()
        self.queue.setSpecific(key: MTQueue.key, value: ObjectIdentifier(self))
    }

    public func nativeQueue() -> DispatchQueue! {
        return self.queue
    }

    public func isCurrentQueue() -> Bool {
        return DispatchQueue.getSpecific(key: MTQueue.key) == ObjectIdentifier(self)
    }

    public func dispatch(onQueue block: @escaping () -> Void, synchronous: Bool = false) {
        if self.isCurrentQueue() {
            block()
        } else if synchronous {
            self.queue.sync(execute: block)
        } else {
            self.queue.async(execute: block)
        }
    }
}

public typealias MTExportAuthorizationResponseParser = (Data?) -> MTExportedAuthorizationData?
public typealias MTRequestDatacenterAddressListParser = (Data?) -> MTDatacenterAddressListData?
public typealias MTRequestNoopParser = (Data?) -> Any?

public protocol MTSerialization: AnyObject {
    func currentLayer() -> UInt
    func parseMessage(_ data: Data!) -> Any!
    func exportAuthorization(_ datacenterId: Int32, data: inout NSData?) -> MTExportAuthorizationResponseParser!
    func importAuthorization(_ authId: Int64, bytes: Data!) -> Data!
    func requestDatacenterAddress(with data: inout NSData?) -> MTRequestDatacenterAddressListParser!
    func requestNoop(_ data: inout NSData?) -> MTRequestNoopParser!
}
