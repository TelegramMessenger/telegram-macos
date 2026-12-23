import CryptoUtils
import EncryptionProvider
import Foundation

private let backupKey = """
-----BEGIN RSA PUBLIC KEY-----
MIIBCgKCAQEAyr+18Rex2ohtVy8sroGPBwXD3DOoKCSpjDqYoXgCqB7ioln4eDCF
fOBUlfXUEvM/fnKCpF46VkAftlb4VuPDeQSS/ZxZYEGqHaywlroVnXHIjgqoxiAd
192xRGreuXIaUKmkwlM9JID9WS2jUsTpzQ91L8MEPLJ/4zrBwZua8W5fECwCCh2c
9G5IzzBm+otMS/YKwmR1olzRCyEkyAEjXWqBI9Ftv5eG8m0VkBzOG655WIYdyV0H
fDK/NWcvGqa0w/nriMD6mDjKOryamw0OP9QuYgMN0C9xMW9y8SmP4h92OAWodTYg
Y1hZCxdv6cs5UnW9+PWvS+WIbkh+GaWYxwIDAQAB
-----END RSA PUBLIC KEY-----
"""

private struct TlReader {
    private var bytes: ArraySlice<UInt8>

    init(_ data: Data) {
        self.bytes = [UInt8](data)[...]
    }

    mutating func int32() -> Int32? {
        guard self.bytes.count >= 4 else {
            return nil
        }
        let value = self.bytes.prefix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        self.bytes = self.bytes.dropFirst(4)
        return Int32(bitPattern: value)
    }

    mutating func data() -> Data? {
        guard let first = self.bytes.first else {
            return nil
        }
        var header = 1
        var length = Int(first)
        if first == 254 {
            guard self.bytes.count >= 4 else {
                return nil
            }
            header = 4
            length = self.bytes.dropFirst().prefix(3).reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        let padded = (header + length + 3) / 4 * 4
        guard self.bytes.count >= padded else {
            return nil
        }
        let result = Data(self.bytes.dropFirst(header).prefix(length))
        self.bytes = self.bytes.dropFirst(padded)
        return result
    }
}

private func decrypt(_ provider: EncryptionProvider, _ data: Data) -> Data? {
    guard let key = RsaKey(pem: backupKey), let opened = MTExp(provider, data, key.e, key.n) else {
        return nil
    }
    let block = Data(count: 256 - opened.count) + opened
    guard let decrypted = CryptoAES(false, block.prefix(32), Data(block[16 ..< 32]), Data(block.suffix(256 - 32))) else {
        return nil
    }
    guard CryptoSHA256(Data(decrypted.prefix(256 - 32 - 16))).prefix(16) == decrypted.suffix(16) else {
        MTLog("RSA signature check FAILED (SHA256 mismatch)")
        return nil
    }
    var reader = TlReader(decrypted)
    guard let length = reader.int32(), length > 0, length <= 256 - 32 - 16, length % 4 == 0 else {
        return nil
    }
    return Data(decrypted.dropFirst(4).prefix(Int(length)))
}

private func address(_ reader: inout TlReader, datacenterId: Int32, hasSecret: Bool) -> MTBackupDatacenterAddress? {
    guard let ip = reader.int32(), let port = reader.int32() else {
        return nil
    }
    var secret: Data?
    if hasSecret {
        guard let value = reader.data() else {
            return nil
        }
        secret = value
    }
    let octets = [24, 16, 8, 0].map { String((UInt32(bitPattern: ip) >> $0) & 0xff) }
    return MTBackupDatacenterAddress(datacenterId: datacenterId, ip: octets.joined(separator: "."), port: port, secret: secret)
}

private func applies(rules: String, phoneNumber: String) -> Bool {
    var result = true
    for rule in rules.components(separatedBy: ",") {
        if rule.isEmpty {
            result = true
        } else {
            result = rule.hasPrefix("+") && phoneNumber.hasPrefix(rule.dropFirst())
        }
    }
    return result
}

public func MTIPDataDecode(_ provider: EncryptionProvider, _ data: Data, _ phoneNumber: String) -> MTBackupDatacenterData? {
    guard data.count >= 256, let plain = decrypt(provider, Data(data.prefix(256))) else {
        return nil
    }
    var reader = TlReader(plain)
    guard let signature = reader.int32(), let timestamp = reader.int32(), let expirationDate = reader.int32() else {
        return nil
    }
    var addresses: [MTBackupDatacenterAddress] = []
    switch UInt32(bitPattern: signature) {
    case 0xd997c3c5:
        guard let datacenterId = reader.int32(), reader.int32() == 0x1cb5c415, let count = reader.int32() else {
            return nil
        }
        for _ in 0 ..< max(0, count) {
            guard let value = address(&reader, datacenterId: datacenterId, hasSecret: false) else {
                return nil
            }
            addresses.append(value)
        }
    case 0x5a592a6c:
        guard let count = reader.int32() else {
            return nil
        }
        for _ in 0 ..< max(0, count) {
            guard reader.int32() == 0x4679b65f, let rules = reader.data().flatMap({ String(data: $0, encoding: .utf8) }), let datacenterId = reader.int32(), let ipCount = reader.int32() else {
                return nil
            }
            var values: [MTBackupDatacenterAddress] = []
            for _ in 0 ..< max(0, ipCount) {
                guard let kind = reader.int32().map({ UInt32(bitPattern: $0) }), kind == 0xd433ad73 || kind == 0x37982646, let value = address(&reader, datacenterId: datacenterId, hasSecret: kind == 0x37982646) else {
                    return nil
                }
                values.append(value)
            }
            if applies(rules: rules, phoneNumber: phoneNumber) {
                addresses.append(contentsOf: values)
            }
        }
    default:
        return nil
    }
    return MTBackupDatacenterData(timestamp: timestamp, expirationDate: expirationDate, addressList: addresses)
}
