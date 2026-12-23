import WebKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class PaymentWebControlTests: XCTestCase {
    func testThePageReportsMessagesAndNavigationsUntilItCloses() throws {
        var setup = PlatformPaymentPageSetup()
        var configured = 0, messages: [(String, Bool)] = [], visited: [String] = []
        setup.script = "function send(text) { window.webkit.messageHandlers.probe.postMessage(text); }"
        setup.messageName = "probe"
        setup.configure = { _ in configured += 1 }
        setup.received = { body, isMainFrame in messages.append((body as? String ?? "", isMainFrame)) }
        setup.decide = { navigation, decision in
            visited.append(navigation.url?.absoluteString ?? "")
            XCTAssertFalse(navigation.isLinkActivation)
            decision(navigation.url?.host != "blocked.invalid")
        }
        let page = try XCTUnwrap(MacPlatform().paymentPage(setup))
        let view = try XCTUnwrap(page.host as? WKWebView)
        XCTAssertFalse(view.allowsLinkPreview)
        XCTAssertEqual(configured, 1)
        let html = "<script>send('hello'); location.href = 'https://blocked.invalid/';</script>"
        page.load(try XCTUnwrap(URL(string: "data:text/html;base64," + Data(html.utf8).base64EncodedString())))
        let end = Date(timeIntervalSinceNow: 20)
        while visited.count < 2 || messages.isEmpty, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertEqual(messages.map(\.0), ["hello"])
        XCTAssertEqual(messages.map(\.1), [true])
        XCTAssertEqual(visited.last, "https://blocked.invalid/")
        page.close()
        XCTAssertNil(view.navigationDelegate)
    }

    func testTheHeadlessPlatformHasNoPaymentPage() {
        XCTAssertNil(Platform.headless().paymentPage(PlatformPaymentPageSetup()))
    }
}
