import Foundation
import PlatformServices

private func hexString(_ data: Data) -> String {
    return data.map { String(format: "%02x", $0) }.joined()
}

private func parseHex(_ string: String) -> Data? {
    let digits = Array(string)
    guard digits.count % 2 == 0 else {
        return nil
    }
    var result = Data()
    for index in stride(from: 0, to: digits.count, by: 2) {
        guard let value = UInt8(String(digits[index ... index + 1]), radix: 16) else {
            return nil
        }
        result.append(value)
    }
    return result
}

public class MTProxySecret: NSObject, NSCoding {
    public let secret: Data

    fileprivate init(value: Data) {
        self.secret = value
    }

    public required init?(coder: NSCoder) {
        self.secret = coder.decodeObject(forKey: "secret") as? Data ?? Data()
    }

    public func encode(with coder: NSCoder) {
        coder.encode(self.secret, forKey: "secret")
    }

    public static func parse(_ string: String) -> MTProxySecret? {
        if let data = parseHex(string) {
            return self.parseData(data)
        }
        var encoded = string.trimmingCharacters(in: CharacterSet(charactersIn: "=")).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while encoded.count % 4 != 0 {
            encoded += "="
        }
        return Data(base64Encoded: encoded, options: .ignoreUnknownCharacters).flatMap { self.parseData($0) }
    }

    public static func parseData(_ data: Data) -> MTProxySecret? {
        let bytes = [UInt8](data)
        if bytes.count == 16 {
            return MTProxySecretType0(secret: data)
        } else if bytes.count == 17, bytes[0] == 0xdd {
            return MTProxySecretType1(secret: Data(bytes[1...]))
        } else if bytes.count >= 18, bytes[0] == 0xee, let domain = String(bytes: bytes[17...], encoding: .utf8) {
            return MTProxySecretType2(secret: Data(bytes[1 ..< 17]), domain: domain)
        }
        return nil
    }

    public func serialize() -> Data {
        return self.secret
    }

    public func serializeToString() -> String {
        return hexString(self.serialize())
    }

    public override var description: String {
        return hexString(self.serialize())
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MTProxySecret else {
            return false
        }
        return type(of: self) == type(of: other) && self.serialize() == other.serialize()
    }

    public override var hash: Int {
        return self.serialize().hashValue
    }
}

public final class MTProxySecretType0: MTProxySecret {
    public init?(secret: Data) {
        super.init(value: secret)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
}

public final class MTProxySecretType1: MTProxySecret {
    public init?(secret: Data) {
        super.init(value: secret)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    public override func serialize() -> Data {
        return Data([0xdd]) + self.secret
    }
}

public final class MTProxySecretType2: MTProxySecret {
    public let domain: String

    public init?(secret: Data, domain: String) {
        self.domain = domain
        super.init(value: secret)
    }

    public required init?(coder: NSCoder) {
        self.domain = coder.decodeObject(forKey: "domain") as? String ?? ""
        super.init(coder: coder)
    }

    public override func encode(with coder: NSCoder) {
        super.encode(with: coder)
        coder.encode(self.domain, forKey: "domain")
    }

    public override func serialize() -> Data {
        return Data([0xee]) + self.secret + Data(self.domain.utf8)
    }

