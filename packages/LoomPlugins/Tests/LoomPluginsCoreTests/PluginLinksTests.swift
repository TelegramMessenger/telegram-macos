import Foundation
import XCTest
@testable import LoomPluginsCore

final class PluginLinksTests: XCTestCase {
    func testDestinationGrants() throws {
        let grants: Set<String> = ["links:docs.example.com", "links:telegram"]
        for (raw, active, expected): (String, Set<String>, String?) in [
            ("https://docs.example.com/guide", [], nil), ("https://docs.example.com/guide", grants, "links:docs.example.com"),
            ("https://other.example.com", grants, nil), ("tg://resolve?domain=test", ["links:*"], nil),
            ("tg://join?invite=abc", ["links:telegram"], "links:telegram"), ("https://t.me/durov", ["links:telegram"], "links:telegram"),
            ("https://telegram.dog/durov", ["links:telegram"], "links:telegram"), ("https://t.me/durov", ["links:t.me"], "links:t.me"),
            ("https://durov.t.me", ["links:telegram"], nil), ("https://durov.t.me", ["links:*"], "links:*"),
            ("https://example.com", ["links:telegram"], nil)
        ] {
            XCTAssertEqual(LoomPluginLinks.grant(for: try XCTUnwrap(URL(string: raw)), grants: active), expected, raw)
        }
        XCTAssertTrue(LoomPluginLinks.isTelegram(URL(string: "https://T.me/durov")!))
        XCTAssertFalse(LoomPluginLinks.isTelegram(URL(string: "https://durov.t.me")!))
        XCTAssertFalse(LoomPluginLinks.isTelegram(URL(string: "https://core.telegram.org")!))
    }

    func testExternalURLs() {
        for raw in ["file:///tmp/a", "custom://example.com/foo", "https://name@example.com", "tg://plugin?id=org.example.demo&route=open",
                    "tg:resolve?domain=help", "tg://resolve:80?domain=help", "tg://resolve?domain=help#start", "tg://user:pw@resolve?domain=help",
                    "tg://" + String(repeating: "a", count: 33), "tg://re%20solve?domain=help", "tg://resolve\\x?domain=help"] {
            XCTAssertNil(LoomPluginLinks.validatedExternalURL(raw), raw)
        }
        for raw in ["http://example.com", "tg://resolve?domain=help", "tg://resolve?domain=help&start=1", "tg://join?invite=AbC_1",
                    "tg://settings/privacy", "tg://msg_url?url=https%3A%2F%2Fexample.com", "tg://addstickers?set=Animals", "https://t.me/durov/1"] {
            XCTAssertNotNil(LoomPluginLinks.validatedExternalURL(raw), raw)
        }
    }
}
