import Foundation

struct HiddenSpaceSlotKeys {
    let encryption: SecretBytes
    let authentication: SecretBytes
}

struct HiddenSpaceHeader {
    static let size = 8192
    static let saltSize = 32
    static let slotCount = 32
    static let slotSize = 128
    static let nonceSize = 16
    static let tagSize = HMACSHA256.length
    static let sealedSize = slotSize - nonceSize - tagSize
    static let slotsOffset = saltSize
    static let paddingOffset = slotsOffset + slotCount * slotSize
    static let rootSecretSize = 32
    static let recordVersion: UInt8 = 1

    private static let slotKeyInfo = Data("TGHS v1 slot".utf8)
    private static let recordTagInfo = Data("TGHS v1 record".utf8)
    private static let directoryInfo = Data("TGHS v1 directory".utf8)

    private(set) var bytes: Data

    init?(bytes: Data) {
        guard bytes.count == HiddenSpaceHeader.size else {
            return nil
        }
        self.bytes = bytes
    }

    static func random() throws -> HiddenSpaceHeader {
        return HiddenSpaceHeader(bytes: try HiddenSpaceCrypto.randomData(count: size))!
    }

    var salt: Data {
        return self.bytes.subdata(in: 0 ..< HiddenSpaceHeader.saltSize)
    }

    func record(at index: Int) -> Data {
        return self.bytes.subdata(in: HiddenSpaceHeader.slotRange(index))
    }

    var padding: Data {
        return self.bytes.subdata(in: HiddenSpaceHeader.paddingOffset ..< HiddenSpaceHeader.size)
    }

    mutating func setRecord(_ record: Data, at index: Int) {
        precondition(record.count == HiddenSpaceHeader.slotSize)
        self.bytes.replaceSubrange(HiddenSpaceHeader.slotRange(index), with: record)
    }

    mutating func randomizeRecord(at index: Int) throws {
        self.setRecord(try HiddenSpaceCrypto.randomData(count: HiddenSpaceHeader.slotSize), at: index)
    }

    mutating func randomizePadding() throws {
        let range = HiddenSpaceHeader.paddingOffset ..< HiddenSpaceHeader.size
        self.bytes.replaceSubrange(range, with: try HiddenSpaceCrypto.randomData(count: range.count))
    }

    static func slotRange(_ index: Int) -> Range<Int> {
        precondition(index >= 0 && index < slotCount)
        let start = slotsOffset + index * slotSize
        return start ..< start + slotSize
    }

    static func directoryName(salt: Data, index: Int) -> String {
        var indexBytes = UInt32(index).bigEndian
        let digest = HiddenSpaceCrypto.sha256([directoryInfo, salt, Data(bytes: &indexBytes, count: 4)])
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func slotKeys(master: SecretBytes, salt: Data, index: Int) -> HiddenSpaceSlotKeys {
        var info = slotKeyInfo
        var indexBytes = UInt32(index).bigEndian
        info.append(Data(bytes: &indexBytes, count: 4))
        let material = HiddenSpaceCrypto.hkdfSHA256(inputKey: master, salt: salt, info: info, length: 64)
        return HiddenSpaceSlotKeys(encryption: material.slice(0 ..< 32), authentication: material.slice(32 ..< 64))
    }

    static func seal(rootSecret: SecretBytes, keys: HiddenSpaceSlotKeys, index: Int) throws -> Data {
        precondition(rootSecret.count == rootSecretSize)
        let plaintext = SecretBytes(count: sealedSize)
        plaintext.withUnsafeMutableBytes { bytes in
            bytes[0] = recordVersion
            rootSecret.withUnsafeBytes { root in
                (bytes.baseAddress! + 1).copyMemory(from: root.baseAddress!, byteCount: rootSecretSize)
            }
        }
        let nonce = try HiddenSpaceCrypto.randomData(count: nonceSize)
        var ciphertext = Data(count: sealedSize)
        try keys.encryption.withUnsafeBytes { key in
            try nonce.withUnsafeBytes { counter in
                try plaintext.withUnsafeBytes { input in
                    try ciphertext.withUnsafeMutableBytes { output in
                        try HiddenSpaceCrypto.aes256CTR(key: key, counter: counter, input: input, output: output)
                    }
                }
            }
        }
        let tag = recordTag(keys: keys, index: index, nonce: nonce, ciphertext: ciphertext)
        var record = Data(capacity: slotSize)
        record.append(nonce)
        record.append(ciphertext)
        record.append(tag.copyData())
        return record
    }

    static func open(record: Data, keys: HiddenSpaceSlotKeys, index: Int) -> SecretBytes? {
        guard record.count == slotSize else {
            return nil
        }
        let nonce = record.subdata(in: 0 ..< nonceSize)
        let ciphertext = record.subdata(in: nonceSize ..< nonceSize + sealedSize)
        let storedTag = record.subdata(in: nonceSize + sealedSize ..< slotSize)
        let expectedTag = recordTag(keys: keys, index: index, nonce: nonce, ciphertext: ciphertext)
        let authentic = expectedTag.withUnsafeBytes { expected in
            storedTag.withUnsafeBytes { stored in
                HiddenSpaceCrypto.constantTimeEqual(expected, stored)
            }
        }
        let plaintext = SecretBytes(count: sealedSize)
        let decrypted: Bool = keys.encryption.withUnsafeBytes { key in
            nonce.withUnsafeBytes { counter in
                ciphertext.withUnsafeBytes { input in
                    plaintext.withUnsafeMutableBytes { output in
                        (try? HiddenSpaceCrypto.aes256CTR(key: key, counter: counter, input: input, output: output)) != nil
                    }
                }
            }
        }
        guard authentic, decrypted else {
            return nil
        }
        let version = plaintext.withUnsafeBytes { $0[0] }
        guard version == recordVersion else {
            return nil
        }
        return plaintext.slice(1 ..< 1 + rootSecretSize)
    }

    private static func recordTag(keys: HiddenSpaceSlotKeys, index: Int, nonce: Data, ciphertext: Data) -> SecretBytes {
        return keys.authentication.withUnsafeBytes { key in
            let mac = HMACSHA256(key: key)
            mac.update(recordTagInfo)
            mac.update(bigEndian: UInt32(index))
            mac.update(nonce)
            mac.update(ciphertext)
            return mac.finalize()
        }
    }
}
