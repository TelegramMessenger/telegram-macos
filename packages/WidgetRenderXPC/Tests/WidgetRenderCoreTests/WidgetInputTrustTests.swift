import XCTest
import WidgetRenderContract

final class WidgetInputTrustTests: XCTestCase {
    private func event(_ trust: inout WidgetInputTrust, _ type: String, trusted: Bool = true, at now: Double = 10) -> WidgetInputTrust.Verdict {
        return trust.admit(type: "event", eventType: type, trusted: trusted, now: now)
    }

    private func gesture(_ trust: inout WidgetInputTrust, at now: Double = 10) -> WidgetInputTrust.Verdict {
        return trust.admit(type: "gesture", eventType: nil, trusted: false, now: now)
    }

    func testNothingIsTrustedBeforeAnyInput() {
        var trust = WidgetInputTrust()
        XCTAssertEqual(event(&trust, "pointerdown"), .drop)
        XCTAssertEqual(event(&trust, "click"), .deliverUntrusted)
        XCTAssertEqual(event(&trust, "keydown"), .drop)
        XCTAssertEqual(event(&trust, "contextmenu"), .drop)
        XCTAssertEqual(gesture(&trust), .drop)
        XCTAssertFalse(trust.allowsMenu(now: 10))
        XCTAssertEqual(event(&trust, "load", trusted: false), .deliver)
        XCTAssertEqual(trust.admit(type: "size", eventType: nil, trusted: false, now: 10), .deliver)
    }

    func testOnePressBuysOneActivationInOrder() {
        var trust = WidgetInputTrust()
        trust.receive(.down, now: 10)
        XCTAssertEqual(gesture(&trust), .deliver)
        XCTAssertEqual(gesture(&trust), .drop)
        for type in ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"] {
            XCTAssertEqual(event(&trust, type), .deliver, type)
        }
        XCTAssertEqual(event(&trust, "click"), .deliverUntrusted)
        XCTAssertEqual(event(&trust, "pointerdown"), .drop)
        XCTAssertEqual(event(&trust, "pointerdown", trusted: false), .drop)
        trust.receive(.up, now: 10)
        XCTAssertEqual(event(&trust, "pointerdown"), .drop)
        trust.receive(.down, now: 10)
        XCTAssertEqual(event(&trust, "pointerdown"), .deliver)
        XCTAssertEqual(gesture(&trust), .drop)
    }

    func testADoubleClickNeedsTheClickBeforeIt() {
        var trust = WidgetInputTrust()
        trust.receive(.down, now: 10)
        XCTAssertEqual(event(&trust, "mouseup"), .deliver)
        XCTAssertEqual(event(&trust, "dblclick"), .deliverUntrusted)
        XCTAssertEqual(event(&trust, "click"), .deliver)
        XCTAssertEqual(event(&trust, "dblclick"), .deliver)
    }

    func testAPressExpiresUnlessItIsHeld() {
        var trust = WidgetInputTrust()
        trust.receive(.down, now: 10)
        XCTAssertEqual(event(&trust, "pointerdown", at: 11), .deliver)
        XCTAssertEqual(event(&trust, "mousedown", at: 11.1), .deliverUntrusted)
        trust.receive(.drag, now: 13)
        XCTAssertEqual(event(&trust, "mousedown", at: 13.5), .deliver)
        XCTAssertTrue(trust.allowsMenu(now: 14))
        XCTAssertFalse(trust.allowsMenu(now: 14.1))
    }

    func testHoverDeliversEventsWithoutTrust() {
        for kind in [WidgetRemoteInput.Kind.move, .scroll, .exit] {
            var trust = WidgetInputTrust()
            trust.receive(kind, now: 10)
            XCTAssertEqual(event(&trust, "pointermove", at: 11), .deliverUntrusted)
            XCTAssertEqual(event(&trust, "pointermove", at: 11.1), .drop)
            XCTAssertEqual(event(&trust, "pointerdown"), .drop)
            XCTAssertEqual(gesture(&trust), .drop)
            XCTAssertFalse(trust.allowsMenu(now: 10))
        }
    }

    func testKeysTrustKeyEventsButNotAClick() {
        var trust = WidgetInputTrust()
        trust.receiveKeys(now: 10)
        XCTAssertEqual(event(&trust, "keydown"), .deliver)
        XCTAssertEqual(event(&trust, "click"), .deliverUntrusted)
        XCTAssertEqual(event(&trust, "pointerdown"), .drop)
    }

    func testAMenuGrantIsSpentRevokedOrExpires() {
        var trust = WidgetInputTrust()
        trust.grantMenu(now: 10)
        XCTAssertEqual(event(&trust, "contextmenu"), .deliver)
        XCTAssertEqual(event(&trust, "contextmenu"), .drop)
        trust.grantMenu(now: 10)
        trust.revokeMenuGrant()
        XCTAssertEqual(event(&trust, "contextmenu"), .drop)
        trust.grantMenu(now: 10)
        XCTAssertEqual(event(&trust, "contextmenu", at: 11.1), .drop)
    }
}
