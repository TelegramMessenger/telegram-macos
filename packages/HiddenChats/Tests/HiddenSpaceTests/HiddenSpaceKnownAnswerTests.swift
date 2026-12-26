import ContentDigest
import XCTest
@testable import HiddenSpace

private func hex(_ data: Data) -> String {
    return data.map { String(format: "%02x", $0) }.joined()
}

private func sequence(from start: UInt8, count: Int) -> Data {
    return Data((0 ..< count).map { start &+ UInt8($0) })
}

final class HiddenSpaceKnownAnswerTests: XCTestCase {
    private var root: URL!

    private let salt = sequence(from: 0x00, count: 32)
    private let master = sequence(from: 0x40, count: 32)
    private let rootSecret = sequence(from: 0xa0, count: 32)
    private let payload = Data("hidden space known answer payload: 0123456789 abcdefghijklmnopqrstuvwxyz".utf8)

    private let slotEncryptionKey = "60502e0bd886f8299887a9b90e9c4b60d1231ad57dc0cd14f96fca6c90792411"
    private let slotAuthenticationKey = "ee0ec3daa9e1f74f3b8379e04a73e7731e024a5e7c924f27b041f880750b22ec"
    private let directoryName = "9f30b1e6a9b9ba517b6ccb76"
    private let sealedRecord = "0587f79984045a63841141c344ac4024fe8411697135d3f91274d6d86cf8e01291b06de1230663489ab06a979feb55b4e0b78f40b6ad907d8b8f1396e1b53de428f5bf141dab515171e917e47fd6b3575bd92ace84294b175e6a573586d2f81340eb3f2fcd1c68268c045e54019078ff809792788315f68061bf5ac0926d2441"
    private let sealedPayload = "e5445b9b383dd6e6044b986eb39a3afcb3a9cfbfb13509a8d4789ca93ba7e2602f4b9c62e944194342fc1fbb8c709b5b14372c56e44a450f77dfafddd7708e7d5358d2d4d08ffac9f5b98e610e2f2aef6417b771398d27e3de56ca97ee81cb37f17c329a2fdd07487f96e45f862d77f07b022379ca06eb3a"
    private let sealedEmpty = "3cc19197f8acc12903f9a7781809ba0780b3ea122729a65c37341a63292b5f2c8da65da78ea1ff4465f42ea3f8a89ce1"

    override func setUpWithError() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("HiddenSpaceKnownAnswerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.root)
    }

    private func keys() -> HiddenSpaceSlotKeys {
        return HiddenSpaceHeader.slotKeys(master: SecretBytes(copyingBytes: self.master), salt: self.salt, index: 5)
    }

    private func slot() -> HiddenSpaceSlot {
        return HiddenSpaceSlot(index: 5, directory: self.root, salt: self.salt, rootSecret: SecretBytes(copyingBytes: self.rootSecret), keys: self.keys())
    }


    func testSlotKeys() {
        let keys = self.keys()
        XCTAssertEqual(hex(keys.encryption.copyData()), self.slotEncryptionKey)
        XCTAssertEqual(hex(keys.authentication.copyData()), self.slotAuthenticationKey)
        XCTAssertEqual(HiddenSpaceHeader.directoryName(salt: self.salt, index: 5), self.directoryName)
    }

    func testRecordOpensOnlyWithItsIndexAndSize() {
        let keys = self.keys()
        let record = hexData(self.sealedRecord)
        XCTAssertEqual(record.count, HiddenSpaceHeader.slotSize)
        XCTAssertEqual(HiddenSpaceHeader.open(record: record, keys: keys, index: 5)?.copyData(), self.rootSecret)
        XCTAssertNil(HiddenSpaceHeader.open(record: record, keys: keys, index: 4))
        XCTAssertNil(HiddenSpaceHeader.open(record: Data(), keys: keys, index: 5))
        XCTAssertNil(HiddenSpaceHeader.open(record: record.prefix(record.count - 1), keys: keys, index: 5))
        XCTAssertNil(HiddenSpaceHeader.open(record: record + Data([0]), keys: keys, index: 5))
        for offset in [0, 16, 63, 95, 127] {
            var tampered = record
            tampered[offset] ^= 0x80
            XCTAssertNil(HiddenSpaceHeader.open(record: tampered, keys: keys, index: 5), "byte \(offset)")
        }
    }

