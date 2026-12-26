import ContentDigest
import Foundation

struct HiddenSpaceSlotKeys {
    let encryption: SecretBytes
    let authentication: SecretBytes

    static func derive(from inputKey: SecretBytes, salt: [UInt8] = [], info: [UInt8]) -> HiddenSpaceSlotKeys {
        var material = HiddenSpaceCrypto.hkdfSHA256Bytes(inputKey: inputKey, salt: salt, info: info, length: 64)
        defer { SecretBytes.wipe(&material) }
        return HiddenSpaceSlotKeys(encryption: SecretBytes(copyingBytes: material[0 ..< 32]), authentication: SecretBytes(copyingBytes: material[32 ..< 64]))
    }
}

struct HiddenSpaceHeader {
    static let size = 8192
    static let saltSize = 32
    static let slotCount = 32
    static let slotSize = 128
    static let nonceSize = 16
    static let tagSize = SHA256MAC.byteCount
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
        guard bytes.count == HiddenSpaceHeader.size else { return nil }
        self.bytes = bytes
    }

    static func random() throws -> HiddenSpaceHeader { HiddenSpaceHeader(bytes: try HiddenSpaceCrypto.randomData(count: size))! }

    var salt: Data { self.bytes.subdata(in: 0 ..< HiddenSpaceHeader.saltSize) }

    func record(at index: Int) -> Data { self.bytes.subdata(in: HiddenSpaceHeader.slotRange(index)) }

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
        return SHA256Digest.hexadecimal(Array(digest.prefix(12)))
    }

    static func slotKeys(master: SecretBytes, salt: Data, index: Int) -> HiddenSpaceSlotKeys {
        slotKeys(master: master, salt: [UInt8](salt), index: index)
    }

    static func slotKeys(master: SecretBytes, salt: [UInt8], index: Int) -> HiddenSpaceSlotKeys {
        HiddenSpaceSlotKeys.derive(from: master, salt: salt, info: slotKeyInfo + HiddenSpaceCrypto.bigEndianBytes(UInt32(index)))
    }

    static func seal(rootSecret: SecretBytes, keys: HiddenSpaceSlotKeys, index: Int) throws -> Data {
        precondition(rootSecret.count == rootSecretSize)
        let plaintext = SecretBytes(count: sealedSize)
        plaintext.withMutableBytes { bytes in
            bytes[0] = recordVersion
            rootSecret.withBytes { bytes.replaceSubrange(1 ..< 1 + rootSecretSize, with: $0) }
        }
        return try plaintext.withBytes {
            try HiddenSpaceCrypto.seal(plaintext: $0, keys: keys, tagHeader: recordTagInfo + HiddenSpaceCrypto.bigEndianBytes(UInt32(index)))
        }
    }

    static func open(record: Data, keys: HiddenSpaceSlotKeys, index: Int) -> SecretBytes? {
        guard record.count == slotSize,
              var plaintext = HiddenSpaceCrypto.open(record, keys: keys, alwaysDecrypt: true, tagHeader: { _ in recordTagInfo + HiddenSpaceCrypto.bigEndianBytes(UInt32(index)) }) else {
            return nil
        }
        defer { SecretBytes.wipe(&plaintext) }
        guard plaintext[0] == recordVersion else { return nil }
        return SecretBytes(copyingBytes: plaintext[1 ..< 1 + rootSecretSize])
    }
}
