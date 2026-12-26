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

    func testPublishedDerivedKeys() {
        let cases: [(password: String, salt: String, iterations: Int, key: String)] = [
            ("password", "salt", 1, "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"),
            ("password", "salt", 2, "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43"),
            ("password", "salt", 4096, "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a"),
            ("passwd", "salt", 1, "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"),
            ("Password", "NaCl", 80000, "4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56"),
        ]
        for item in cases {
            let key = SHA256MAC.derivedKey(password: [UInt8](item.password.utf8), salt: [UInt8](item.salt.utf8), iterations: item.iterations)
            XCTAssertEqual(SHA256Digest.hexadecimal(key), item.key)
        }
    }

    func testFinalizeAndWipeMatchesAuthenticateAndResetsState() {
        let key = [UInt8](repeating: 0xaa, count: 131)
        let message = [UInt8]("Test Using Larger Than Block-Size Key - Hash Key First".utf8)
        let emptyDoubleHash = SHA256Digest.hash(SHA256Digest.hash([]))

        var mac = SHA256MAC(key: key)
        mac.update(Array(message.prefix(12)))
        mac.update(Array(message.dropFirst(12)))
        let tag = mac.finalizeAndWipe()
        XCTAssertEqual(tag.count, SHA256MAC.byteCount)
        XCTAssertEqual(SHA256Digest.hexadecimal(tag), "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
        XCTAssertEqual(mac.finalize(), emptyDoubleHash)

        var wiped = SHA256MAC(key: key)
        wiped.update(message)
        wiped.wipe()
        XCTAssertEqual(wiped.finalize(), emptyDoubleHash)
    }
}