    func testSealedRecordRoundTrips() throws {
        let keys = self.keys()
        let record = try HiddenSpaceHeader.seal(rootSecret: SecretBytes(copyingBytes: self.rootSecret), keys: keys, index: 9)
        XCTAssertEqual(record.count, HiddenSpaceHeader.slotSize)
        XCTAssertEqual(HiddenSpaceHeader.open(record: record, keys: keys, index: 9)?.copyData(), self.rootSecret)
    }

    func testSealedPayloadsOpen() {
        let slot = self.slot()
        XCTAssertEqual(slot.openBytes(hexData(self.sealedPayload), label: "chats").map { Data($0) }, self.payload)
        XCTAssertEqual(slot.openBytes(hexData(self.sealedEmpty), label: "chats").map { Data($0) }, Data())
        XCTAssertNil(slot.openBytes(hexData(self.sealedPayload), label: "chat"))
        XCTAssertNil(slot.openBytes(hexData(self.sealedPayload).dropLast(), label: "chats"))
        XCTAssertNil(slot.openBytes(hexData(self.sealedEmpty).dropLast(), label: "chats"))
        XCTAssertNil(slot.openBytes(Data(), label: "chats"))
        XCTAssertNil(slot.openBytes(Data(count: HiddenSpaceHeader.nonceSize + HiddenSpaceHeader.tagSize - 1), label: "chats"))
        var framed = Data([0xaa, 0xbb])
        framed.append(hexData(self.sealedPayload))
        XCTAssertEqual(slot.openBytes(framed.dropFirst(2), label: "chats").map { Data($0) }, self.payload)
    }

    func testPaddedFilesKeepTheBigEndianLengthPrefix() throws {
        let slot = self.slot()
        let data = Data((0 ..< 300).map { UInt8(truncatingIfNeeded: $0 * 7) })
        try slot.writePaddedSealedFile(data, name: "padded", label: "chats")
        let plaintext = Data(try XCTUnwrap(slot.openBytes(try Data(contentsOf: slot.directory.appendingPathComponent("padded")), label: "chats")))
        XCTAssertEqual(plaintext.count, HiddenSpaceSlot.paddedPlaintextSize)
        XCTAssertEqual(Array(plaintext.prefix(4)), [0x00, 0x00, 0x01, 0x2c])
        XCTAssertEqual(plaintext.subdata(in: 4 ..< 304), data)
        XCTAssertEqual(slot.readPaddedSealedFile(name: "padded", label: "chats"), data)

        let large = Data(repeating: 0x5a, count: HiddenSpaceSlot.paddedPlaintextSize)
        try slot.writePaddedSealedFile(large, name: "large", label: "chats")
        XCTAssertEqual(slot.openBytes(try Data(contentsOf: slot.directory.appendingPathComponent("large")), label: "chats")?.count, 2 * HiddenSpaceSlot.paddedPlaintextSize)
        XCTAssertEqual(slot.readPaddedSealedFile(name: "large", label: "chats"), large)

        try slot.writePaddedSealedFile(Data(), name: "empty", label: "chats")
        XCTAssertEqual(slot.readPaddedSealedFile(name: "empty", label: "chats"), Data())

        var lying = Data([0xff, 0xff, 0xff, 0xff])
        lying.append(Data(count: HiddenSpaceSlot.paddedPlaintextSize - 4))
        try slot.seal(lying, label: "chats").write(to: slot.directory.appendingPathComponent("lying"))
        XCTAssertNil(slot.readPaddedSealedFile(name: "lying", label: "chats"))
        XCTAssertNil(slot.readPaddedSealedFile(name: "missing", label: "chats"))
    }

