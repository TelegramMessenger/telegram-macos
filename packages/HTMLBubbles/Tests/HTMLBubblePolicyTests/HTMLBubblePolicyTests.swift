import Foundation
import XCTest
@testable import HTMLBubblePolicy

final class HTMLBubblePolicyTests: XCTestCase {
    func testContentSafeArea() {
        XCTAssertEqual(
            HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth: 60.2, timestampHeight: 15.1, overlays: true, rightToLeft: false),
            HTMLContentSafeArea(bottom: 24, cornerLeft: 0, cornerRight: 69)
        )
        XCTAssertEqual(
            HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth: 60.2, timestampHeight: 15.1, overlays: true, rightToLeft: true),
            HTMLContentSafeArea(bottom: 24, cornerLeft: 69, cornerRight: 0)
        )
        XCTAssertEqual(
            HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth: 60, timestampHeight: 16, overlays: false, rightToLeft: false),
            HTMLContentSafeArea()
        )
        XCTAssertEqual(
            HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth: 0, timestampHeight: 16, overlays: true, rightToLeft: false),
            HTMLContentSafeArea()
        )
        XCTAssertEqual(
            HTMLBubbleLayoutPolicy.contentSafeArea(timestampWidth: 400, timestampHeight: 100, overlays: true, rightToLeft: false),
            HTMLContentSafeArea(bottom: 64, cornerLeft: 0, cornerRight: 200)
        )
    }

    func testTwidgetKeyAndPrefixMatching() {
        XCTAssertEqual(HTMLBubbleLayoutPolicy.twidgetKey(width: 320.9, theme: "dark"), "320|dark")
        var layouts = ["240|dark": 100, "320|light": 110, "320|dark": 120]
        XCTAssertEqual(HTMLBubbleLayoutPolicy.matchingLayout(liveKey: "320|dark", layouts: layouts, width: 320.4), 120)
        XCTAssertEqual(HTMLBubbleLayoutPolicy.matchingLayout(liveKey: "320|light", layouts: layouts, width: 320), 110)
        layouts.removeValue(forKey: "320|dark")
        XCTAssertEqual(HTMLBubbleLayoutPolicy.matchingLayout(liveKey: "240|dark", layouts: layouts, width: 320), 110)
        XCTAssertEqual(HTMLBubbleLayoutPolicy.matchingLayout(liveKey: "320|dark", layouts: layouts, width: 320), 110)
        XCTAssertNil(HTMLBubbleLayoutPolicy.matchingLayout(liveKey: nil, layouts: layouts, width: 32))
    }

    func testHeightChangeThreshold() {
        XCTAssertFalse(HTMLBubbleLayoutPolicy.heightChanged(from: 100, to: 0))
        XCTAssertFalse(HTMLBubbleLayoutPolicy.heightChanged(from: 100, to: -10))
        XCTAssertFalse(HTMLBubbleLayoutPolicy.heightChanged(from: 100, to: 100.5))
        XCTAssertTrue(HTMLBubbleLayoutPolicy.heightChanged(from: 100, to: 100.51))
        XCTAssertTrue(HTMLBubbleLayoutPolicy.heightChanged(from: 100, to: 99.49))
    }

    func testNextServiceBackoff() {
        XCTAssertEqual(HTMLBubbleLayoutPolicy.nextServiceBackoff(current: 0), 10)
        XCTAssertEqual(HTMLBubbleLayoutPolicy.nextServiceBackoff(current: 10), 20)
        XCTAssertEqual(HTMLBubbleLayoutPolicy.nextServiceBackoff(current: 200), 300)
        XCTAssertEqual(HTMLBubbleLayoutPolicy.nextServiceBackoff(current: 300), 300)
        XCTAssertEqual(HTMLBubbleLayoutPolicy.nextServiceBackoff(current: 0, start: 1, limit: 5), 1)
    }

    func testContentLinkFiltering() {
        XCTAssertEqual(HTMLBubbleLinks.contentLink("  HTTPS://example.com/x "), "HTTPS://example.com/x")
        XCTAssertNil(HTMLBubbleLinks.contentLink("http://example.com/x"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("file:///etc/passwd"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("data:text/html,<script>1</script>"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("javascript:alert(1)"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("chat:send?text=hi"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("tg://resolve?domain=telegram"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("mailto:a@b.c"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("/relative/path"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("htt\u{0}p://evil"))
        XCTAssertNil(HTMLBubbleLinks.contentLink("https://a.com/\u{7}x"))
    }

    func testContainsBodyTagAndWrap() {
        XCTAssertFalse(HTMLBubbleMarkup.containsBodyTag("div"))
        XCTAssertFalse(HTMLBubbleMarkup.containsBodyTag("<p>hi</p>"))
        XCTAssertTrue(HTMLBubbleMarkup.containsBodyTag("<body>hi</body>"))
        XCTAssertTrue(HTMLBubbleMarkup.containsBodyTag("<BODY class='x'>hi"))

        XCTAssertEqual(
            HTMLBubbleMarkup.wrap("<span>ok</span>", dark: true, outgoing: false, activeKeys: ["a", "b"]),
            "<!doctype html><body class=\"lc-dark lc-in on-a on-b\"><span>ok</span>"
        )
        XCTAssertEqual(
            HTMLBubbleMarkup.wrap("<body>x</body>", dark: false, outgoing: true, activeKeys: []),
            "<!doctype html><body>x</body>"
        )
        XCTAssertEqual(
            HTMLBubbleMarkup.wrap("  <!DOCTYPE html><body>x</body>", dark: false, outgoing: true, activeKeys: []),
            "  <!DOCTYPE html><body>x</body>"
        )
    }

    func testParseChatLink() {
        XCTAssertNil(HTMLBubbleLinks.parseChatLink("https://example.com"))
        let parsed = HTMLBubbleLinks.parseChatLink("chat:send?text=hello&empty")
        XCTAssertEqual(parsed?.0, "send")
        XCTAssertEqual(parsed?.1["text"], "hello")
        XCTAssertEqual(parsed?.1["empty"], "")
    }

    func testEscapeHTML() {
        XCTAssertEqual(HTMLBubbleMarkup.escape("<b>a & c</b>\nd"), "&lt;b&gt;a &amp; c&lt;/b&gt;<br>d")
    }

    func testUserActionGate() {
        var gate = HTMLBubbleUserActionGate()
        XCTAssertFalse(gate.allow(now: 100, sinceInput: 3))
        XCTAssertFalse(gate.allow(now: 100, sinceInput: -0.1))
        XCTAssertTrue(gate.allow(now: 100, sinceInput: 0.1))
        XCTAssertFalse(gate.allow(now: 100.2, sinceInput: 0.1))
        XCTAssertTrue(gate.allow(now: 100.7, sinceInput: 0.1))
        gate.reset()
        XCTAssertTrue(gate.allow(now: 100.8, sinceInput: 0.1))
    }
}
