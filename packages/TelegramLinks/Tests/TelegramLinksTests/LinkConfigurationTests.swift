import XCTest
import TelegramCore
@testable import TelegramLinks

final class LinkConfigurationTests: XCTestCase {
    func testURLAuthenticationDomainsRequireAutologinSettings() {
        let domains = ["t.me", "Example.org", "t.me"]
        XCTAssertEqual(linkAuthenticationDomains(in: .defaultValue), [])
        let incompleteSettings: [(Any?, Any?)] = [
            (nil, nil),
            ("token", nil),
            (nil, ["t.me"]),
            (7, ["t.me"]),
            ("token", "t.me"),
        ]
        for (token, autologinDomains) in incompleteSettings {
            var entries: [String: Any] = ["url_auth_domains": domains]
            entries["autologin_token"] = token
            entries["autologin_domains"] = autologinDomains
            XCTAssertEqual(linkAuthenticationDomains(in: configuration(entries)), [])
        }
        XCTAssertEqual(linkAuthenticationDomains(in: configuration([
            "autologin_token": "",
            "autologin_domains": [String](),
            "url_auth_domains": domains,
        ])), domains)
    }

    func testInvalidAuthenticationDomainsAreIgnored() {
        for domains in ["t.me", ["t.me", 7]] as [Any] {
            XCTAssertEqual(linkAuthenticationDomains(in: configuration([
                "autologin_token": "token",
                "autologin_domains": ["t.me"],
                "url_auth_domains": domains,
            ])), [])
        }
    }

    private func configuration(_ entries: [String: Any]) -> AppConfiguration {
        var configuration = AppConfiguration.defaultValue
        configuration.data = JSON(dictionary: entries)
        return configuration
    }
}