    func testSHA256AndHMACVectors() {
        XCTAssertEqual(hex(HiddenSpaceCrypto.sha256([Data("abc".utf8)])), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex(HiddenSpaceCrypto.sha256([Data("a".utf8), Data(), Data("bc".utf8)])), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex(HiddenSpaceCrypto.sha256([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex(self.hmac(key: Data("Jefe".utf8), Data("what do ya want ".utf8), Data("for nothing?".utf8))), "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        XCTAssertEqual(hex(self.hmac(key: Data(repeating: 0xaa, count: 131), Data("Test Using Larger Than Block-Size Key - Hash Key First".utf8))), "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
        XCTAssertEqual(hex(self.hmac(key: Data(), Data())), "b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad")
        var secretKeyed = SecretBytes(copyingBytes: Data("Jefe".utf8)).withBytes(SHA256MAC.init)
        secretKeyed.update([UInt8]("what do ya want for nothing?".utf8))
        secretKeyed.update(HiddenSpaceCrypto.bigEndianBytes(0))
        var arrayKeyed = SHA256MAC(key: [UInt8]("Jefe".utf8))
        arrayKeyed.update([UInt8]("what do ya want for nothing?".utf8))
        arrayKeyed.update([0, 0, 0, 0])
        XCTAssertEqual(secretKeyed.finalizeAndWipe(), arrayKeyed.finalizeAndWipe())
    }


    func testAES256CTRAcrossLengths() throws {
        let key = [UInt8](hexData("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4"))
        let counter = [UInt8](hexData("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff"))
        let plaintext = [UInt8](hexData("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710"))
        let ciphertext = [UInt8](hexData("601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c52b0930daa23de94ce87017ba2d84988ddfc9c58db67aada613c2dd08457941a6"))
        for length in [0, 1, 15, 16, 17, 37, 64] {
            var output = [UInt8](repeating: 0, count: length)
            try HiddenSpaceCrypto.aes256CTR(key: key, counter: counter, input: Array(plaintext.prefix(length)), output: &output)
            XCTAssertEqual(output, Array(ciphertext.prefix(length)), "length \(length)")
        }
        var roomy = [UInt8](repeating: 0xee, count: 20)
        try HiddenSpaceCrypto.aes256CTR(key: SecretBytes(copyingBytes: key), counter: counter, input: Array(plaintext.prefix(16)), output: &roomy)
        XCTAssertEqual(roomy, Array(ciphertext.prefix(16)) + [0xee, 0xee, 0xee, 0xee])
    }

    func testSecretBytesEdges() {
        let empty = SecretBytes(count: 0)
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.copyData(), Data())
        XCTAssertEqual(SecretBytes(copyingBytes: Data()).copyData(), Data())
        let bytes = SecretBytes(copyingBytes: sequence(from: 1, count: 10))
        XCTAssertTrue(bytes.isEqual(to: SecretBytes(copyingBytes: sequence(from: 1, count: 10))))
        XCTAssertFalse(bytes.isEqual(to: SecretBytes(copyingBytes: sequence(from: 1, count: 9))))
        XCTAssertFalse(bytes.isEqual(to: SecretBytes(copyingBytes: sequence(from: 2, count: 10))))
        XCTAssertTrue(empty.isEqual(to: SecretBytes(count: 0)))
        XCTAssertEqual(SecretBytes(count: 3).copyData(), Data(count: 3))
        XCTAssertEqual(SecretBytes(copyingBytes: Data([9, 8, 7, 6]).dropFirst(2)).copyData(), Data([7, 6]))
        var wiped: [UInt8] = [1, 2, 3]
        SecretBytes.wipe(&wiped)
        XCTAssertEqual(wiped, [0, 0, 0])
        var nothing: [UInt8] = []
        SecretBytes.wipe(&nothing)
        XCTAssertEqual(nothing, [])
    }

    func testPhraseBytes() {
        XCTAssertEqual(HiddenSpacePhrase.normalizedBytes("  blue   cat\tjumps \n")?.copyData(), Data("blue cat jumps".utf8))
        XCTAssertNil(HiddenSpacePhrase.normalizedBytes("short"))
        XCTAssertNil(HiddenSpacePhrase.normalizedBytes(String(repeating: "a", count: HiddenSpacePhrase.maximumByteCount + 1)))
        XCTAssertEqual(HiddenSpacePhrase.normalizedBytes(String(repeating: "a", count: HiddenSpacePhrase.maximumByteCount))?.count, HiddenSpacePhrase.maximumByteCount)
    }

    func testRandomData() throws {
        XCTAssertEqual(try HiddenSpaceCrypto.randomData(count: 0), Data())
        XCTAssertEqual(try HiddenSpaceCrypto.randomData(count: 33).count, 33)
        XCTAssertEqual(try HiddenSpaceCrypto.randomSecret(count: 0).count, 0)
        XCTAssertNotEqual(try HiddenSpaceCrypto.randomSecret(count: 32).copyData(), try HiddenSpaceCrypto.randomSecret(count: 32).copyData())
    }

    private func hmac(key: Data, _ parts: Data...) -> Data {
        var mac = SHA256MAC(key: [UInt8](key))
        for part in parts {
            mac.update([UInt8](part))
        }
        return Data(mac.finalizeAndWipe())
    }
}
