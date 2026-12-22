import XCTest
import InputDataUI
import LoomAppKit
import LoomCore
import TelegramCore
@testable import AuthUI

final class AuthProxyLinkTests: XCTestCase {
    func testProxyLinkBeforeSignInConnectsOnlyAfterConfirmation() {
        UITestBootstrap.install()
        let previous = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = previous }
        var replies: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let server = ProxyServerSettings(host: "proxy.example", port: 1080, connection: .socks5(username: nil, password: nil))

        var connected = 0
        confirmProxyBeforeSignIn(server, for: window) { connected += 1 }
        confirmProxyBeforeSignIn(server, for: window) { connected += 1 }
        XCTAssertEqual(replies.count, 2)
        XCTAssertEqual(connected, 0)

        replies.first?(LoomAsk.answer(button: "cancel", checked: false))
        XCTAssertEqual(connected, 0)
        replies.last?(LoomAsk.answer(button: "ok", checked: false))
        XCTAssertEqual(connected, 1)
    }
}
