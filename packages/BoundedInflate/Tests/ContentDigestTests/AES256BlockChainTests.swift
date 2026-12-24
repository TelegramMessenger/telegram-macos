@testable import ContentDigest
import XCTest

final class AES256BlockChainTests: XCTestCase {
    private func bytes(_ text: String) -> [UInt8] {
        let digits = text.compactMap(\.hexDigitValue)
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
    }

    func testMatchesTheExampleOfSP80038A() {
        let chain = AES256BlockChain(key: bytes("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")), vector = [UInt8](0 ..< 16)
        let plain = bytes("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710")
        let secret = bytes("f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b")
        XCTAssertEqual(chain.encrypt(plain, vector: vector), secret)
        XCTAssertEqual(chain.decrypt(secret, vector: vector), plain)
        XCTAssertEqual(chain.encrypt([], vector: vector), [])
        XCTAssertEqual(chain.decrypt([], vector: vector), [])
    }

    func testMatchesTheExampleOfFIPS197() {
        let chain = AES256BlockChain(key: [UInt8](0 ..< 32)), empty = [UInt8](repeating: 0, count: 16)
        XCTAssertEqual(chain.encrypt(bytes("00112233445566778899aabbccddeeff"), vector: empty), bytes("8ea2b7ca516745bfeafc49904b496089"))
        XCTAssertEqual(chain.decrypt(bytes("8ea2b7ca516745bfeafc49904b496089"), vector: empty), bytes("00112233445566778899aabbccddeeff"))
    }

    func testDecryptsWhatItEncrypted() {
        for count in 0 ..< 20 {
            func random(_ count: Int) -> [UInt8] { (0 ..< count).map { _ in UInt8.random(in: 0 ... 255) } }
            let chain = AES256BlockChain(key: random(32)), vector = random(16), plain = random(count * 16)
            XCTAssertEqual(chain.decrypt(chain.encrypt(plain, vector: vector), vector: vector), plain)
        }
    }
}