    public override func serializeToString() -> String {
        return self.serialize().base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

public final class MTSocksProxySettings: NSObject {
    public let ip: String
    public let port: UInt16
    public let username: String?
    public let password: String?
    public let secret: Data?
    public let webProxy: Bool
    public let httpProxy: Bool

    public init(ip: String, port: UInt16, username: String?, password: String?, secret: Data?, webProxy: Bool = false, httpProxy: Bool = false) {
        self.ip = ip
        self.port = port
        self.username = username.flatMap { $0.isEmpty ? nil : $0 }
        self.password = password.flatMap { $0.isEmpty ? nil : $0 }
        self.secret = secret
        self.webProxy = webProxy
        self.httpProxy = httpProxy
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MTSocksProxySettings else {
            return false
        }
        return self.ip == other.ip && self.port == other.port && self.username == other.username && self.password == other.password && self.secret == other.secret && self.webProxy == other.webProxy && self.httpProxy == other.httpProxy
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(self.ip)
        hasher.combine(self.port)
        return hasher.finalize()
    }

    public override var description: String {
        return "\(self.ip):\(self.port)+\(self.webProxy ? "web" : self.httpProxy ? "http" : self.secret == nil ? "socks5" : "mtp")"
    }
}

public enum MTSystemProxy: Equatable {
    case waiting
    case direct
    case socks5(host: String, port: UInt16)
    case http(host: String, port: UInt16)

    fileprivate var settings: MTSocksProxySettings? {
        switch self {
        case .waiting:
            return MTSocksProxySettings(ip: "127.0.0.1", port: 0, username: nil, password: nil, secret: nil)
        case .direct:
            return nil
        case let .socks5(host, port):
            return MTSocksProxySettings(ip: host, port: port, username: nil, password: nil, secret: nil)
        case let .http(host, port):
            return MTSocksProxySettings(ip: host, port: port, username: nil, password: nil, secret: nil, httpProxy: true)
        }
    }
}

public final class MTNetworkSettings: NSObject {
    public let reducedBackupDiscoveryTimeout: Bool

    public init(reducedBackupDiscoveryTimeout: Bool) {
        self.reducedBackupDiscoveryTimeout = reducedBackupDiscoveryTimeout
    }

    public override func isEqual(_ object: Any?) -> Bool {
        return (object as? MTNetworkSettings)?.reducedBackupDiscoveryTimeout == self.reducedBackupDiscoveryTimeout
    }

    public override var hash: Int {
        return self.reducedBackupDiscoveryTimeout ? 1 : 0
    }
}

public final class MTApiEnvironment: NSObject {
    public var apiId: Int32 = 0
    public private(set) var deviceModel: String?
    public private(set) var deviceModelName: String?
    public private(set) var systemVersion: String?
    public var appVersion: String?
    public private(set) var systemLangCode: String?
    public var layer: NSNumber?
    public private(set) var systemCode: Data?
    public var langPack: String?
    public private(set) var langPackCode: String?
    public var disableUpdates = false
    public var datacenterAddressOverrides: [AnyHashable: Any]?
    public var accessHostOverride: String?
    public private(set) var chosenProxySettings: MTSocksProxySettings?
    public private(set) var systemProxy: MTSystemProxy?
    public private(set) var networkSettings: MTNetworkSettings?

    public var socksProxySettings: MTSocksProxySettings? {
        return self.chosenProxySettings ?? self.systemProxy?.settings
    }

    public var isBehindSystemProxy: Bool {
        return self.chosenProxySettings == nil && self.systemProxy?.settings != nil
    }

    public init(deviceModelName: String?) {
        #if os(Windows)
        let system = "Windows"
        let environment = ProcessInfo.processInfo.environment
        let model = environment["COMPUTERNAME"].map { _ in "PC 64bit" }
        #else
        let system = "Linux"
        let model: String? = "PC 64bit"
        #endif
        let version = ProcessInfo.processInfo.operatingSystemVersion
        self.deviceModelName = deviceModelName
        self.deviceModel = deviceModelName ?? model ?? "Desktop"
        self.systemVersion = "\(system) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        self.appVersion = "1.0"
        self.systemLangCode = SystemLanguage.current.regionalIdentifier
        self.langPack = "macos"
        self.langPackCode = ""
        super.init()
    }

    public override convenience init() {
        self.init(deviceModelName: nil)
    }

    public var apiInitializationHash: String? {
        func text(_ value: Any?) -> String {
            return value.map { "\($0)" } ?? "(null)"
        }
        return "apiId=\(self.apiId)&deviceModel=\(text(self.deviceModel))&systemVersion=\(text(self.systemVersion))&appVersion=\(text(self.appVersion))&langCode=\(text(self.systemLangCode))&layer=\(text(self.layer))&langPack=\(text(self.langPack))&langPackCode=\(text(self.langPackCode))&proxy=\(text(self.socksProxySettings))&systemCode=\(text(self.systemCode.map(hexString)))"
    }

    private func updated(_ change: (MTApiEnvironment) -> Void) -> MTApiEnvironment {
        let result = MTApiEnvironment(deviceModelName: self.deviceModelName)
        result.apiId = self.apiId
        result.deviceModel = self.deviceModel
        result.systemVersion = self.systemVersion
        result.appVersion = self.appVersion
        result.systemLangCode = self.systemLangCode
        result.layer = self.layer
        result.systemCode = self.systemCode
        result.langPack = self.langPack
        result.langPackCode = self.langPackCode
        result.disableUpdates = self.disableUpdates
        result.datacenterAddressOverrides = self.datacenterAddressOverrides
        result.accessHostOverride = self.accessHostOverride
        result.chosenProxySettings = self.chosenProxySettings
        result.systemProxy = self.systemProxy
        result.networkSettings = self.networkSettings
        change(result)
        return result
    }

    public func withUpdatedLangPackCode(_ langPackCode: String?) -> MTApiEnvironment {
        return self.updated { $0.langPackCode = langPackCode }
    }

    public func withUpdatedDeviceModelName(_ name: String) -> MTApiEnvironment {
        return self.updated {
            $0.deviceModelName = name
            $0.deviceModel = name
        }
    }

    public func withUpdatedSocksProxySettings(_ settings: MTSocksProxySettings?) -> MTApiEnvironment {
        return self.updated {
            $0.chosenProxySettings = settings
            if settings != nil && $0.systemProxy != nil {
                $0.systemProxy = .waiting
            }
        }
    }

    public func withUpdatedSystemProxy(_ systemProxy: MTSystemProxy?) -> MTApiEnvironment {
        return self.updated { $0.systemProxy = systemProxy }
    }

    public func withUpdatedNetworkSettings(_ settings: MTNetworkSettings?) -> MTApiEnvironment {
        return self.updated { $0.networkSettings = settings }
    }

    public func withUpdatedSystemCode(_ systemCode: Data?) -> MTApiEnvironment {
        return self.updated { $0.systemCode = systemCode }
    }
}
