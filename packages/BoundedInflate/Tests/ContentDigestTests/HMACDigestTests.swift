import ContentDigest
import XCTest

final class HMACDigestTests: XCTestCase {
    func testPublishedCodes() {
        let long = [UInt8](repeating: 0xaa, count: 131)
        let cases: [(key: [UInt8], text: String, code: String)] = [
            ([UInt8](repeating: 0x0b, count: 20), "Hi There", "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"),
            ([UInt8]("Jefe".utf8), "what do ya want for nothing?", "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"),
            (long, "Test Using Larger Than Block-Size Key - Hash Key First", "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"),
        ]
        for item in cases {
            XCTAssertEqual(SHA256Digest.hexadecimal(HMACDigest.authenticate([UInt8](item.text.utf8), key: item.key)), item.code)
        }
    }

    func testUpdatesInPiecesMatchOneUpdate() {
        let key = [UInt8](0 ..< 64), bytes = (0 ..< 300).map { UInt8(truncatingIfNeeded: $0) }
        var mac = HMACDigest(key: key)
        for start in stride(from: 0, to: bytes.count, by: 37) {
            mac.update(Array(bytes[start ..< min(start + 37, bytes.count)]))
        }
        XCTAssertEqual(mac.finalize(), HMACDigest.authenticate(bytes, key: key))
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
            let key = HMACDigest.derivedKey(password: [UInt8](item.password.utf8), salt: [UInt8](item.salt.utf8), iterations: item.iterations)
            XCTAssertEqual(SHA256Digest.hexadecimal(key), item.key)
        }
    }
}
