import PlatformServices
import XCTest

final class PlatformPasskeyClientDataTests: XCTestCase {
    func testWritesTheClientDataOfBothCeremonies() throws {
        let signIn = try XCTUnwrap(PlatformPasskeyClientData(.signIn, relyingParty: "telegram.org", challenge: Data([251, 255, 254, 1])))
        XCTAssertEqual(String(decoding: signIn.json, as: UTF8.self), #"{"type":"webauthn.get","challenge":"-__-AQ","origin":"https://telegram.org","crossOrigin":false}"#)
        XCTAssertEqual(signIn.relyingParty, "telegram.org")
        let registration = try XCTUnwrap(PlatformPasskeyClientData(.registration, relyingParty: "telegram.org", challenge: Data([0])))
        XCTAssertEqual(String(decoding: registration.json, as: UTF8.self), #"{"type":"webauthn.create","challenge":"AA","origin":"https://telegram.org","crossOrigin":false}"#)
    }

    func testRefusesEveryNameButTelegram() {
        for name in ["", ".", "telegram.org.", "Telegram.org", "a.telegram.org", "telegram.org.example", "nottelegram.org", "example.org", "telegram.org:80", "telegram.org/", "https://telegram.org", "telegram.org\0", "telegram.org\",\"b", "t\u{435}legram.org"] {
            XCTAssertNil(PlatformPasskeyClientData(.signIn, relyingParty: name, challenge: Data([1])), name)
            XCTAssertNil(PlatformPasskeyClientData(.registration, relyingParty: name, challenge: Data([1])), name)
        }
        XCTAssertNil(PlatformPasskeyClientData(.signIn, relyingParty: "telegram.org", challenge: Data()))
    }
}
