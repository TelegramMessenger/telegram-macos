import ClientNative
import Dispatch
import Foundation

public let MTGzipDefaultMaxDecompressedLength: UInt = 32 * 1024 * 1024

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
        return self.decompress(data, maxOutputLength: MTGzipDefaultMaxDecompressedLength)
    }

    public static func decompress(_ data: Data, maxOutputLength: UInt) -> Data? {
        return data.isEmpty ? nil : self.take(pc_gzip_decompress([UInt8](data), data.count, Int(maxOutputLength)))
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
    private var shortFunction: ((String) -> Void)?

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

    var shortLog: ((String) -> Void)? {
        get { return self.with { $0.shortFunction } }
        set { self.with { $0.shortFunction = newValue } }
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

public func MTShortLog(_ text: @autoclosure () -> String) {
    LogState.shared.shortLog?(text())
}

public func MTLogSetLoggingFunction(_ function: @escaping (String) -> Void) {
    LogState.shared.log = function
}

public func MTLogSetShortLoggingFunction(_ function: @escaping (String) -> Void) {
    LogState.shared.shortLog = function
}

public func MTLogSetEnabled(_ value: Bool) {
    LogState.shared.isEnabled = value
}

public protocol MTNetworkAvailabilityDelegate: AnyObject {
    func networkAvailabilityChanged(_ networkAvailability: MTNetworkAvailability!, networkIsAvailable: Bool)
}

public final class MTNetworkAvailability {
    public weak var delegate: MTNetworkAvailabilityDelegate?

    public init!(delegate: MTNetworkAvailabilityDelegate!) {
        self.delegate = delegate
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

    public func write(_ value: Int64) {
        self.append(UInt64(bitPattern: value))
    }

    public func write(_ value: Double) {
        self.append(value.bitPattern)
    }

    public func write(_ data: Data!) {
        self.bytes.append(data ?? Data())
    }

    public func write(_ string: String!) {
        self.writeBytes(Data((string ?? "").utf8))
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
    private static let mainInstance = MTQueue(queue: .main, isMain: true)
    private static let concurrentDefaultInstance = MTQueue(queue: .global(qos: .default), isMain: false)
    private static let concurrentLowInstance = MTQueue(queue: .global(qos: .utility), isMain: false)

    private let queue: DispatchQueue
    private let isMain: Bool

    private init(queue: DispatchQueue, isMain: Bool) {
        self.queue = queue
        self.isMain = isMain
    }

    public init!(name: String) {
        self.queue = DispatchQueue(label: name)
        self.isMain = false
        super.init()
        self.queue.setSpecific(key: MTQueue.key, value: ObjectIdentifier(self))
    }

    public static func main() -> MTQueue! {
        return self.mainInstance
    }

    public static func concurrentDefault() -> MTQueue! {
        return self.concurrentDefaultInstance
    }

    public static func concurrentLow() -> MTQueue! {
        return self.concurrentLowInstance
    }

    public func nativeQueue() -> DispatchQueue! {
        return self.queue
    }

    public func isCurrentQueue() -> Bool {
        return self.isMain ? Thread.isMainThread : DispatchQueue.getSpecific(key: MTQueue.key) == ObjectIdentifier(self)
    }

    public func dispatch(onQueue block: @escaping () -> Void) {
        self.dispatch(onQueue: block, synchronous: false)
    }

    public func dispatch(onQueue block: @escaping () -> Void, synchronous: Bool) {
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
public typealias MTDatacenterVerificationDataParser = (Data?) -> MTDatacenterVerificationData?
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
