import PlatformServices
import XCTest

final class PlatformPasskeyClientDataTests: XCTestCase {
    func testWritesTheClientDataOfBothCeremonies() throws {
        let signIn = try XCTUnwrap(PlatformPasskeyClientData(.signIn, relyingParty: "telegram.org", challenge: Data([251, 255, 254, 1])))
        XCTAssertEqual(String(decoding: signIn.json, as: UTF8.self), #"{"type":"webauthn.get","challenge":"-__-AQ","origin":"https://telegram.org","crossOrigin":false}"#)
        XCTAssertEqual(signIn.relyingParty, "telegram.org")
        XCTAssertEqual(signIn.ceremony, .signIn)
        let registration = try XCTUnwrap(PlatformPasskeyClientData(.registration, relyingParty: "a-1.example", challenge: Data([0])))
        XCTAssertEqual(String(decoding: registration.json, as: UTF8.self), #"{"type":"webauthn.create","challenge":"AA","origin":"https://a-1.example","crossOrigin":false}"#)
    }

    func testRefusesAnythingButAHostName() {
        let label = String(repeating: "a", count: 63)
        for name in ["", ".", "telegram.org.", "Telegram.org", "telegram..org", "-a.org", "a-.org", "a b", "a\"b", "a/b", "a:1", "t\u{e9}l", label + "a", Array(repeating: label, count: 4).joined(separator: ".")] {
            XCTAssertNil(PlatformPasskeyClientData(.signIn, relyingParty: name, challenge: Data([1])), name)
        }
        XCTAssertNotNil(PlatformPasskeyClientData(.signIn, relyingParty: label + ".1", challenge: Data([1])))
        XCTAssertNil(PlatformPasskeyClientData(.signIn, relyingParty: "telegram.org", challenge: Data()))
        XCTAssertNotNil(PlatformPasskeyClientData(.signIn, relyingParty: "telegram.org", challenge: Data(count: 1024)))
        XCTAssertNil(PlatformPasskeyClientData(.signIn, relyingParty: "telegram.org", challenge: Data(count: 1025)))
    }

    func testTheDomainsAreThoseOfTheMacApp() throws {
        let root = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let entitlements = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appendingPathComponent("Telegram-Mac/Telegram-Sandbox.entitlements")), format: nil) as? [String: Any]
        let domains = try XCTUnwrap(entitlements?["com.apple.developer.associated-domains"] as? [String])
        XCTAssertEqual(Set(domains.filter { $0.hasPrefix("webcredentials:") }), Set(PlatformPasskeyDomains.telegram.map { "webcredentials:" + $0 }))
    }
}
