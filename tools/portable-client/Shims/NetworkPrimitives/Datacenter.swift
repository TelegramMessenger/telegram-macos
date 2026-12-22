import Foundation

public final class MTDatacenterAddress: NSObject, NSCoding, NSCopying {
    public let host: String?
    public let ip: String?
    public let port: UInt16
    public let preferForMedia: Bool
    public let restrictToTcp: Bool
    public let cdn: Bool
    public let preferForProxy: Bool
    public let secret: Data?

    public init(ip: String, port: UInt16, preferForMedia: Bool, restrictToTcp: Bool, cdn: Bool, preferForProxy: Bool, secret: Data?) {
        self.host = nil
        self.ip = ip
        self.port = port
        self.preferForMedia = preferForMedia
        self.restrictToTcp = restrictToTcp
        self.cdn = cdn
        self.preferForProxy = preferForProxy
        self.secret = secret
    }

    public init?(coder: NSCoder) {
        self.ip = coder.decodeObject(forKey: "ip") as? String
        self.host = coder.decodeObject(forKey: "host") as? String
        self.port = UInt16(truncatingIfNeeded: coder.decodeInteger(forKey: "port"))
        self.preferForMedia = coder.decodeBool(forKey: "preferForMedia")
        self.restrictToTcp = coder.decodeBool(forKey: "restrictToTcp")
        self.cdn = coder.decodeBool(forKey: "cdn")
        self.preferForProxy = coder.decodeBool(forKey: "preferForProxy")
        self.secret = coder.decodeObject(forKey: "secret") as? Data
    }

    public func encode(with coder: NSCoder) {
        coder.encode(self.ip, forKey: "ip")
        coder.encode(self.host, forKey: "host")
        coder.encode(Int(self.port), forKey: "port")
        coder.encode(self.preferForMedia, forKey: "preferForMedia")
        coder.encode(self.restrictToTcp, forKey: "restrictToTcp")
        coder.encode(self.cdn, forKey: "cdn")
        coder.encode(self.preferForProxy, forKey: "preferForProxy")
        coder.encode(self.secret, forKey: "secret")
    }

    public func copy(with zone: NSZone? = nil) -> Any {
        return self
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MTDatacenterAddress else {
            return false
        }
        return self.isEqual(to: other)
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(self.ip)
        hasher.combine(self.port)
        return hasher.finalize()
    }

    public func isEqual(to other: MTDatacenterAddress) -> Bool {
        return self.ip == other.ip && self.port == other.port && self.preferForMedia == other.preferForMedia && self.restrictToTcp == other.restrictToTcp && self.cdn == other.cdn && self.preferForProxy == other.preferForProxy && self.secret == other.secret
    }

    public func isIpv6() -> Bool {
        return self.ip?.contains(":") ?? false
    }

    public override var description: String {
        func flag(_ value: Bool) -> String {
            return value ? "yes" : "no"
        }
        return "\(self.ip ?? self.host ?? ""):\(self.port) (media: \(flag(self.preferForMedia)), cdn: \(flag(self.cdn)), static: \(flag(self.preferForProxy)), secret: \(self.secret.map { "\($0.count) bytes" } ?? "none"))"
    }
}

public final class MTDatacenterAddressListData: NSObject {
    public let addressList: [NSNumber: [Any]]!

    public init!(addressList: [NSNumber: [Any]]!) {
        self.addressList = addressList
    }
}

public final class MTDatacenterAddressSet: NSObject, NSCoding {
    public let addressList: [Any]!

    public init!(addressList: [Any]!) {
        self.addressList = addressList
    }

    public init?(coder: NSCoder) {
        self.addressList = coder.decodeObject(forKey: "addressList") as? [Any] ?? []
    }

    public func encode(with coder: NSCoder) {
        coder.encode(self.addressList as NSArray, forKey: "addressList")
    }

    private var addresses: [MTDatacenterAddress] {
        return self.addressList.compactMap { $0 as? MTDatacenterAddress }
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MTDatacenterAddressSet else {
            return false
        }
        return self.addresses == other.addresses
    }

    public override var hash: Int {
        return self.addresses.hashValue
    }

    public override var description: String {
        return "[" + self.addresses.map(\.description).joined(separator: ", ") + "]"
    }

    public func firstAddress() -> MTDatacenterAddress! {
        return self.addresses.first
    }
}

public final class MTDatacenterAuthKey: NSObject, NSCoding {
    public let authKey: Data!
    public let authKeyId: Int64
    public let validUntilTimestamp: Int32
    public let notBound: Bool

    public init!(authKey: Data!, authKeyId: Int64, validUntilTimestamp: Int32, notBound: Bool) {
        self.authKey = authKey
        self.authKeyId = authKeyId
        self.validUntilTimestamp = validUntilTimestamp
        self.notBound = notBound
    }

    public init?(coder: NSCoder) {
        self.authKey = coder.decodeObject(forKey: "key") as? Data
        self.authKeyId = coder.decodeInt64(forKey: "keyId")
        let timestamp = coder.decodeInt32(forKey: "validUntilTimestamp")
        self.validUntilTimestamp = timestamp == 0 ? Int32.max : timestamp
        self.notBound = coder.decodeBool(forKey: "notBound")
    }

    public func encode(with coder: NSCoder) {
        coder.encode(self.authKey, forKey: "key")
        coder.encode(self.authKeyId, forKey: "keyId")
        coder.encode(self.validUntilTimestamp, forKey: "validUntilTimestamp")
        coder.encode(self.notBound, forKey: "notBound")
    }
}

public enum MTDatacenterAuthInfoSelector: Int64 {
    case persistent
    case ephemeralMain
    case ephemeralMedia
}

