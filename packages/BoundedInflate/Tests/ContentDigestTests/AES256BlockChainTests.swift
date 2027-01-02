@testable import ContentDigest
import XCTest

final class AES256BlockChainTests: XCTestCase {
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
