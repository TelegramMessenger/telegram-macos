import PortableCrypto
import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif

final class PortableCryptoTests: XCTestCase {
    private typealias GCM = PortableCrypto.AES.GCM

    private func data(_ hex: String) -> Data {
        let digits = Array(hex)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0 ... $0 + 1]), radix: 16)! })
    }

    private func bytes(_ range: ClosedRange<Int>) -> Data {
        return Data((0 ..< Int.random(in: range)).map { _ in UInt8.random(in: 0 ... 255) })
    }

    func testPublishedAnswers() throws {
        XCTAssertEqual(PortableCrypto.SHA256.hash(data: Data("abc".utf8)), self.data("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        XCTAssertEqual(PortableCrypto.HMAC<PortableCrypto.SHA256>.authenticationCode(for: Data("what do ya want for nothing?".utf8), using: PortableCrypto.SymmetricKey(data: Data("Jefe".utf8))), self.data("5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"))
        let key = PortableCrypto.HKDF<PortableCrypto.SHA256>.deriveKey(inputKeyMaterial: PortableCrypto.SymmetricKey(data: Data(repeating: 0x0b, count: 22)), salt: self.data("000102030405060708090a0b0c"), info: self.data("f0f1f2f3f4f5f6f7f8f9"), outputByteCount: 42)
        XCTAssertEqual(key.data, self.data("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
        let box = try GCM.seal(Data(), using: PortableCrypto.SymmetricKey(data: Data(count: 32)), nonce: GCM.Nonce(data: Data(count: 12)), authenticating: Data())
        XCTAssertEqual(box.combined, Data(count: 12) + self.data("530f8afbc74536b9a963b4f1c4cb738b"))
    }

    func testSealedDataOpensOnlyAsItWasSealed() throws {
        for _ in 0 ..< 200 {
            let (keyData, nonce, message, context) = (self.bytes(32 ... 32), self.bytes(12 ... 12), self.bytes(0 ... 100), self.bytes(0 ... 40))
            let key = PortableCrypto.SymmetricKey(data: keyData)
            let sealed = try XCTUnwrap(GCM.seal(message, using: key, nonce: GCM.Nonce(data: nonce), authenticating: context).combined)
            XCTAssertEqual(sealed.count, message.count + 28)
            XCTAssertEqual(try GCM.open(GCM.SealedBox(combined: sealed), using: key, authenticating: context), message)
            var damaged = sealed
            damaged[Int.random(in: 0 ..< damaged.count)] ^= 1 << UInt8.random(in: 0 ... 7)
            XCTAssertThrowsError(try GCM.open(GCM.SealedBox(combined: damaged), using: key, authenticating: context))
            XCTAssertThrowsError(try GCM.open(GCM.SealedBox(combined: sealed), using: key, authenticating: context + [0]))
            XCTAssertThrowsError(try GCM.open(GCM.SealedBox(combined: sealed), using: PortableCrypto.SymmetricKey(data: self.bytes(32 ... 32)), authenticating: context))
            XCTAssertThrowsError(try GCM.open(GCM.SealedBox(combined: sealed.prefix(Int.random(in: 0 ..< sealed.count))), using: key, authenticating: context))
        }
    }

    func testOtherKeyAndNonceSizesAreRefused() throws {
        for count in [0, 11, 13, 16] {
            XCTAssertThrowsError(try GCM.Nonce(data: Data(count: count)))
        }
        for count in [0, 16, 24, 31, 33] {
            XCTAssertThrowsError(try GCM.seal(Data([1]), using: PortableCrypto.SymmetricKey(data: Data(count: count)), nonce: GCM.Nonce(data: Data(count: 12)), authenticating: Data()))
        }
    }

    #if canImport(CryptoKit)
    func testAppleOpensOursAndWeOpenApples() throws {
        for _ in 0 ..< 2000 {
            let (keyData, nonce, message, context) = (self.bytes(32 ... 32), self.bytes(12 ... 12), self.bytes(0 ... 300), self.bytes(0 ... 60))
            let ours = try XCTUnwrap(GCM.seal(message, using: PortableCrypto.SymmetricKey(data: keyData), nonce: GCM.Nonce(data: nonce), authenticating: context).combined)
            let apples = try XCTUnwrap(CryptoKit.AES.GCM.seal(message, using: CryptoKit.SymmetricKey(data: keyData), nonce: CryptoKit.AES.GCM.Nonce(data: nonce), authenticating: context).combined)
            XCTAssertEqual(ours, apples)
            XCTAssertEqual(try GCM.open(GCM.SealedBox(combined: apples), using: PortableCrypto.SymmetricKey(data: keyData), authenticating: context), message)
            XCTAssertEqual(try CryptoKit.AES.GCM.open(CryptoKit.AES.GCM.SealedBox(combined: ours), using: CryptoKit.SymmetricKey(data: keyData), authenticating: context), message)
            XCTAssertEqual(PortableCrypto.SHA256.hash(data: message), Data(CryptoKit.SHA256.hash(data: message)))
            let keyBytes = self.bytes(0 ... 150)
            XCTAssertEqual(PortableCrypto.HMAC<PortableCrypto.SHA256>.authenticationCode(for: message, using: PortableCrypto.SymmetricKey(data: keyBytes)), Data(CryptoKit.HMAC<CryptoKit.SHA256>.authenticationCode(for: message, using: CryptoKit.SymmetricKey(data: keyBytes))))
            let count = Int.random(in: 1 ... 100)
            let derived = CryptoKit.HKDF<CryptoKit.SHA256>.deriveKey(inputKeyMaterial: CryptoKit.SymmetricKey(data: keyData), salt: context, info: nonce, outputByteCount: count)
            let ourDerived = PortableCrypto.HKDF<PortableCrypto.SHA256>.deriveKey(inputKeyMaterial: PortableCrypto.SymmetricKey(data: keyData), salt: context, info: nonce, outputByteCount: count)
            XCTAssertEqual(ourDerived.data.count, derived.bitCount / 8)
            XCTAssertEqual(PortableCrypto.HMAC<PortableCrypto.SHA256>.authenticationCode(for: message, using: ourDerived), Data(CryptoKit.HMAC<CryptoKit.SHA256>.authenticationCode(for: message, using: derived)))
        }
    }
    #endif
}