public final class MTDatacenterSaltInfo: NSObject, NSCoding {
    public let salt: Int64
    public let firstValidMessageId: Int64
    public let lastValidMessageId: Int64

    public init!(salt: Int64, firstValidMessageId: Int64, lastValidMessageId: Int64) {
        self.salt = salt
        self.firstValidMessageId = firstValidMessageId
        self.lastValidMessageId = lastValidMessageId
    }

    public init?(coder: NSCoder) {
        self.salt = coder.decodeInt64(forKey: "salt")
        self.firstValidMessageId = coder.decodeInt64(forKey: "firstValidMessageId")
        self.lastValidMessageId = coder.decodeInt64(forKey: "lastValidMessageId")
    }

    public func encode(with coder: NSCoder) {
        coder.encode(self.salt, forKey: "salt")
        coder.encode(self.firstValidMessageId, forKey: "firstValidMessageId")
        coder.encode(self.lastValidMessageId, forKey: "lastValidMessageId")
    }

    public func validMessageCount(afterId messageId: Int64) -> Int64 {
        return messageId < self.firstValidMessageId ? 0 : max(0, self.lastValidMessageId - messageId)
    }

    public func isValidFutureSalt(forMessageId messageId: Int64) -> Bool {
        return self.lastValidMessageId > messageId
    }
}

public final class MTDatacenterAuthInfo: NSObject, NSCoding {
    public let authKey: Data!
    public let authKeyId: Int64
    public let validUntilTimestamp: Int32
    public let saltSet: [Any]!
    public let authKeyAttributes: [AnyHashable: Any]!

    public init!(authKey: Data!, authKeyId: Int64, validUntilTimestamp: Int32, saltSet: [Any]!, authKeyAttributes: [AnyHashable: Any]!) {
        self.authKey = authKey
        self.authKeyId = authKeyId
        self.validUntilTimestamp = validUntilTimestamp
        self.saltSet = saltSet
        self.authKeyAttributes = authKeyAttributes
    }

    public init?(coder: NSCoder) {
        self.authKey = coder.decodeObject(forKey: "authKey") as? Data
        self.authKeyId = coder.decodeInt64(forKey: "authKeyId")
        self.validUntilTimestamp = coder.decodeInt32(forKey: "validUntilTimestamp")
        self.saltSet = coder.decodeObject(forKey: "saltSet") as? [Any]
        self.authKeyAttributes = coder.decodeObject(forKey: "authKeyAttributes") as? [AnyHashable: Any]
    }

    public func encode(with coder: NSCoder) {
        coder.encode(self.authKey, forKey: "authKey")
        coder.encode(self.authKeyId, forKey: "authKeyId")
        coder.encode(self.validUntilTimestamp, forKey: "validUntilTimestamp")
        coder.encode(self.saltSet.map { $0 as NSArray }, forKey: "saltSet")
        coder.encode(self.authKeyAttributes.map { $0 as NSDictionary }, forKey: "authKeyAttributes")
    }

    private var salts: [MTDatacenterSaltInfo] {
        return (self.saltSet ?? []).compactMap { $0 as? MTDatacenterSaltInfo }
    }

    public func authSalt(forMessageId messageId: Int64) -> Int64 {
        return self.salts.last { $0.validMessageCount(afterId: messageId) > 0 }?.salt ?? 0
    }

    public func mergeSaltSet(_ updated: [Any]!, forTimestamp timestamp: Double) -> MTDatacenterAuthInfo! {
        let reference = Int64(timestamp * 4294967296)
        var merged = self.salts.filter { $0.isValidFutureSalt(forMessageId: reference) }
        for salt in (updated ?? []).compactMap({ $0 as? MTDatacenterSaltInfo }) where salt.isValidFutureSalt(forMessageId: reference) && !merged.contains(where: { $0.firstValidMessageId == salt.firstValidMessageId }) {
            merged.append(salt)
        }
        return MTDatacenterAuthInfo(authKey: self.authKey, authKeyId: self.authKeyId, validUntilTimestamp: self.validUntilTimestamp, saltSet: merged, authKeyAttributes: self.authKeyAttributes)
    }

    public func withUpdatedAuthKeyAttributes(_ attributes: [AnyHashable: Any]!) -> MTDatacenterAuthInfo! {
        return MTDatacenterAuthInfo(authKey: self.authKey, authKeyId: self.authKeyId, validUntilTimestamp: self.validUntilTimestamp, saltSet: self.saltSet, authKeyAttributes: attributes)
    }

    public override var description: String {
        return "MTDatacenterAuthInfo authKeyId:\(self.authKeyId) authKey:\(self.authKey?.count ?? 0)"
    }
}

public final class MTDatacenterVerificationData: NSObject {
    public let datacenterId: Int
    public let isTestingEnvironment: Bool

    public init(datacenterId: Int, isTestingEnvironment: Bool) {
        self.datacenterId = datacenterId
        self.isTestingEnvironment = isTestingEnvironment
    }
}

public final class MTExportedAuthorizationData: NSObject {
    public let authorizationBytes: Data!
    public let authorizationId: Int64

    public init!(authorizationBytes: Data!, authorizationId: Int64) {
        self.authorizationBytes = authorizationBytes
        self.authorizationId = authorizationId
    }
}

public final class MTRpcError: NSObject {
    public let errorCode: Int32
    public let errorDescription: String!

    public init!(errorCode: Int32, errorDescription: String!) {
        self.errorCode = errorCode
        self.errorDescription = errorDescription
    }

    public override convenience init() {
        self.init(errorCode: 0, errorDescription: nil)
    }

    public override var description: String {
        return "\(self.errorCode): \(self.errorDescription ?? "")"
    }
}
