import Foundation
import NetworkPrimitives
import PlatformServices
import XCTest

final class EnvironmentTests: XCTestCase {
    func testTheServerIsToldTheLanguageOfTheSystem() throws {
        let environment = MTApiEnvironment().withUpdatedLangPackCode("en"), language = SystemLanguage.current.regionalIdentifier
        XCTAssertEqual(environment.systemLangCode, language)
        XCTAssertTrue(try XCTUnwrap(environment.apiInitializationHash).contains("&langCode=\(language)&"))
    }

    func testStoredAndPrintedProxiesHoldNoCredentials() throws {
        func proxy(_ host: String, _ port: UInt16, user: String? = nil, password: String? = nil, secret: Data? = nil, web: Bool = false, http: Bool = false) -> MTSocksProxySettings {
            MTSocksProxySettings(ip: host, port: port, username: user, password: password, secret: secret, webProxy: web, httpProxy: http)
        }
        let key = Data(0 ..< 16)
        let proxies = [
            proxy("proxy.example.com", 1080, user: "sampleuser", password: "samplepassword"), proxy("proxy.example.com", 443, secret: key), proxy("proxy.example.com", 443, secret: Data([0xdd]) + key, web: true),
            proxy("proxy.example.org", 1080, user: "sampleuser", password: "samplepassword"), proxy("proxy.example.com", 1081, user: "sampleuser", password: "samplepassword"),
            proxy("proxy.example.com", 1080, user: "sampleuser", password: "samplepassword", http: true),
        ]
        let hashes = try proxies.map { try XCTUnwrap(MTApiEnvironment().withUpdatedSocksProxySettings($0).apiInitializationHash) }
        XCTAssertEqual(Set(hashes).count, proxies.count, "the server hears about every other proxy")
        for text in hashes + proxies.map(\.description) {
            for credential in ["sampleuser", "samplepassword", "00010203"] { XCTAssertFalse(text.contains(credential), text) }
        }
    }
}
