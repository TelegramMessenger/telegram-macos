import ClientNative
import CryptoUtils
import EncryptionProvider
import Foundation

struct RsaKey {
    let n: Data
    let e: Data

    init?(pem: String) {
        let body = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else {
            return nil
        }
        var reader = DerReader(bytes: [UInt8](der))
        guard var sequence = reader.read(tag: 0x30) else {
            return nil
        }
        if sequence.peek == 0x30 {
            guard sequence.read(tag: 0x30) != nil, var bits = sequence.read(tag: 0x03), bits.skip(1), let inner = bits.read(tag: 0x30) else {
                return nil
            }
            sequence = inner
        }
        guard let n = sequence.read(tag: 0x02), let e = sequence.read(tag: 0x02) else {
            return nil
        }
        self.n = Data(n.bytes.drop { $0 == 0 })
        self.e = Data(e.bytes.drop { $0 == 0 })
    }
}

private struct DerReader {
    private(set) var bytes: [UInt8]

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    var peek: UInt8? {
        return self.bytes.first
    }

    mutating func skip(_ count: Int) -> Bool {
        guard self.bytes.count >= count else {
            return false
        }
        self.bytes.removeFirst(count)
        return true
    }

    mutating func read(tag: UInt8) -> DerReader? {
        guard self.bytes.count >= 2, self.bytes[0] == tag else {
            return nil
        }
        var length = Int(self.bytes[1])
        var header = 2
        if length & 0x80 != 0 {
            let count = length & 0x7f
            guard count > 0, count <= 3, self.bytes.count >= 2 + count else {
                return nil
            }
            length = self.bytes[2 ..< 2 + count].reduce(0) { $0 << 8 | Int($1) }
            header += count
        }
        guard self.bytes.count >= header + length else {
            return nil
        }
        let content = Array(self.bytes[header ..< header + length])
        self.bytes.removeFirst(header + length)
        return DerReader(bytes: content)
    }
}

private func tlBytes(_ data: Data) -> Data {
    let stream = MTOutputStream()
    stream.writeBytes(data)
    return stream.currentBytes()
}

public func MTRsaFingerprint(_ provider: EncryptionProvider, _ key: String) -> UInt64 {
    guard let key = RsaKey(pem: key) else {
        return 0
    }
    return CryptoSHA1(tlBytes(key.n) + tlBytes(key.e)).suffix(8).reversed().reduce(0) { $0 << 8 | UInt64($1) }
}

public func MTRsaEncryptPKCS1OAEP(_ provider: EncryptionProvider, _ key: String, _ data: Data) -> Data? {
    guard let key = RsaKey(pem: key) else {
        return nil
    }
    var output = [UInt8](repeating: 0, count: key.n.count)
    let count = pc_rsa_oaep_encrypt([UInt8](key.n), key.n.count, [UInt8](key.e), key.e.count, [UInt8](data), data.count, &output, output.count)
    return count < 0 ? nil : Data(output.prefix(count))
}

public final class MTBackupDatacenterAddress {
    public let datacenterId: Int32
    public let ip: String
    public let port: Int32
    public let secret: Data?

    init(datacenterId: Int32, ip: String, port: Int32, secret: Data?) {
        self.datacenterId = datacenterId
        self.ip = ip
        self.port = port
        self.secret = secret
    }
}

public final class MTBackupDatacenterData {
    public let timestamp: Int32
    public let expirationDate: Int32
    public let addressList: [MTBackupDatacenterAddress]

    init(timestamp: Int32, expirationDate: Int32, addressList: [MTBackupDatacenterAddress]) {
        self.timestamp = timestamp
        self.expirationDate = expirationDate
        self.addressList = addressList
    }
}
