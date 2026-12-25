import Foundation
import XCTest
@testable import PlatformMac

final class MacBlockCipherTests: XCTestCase {
    private let cipher = MacBlockCipher()

    func testMatchesTheExampleOfSP80038A() throws {
        let key = try XCTUnwrap(Data(base64Encoded: "YD3rEBXKcb4rc67whX13gR81LAc7YQjXLZgQowkU3/Q=")), vector = Data(0 ..< 16)
        let plain = try XCTUnwrap(Data(base64Encoded: "a8G+4i5An5bpPX4Rc5MXKq4tilceA6ycnrdvrEWvjlEwyBxGo1zkEeX7wRkaClLv9p8kRd9PmxetK0F75mw3EA=="))
        let secret = try XCTUnwrap(cipher.encrypt(plain, key: key, vector: vector))
        XCTAssertEqual(secret.dropLast(16).base64EncodedString(), "9YxMBNbl8bp3nqv7X3v71pz8TpZ+24CNZ593e8ZwLH058jNpqdm6z6Uw4mMEIxRhsusF4sOb6fzabBkHjGqdGw==")
        XCTAssertEqual(cipher.decrypt(secret, key: key, vector: vector), plain)
    }

    func testPaddedLengthsGiveTheBytesOfOpenSSL() throws {
        let key = Data(0 ..< 32), vector = Data(100 ..< 116)
        let secrets: [(UInt8, String)] = [
            (0, "95X26IAv0VGgIaQRUNSraQ=="),
            (1, "J8ecI/PIUGUhGJmVDtT55g=="),
            (15, "H2G+I5xdDKvlaTdCVtwYag=="),
            (16, "G03RMqTIQKMpMWSfCOnAQphbH7XnTiwOCxGyK5wKuh0="),
            (17, "G03RMqTIQKMpMWSfCOnAQhG1A2UQr3a1KWhuLxPR/oc="),
        ]
        for (count, text) in secrets {
            let plain = Data(0 ..< count), secret = try XCTUnwrap(Data(base64Encoded: text))
            XCTAssertEqual(cipher.encrypt(plain, key: key, vector: vector), secret)
            XCTAssertEqual(cipher.decrypt(secret, key: key, vector: vector), plain)
            XCTAssertNil(cipher.decrypt(secret.dropLast(), key: key, vector: vector))
        }
        XCTAssertNil(cipher.decrypt(Data(), key: key, vector: vector))
        XCTAssertNil(cipher.encrypt(Data(), key: key.dropLast(), vector: vector))
        XCTAssertNil(cipher.encrypt(Data(), key: key, vector: vector.dropLast()))
    }
}
