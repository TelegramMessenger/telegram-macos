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

    private static let slotKeyInfo = [UInt8]("TGHS v1 slot".utf8)
    private static let recordTagInfo = [UInt8]("TGHS v1 record".utf8)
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
        let digest = HiddenSpaceCrypto.sha256([directoryInfo, salt, Data(HiddenSpaceCrypto.bigEndianBytes(UInt32(index)))])
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func slotKeys(master: SecretBytes, salt: Data, index: Int) -> HiddenSpaceSlotKeys {
        return slotKeys(master: master, salt: [UInt8](salt), index: index)
    }

    static func slotKeys(master: SecretBytes, salt: [UInt8], index: Int) -> HiddenSpaceSlotKeys {
        var info = slotKeyInfo
        HiddenSpaceCrypto.appendBigEndian(UInt32(index), to: &info)
        var material = HiddenSpaceCrypto.hkdfSHA256Bytes(inputKey: master, salt: salt, info: info, length: 64)
        defer {
            SecretBytes.wipe(&material)
        }
        return HiddenSpaceSlotKeys(encryption: SecretBytes(copyingBytes: material[0 ..< 32]), authentication: SecretBytes(copyingBytes: material[32 ..< 64]))
    }

    static func seal(rootSecret: SecretBytes, keys: HiddenSpaceSlotKeys, index: Int) throws -> Data {
        precondition(rootSecret.count == rootSecretSize)
        let plaintext = SecretBytes(count: sealedSize)
        plaintext.withMutableBytes { bytes in
            bytes[0] = recordVersion
            rootSecret.withBytes { root in
                bytes.replaceSubrange(1 ..< 1 + rootSecretSize, with: root)
            }
        }
        let nonce = try HiddenSpaceCrypto.randomBytes(count: nonceSize)
        var ciphertext = [UInt8](repeating: 0, count: sealedSize)
        try plaintext.withBytes { input in
            try HiddenSpaceCrypto.aes256CTR(key: keys.encryption, counter: nonce, input: input, output: &ciphertext)
        }
        let tag = recordTag(keys: keys, index: index, nonce: nonce, ciphertext: ciphertext)
        var record = Data(capacity: slotSize)
        record.append(contentsOf: nonce)
        record.append(contentsOf: ciphertext)
        record.append(contentsOf: tag)
        return record
    }

    static func open(record: Data, keys: HiddenSpaceSlotKeys, index: Int) -> SecretBytes? {
        guard record.count == slotSize else {
            return nil
        }
        let start = record.startIndex
        let nonce = [UInt8](record[start ..< start + nonceSize])
        let ciphertext = [UInt8](record[start + nonceSize ..< start + nonceSize + sealedSize])
        let storedTag = [UInt8](record[start + nonceSize + sealedSize ..< start + slotSize])
        let authentic = HiddenSpaceCrypto.constantTimeEqual(recordTag(keys: keys, index: index, nonce: nonce, ciphertext: ciphertext), storedTag)
        var plaintext = [UInt8](repeating: 0, count: sealedSize)
        defer {
            SecretBytes.wipe(&plaintext)
        }
        let decrypted = (try? HiddenSpaceCrypto.aes256CTR(key: keys.encryption, counter: nonce, input: ciphertext, output: &plaintext)) != nil
        guard authentic, decrypted else {
            return nil
        }
        guard plaintext[0] == recordVersion else {
            return nil
        }
        return SecretBytes(copyingBytes: plaintext[1 ..< 1 + rootSecretSize])
    }

    private static func recordTag(keys: HiddenSpaceSlotKeys, index: Int, nonce: [UInt8], ciphertext: [UInt8]) -> [UInt8] {
        let mac = HMACSHA256(key: keys.authentication)
        mac.update(recordTagInfo)
        mac.update(bigEndian: UInt32(index))
        mac.update(nonce)
        mac.update(ciphertext)
        var tag = [UInt8]()
        mac.finalize(into: &tag)
        return tag
    }
}
