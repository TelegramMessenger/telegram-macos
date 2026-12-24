import Foundation
import XCTest
@testable import LoomPluginsCore

final class PluginSocketURLTests: XCTestCase {
    func testURLPolicyAcceptsOnlyWSSToPublicHostsOnTheDefaultPort() {
        XCTAssertEqual(LoomPluginSocketURL.url("wss://chat.example.com/room?id=7")?.host, "chat.example.com")
        XCTAssertNotNil(LoomPluginSocketURL.url("wss://chat.example.com:443/"))
        for refused in ["ws://chat.example.com/", "https://chat.example.com/", "wss://localhost/", "wss://127.0.0.1/", "wss://chat.local/",
                        "wss://chat.example.com:8443/", "wss://user:pass@chat.example.com/", "wss://Chat.Example.com/", "WSS://chat.example.com/",
                        "wss://chat.example.com/#frag", "wss://xn--80ak6aa92e.com:444/", "wss://chat.example.com/" + String(repeating: "a", count: 2048)] {
            XCTAssertNil(LoomPluginSocketURL.url(refused), refused)
        }
        XCTAssertTrue(LoomPluginSocketURL.validName("room-1_a"))
        for name in ["", "room 1", "room/1", String(repeating: "a", count: 33)] { XCTAssertFalse(LoomPluginSocketURL.validName(name), name) }
    }
}
