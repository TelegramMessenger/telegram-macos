import XCTest
import InputDataUI
import Foundation
import LoomCore
import PlatformServices
import TelegramCore
@testable import AuthUI

final class AuthProxyLinkTests: XCTestCase {
    private final class Window: PlatformWindow {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        let isKeyWindow = true, canBecomeKey = true, isExposed = true
        let windowNumber = 1, backingScaleFactor: CGFloat = 2
        let visibleScreenFrame: CGRect? = nil, contentHost: PlatformHost? = nil
        let pointerLocation = CGPoint.zero
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    func testProxyLinkBeforeSignInConnectsOnlyAfterConfirmation() {
        UITestBootstrap.install()
        let previous = LoomAsk.presentProvider
        defer { LoomAsk.presentProvider = previous }
        var replies: [(Value) -> Void] = []
        LoomAsk.presentProvider = { _, _, _, _, _, _, _, reply in replies.append(reply) }
        let window = Window()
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
