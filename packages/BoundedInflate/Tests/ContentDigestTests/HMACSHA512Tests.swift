import ContentDigest
import XCTest

final class HMACSHA512Tests: XCTestCase {
    func testPublishedCodes() {
        let long = [UInt8](repeating: 0xaa, count: 131)
        let cases: [(key: [UInt8], text: String, code: String)] = [
            ([UInt8](repeating: 0x0b, count: 20), "Hi There",
             "87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cdedaa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854"),
            ([UInt8]("Jefe".utf8), "what do ya want for nothing?",
             "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737"),
            (long, "Test Using Larger Than Block-Size Key - Hash Key First",
             "80b24263c7c1a3ebb71493c1dd7be8b49b46d1f41b4aeec1121b013783f8f3526b56d037e05f2598bd0fd2215d6a1e5295e64f73f63f0aec8b915a985d786598"),
            (long, "This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.",
             "e37b6a775dc87dbaa4dfa9f96e5e3ffddebd71f8867289865df5a32d20cdc944b6022cac3c4982b10d5eeb55c3e4de15134676fb6de0446065c97440fa8c6a58"),
        ]
        for item in cases {
            XCTAssertEqual(SHA256Digest.hexadecimal(HMACSHA512.authenticate([UInt8](item.text.utf8), key: item.key)), item.code)
        }
    }

    func testKeysAroundTheBlockLength() {
        let codes = [
            (0, "08fce52f6395d59c2a3fb8abb281d74ad6f112b9a9c787bcea290d94dadbc82b2ca3e5e12bf2277c7fedbb0154d5493e41bb7459f63c8e39554ea3651b812492"),
            (127, "9ef8ee8331cf6d984315ce149de88adc906315012cf5124ac905644b1ae3c78b06bbe4356de70829f0c7c66bace1de5eee72454d69c600ba0c6342fea78b93c3"),
            (128, "09e8b25a533757b91bf999fcbeac8508f1c072880ef4249615cb761e9e70010cd6ba08c16d6e2b02f6cd49aec8f7e08f621177eb36fb0146e235ed8594a143ae"),
            (129, "3ac604d90d84b2c5d5b85427169299bfb258d1f00803e40723f8fa85b3a13e0267a0d3689fdc97826679015fca6baff752bacc5184845d939ba34a57de1263c7"),
        ]
        for (count, code) in codes {
            let key = (0..<count).map { UInt8(truncatingIfNeeded: $0) }
            XCTAssertEqual(SHA256Digest.hexadecimal(HMACSHA512.authenticate(Array("message".utf8), key: key)), code, "\(count)")
        }
    }
}
