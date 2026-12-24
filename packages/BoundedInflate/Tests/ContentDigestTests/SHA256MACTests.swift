import ContentDigest
import XCTest

final class SHA256MACTests: XCTestCase {
    func testMatchesTheExamplesOfRFC4231() {
        let examples: [([UInt8], [UInt8], String)] = [
            ([UInt8](repeating: 0x0b, count: 20), [UInt8]("Hi There".utf8), "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
            ([UInt8]("Jefe".utf8), [UInt8]("what do ya want for nothing?".utf8), "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
            ([UInt8](repeating: 0xaa, count: 20), [UInt8](repeating: 0xdd, count: 50), "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe"),
            ([UInt8](repeating: 0xaa, count: 131), [UInt8]("Test Using Larger Than Block-Size Key - Hash Key First".utf8), "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
        ]
        for (key, message, expected) in examples {
            var mac = SHA256MAC(key: key)
            XCTAssertEqual(SHA256Digest.hexadecimal(mac.authenticate(message)), expected)
            mac.update(Array(message.prefix(3)))
            mac.update(Array(message.dropFirst(3)))
            XCTAssertEqual(SHA256Digest.hexadecimal(mac.finalize()), expected)
        }
    }
}
