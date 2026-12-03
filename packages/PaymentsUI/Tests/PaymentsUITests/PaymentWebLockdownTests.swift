import Cocoa
import WebKit
import XCTest
import InputDataUI
import TGUIKit
@testable import LockdownMode
import LoomCore
import LoomUI
@testable import PaymentsUI

final class PaymentWebLockdownTests: XCTestCase {
    func testNeverShowsTheExplanationAndBuildsNoPageWhileOffBuildsThePaymentPage() {
        UITestBootstrap.install()
        let suite = "PaymentWebLockdownTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .webPayments)
        let blocked = PaymentWebLoomLibrary.make(url: "about:blank", intent: .externalVerification { _ in })
        XCTAssertEqual(blocked.state["blocked"], .bool(true))
        XCTAssertEqual(blocked.state["title"], .string("Checkout.WebConfirmation.Title"))
        XCTAssertEqual(blocked.meta["analytics"], .string("payments.verification"))
        XCTAssertNil(PaymentWebControl(url: "about:blank", intent: .externalVerification { _ in }, session: PaymentWebSession(), changed: { _ in }))

        LockdownMode.isEnabled = false
        let allowed = PaymentWebLoomLibrary.make(url: "about:blank", intent: .addPaymentMethod { _ in })
        XCTAssertEqual(allowed.state["blocked"], .bool(false))
        XCTAssertEqual(allowed.state["title"], .string("Checkout.NewCard.Title"))
        XCTAssertEqual(allowed.meta["analytics"], .string("payments.card"))
        let control = PaymentWebControl(url: "about:blank", intent: .externalVerification { _ in }, session: PaymentWebSession(), changed: { _ in })
        XCTAssertTrue(control?.view.subviews.first is WKWebView)
    }

    func testClosingFinishesTheSessionBeforeTheModalLeavesItsWindow() throws {
        try withPresentedPaymentWeb { web, modal, _, window in
            XCTAssertFalse(web.session.isFinished)
            let webView = try XCTUnwrap(firstWebView(in: modal.view))
            XCTAssertTrue(webView.window === window)
            XCTAssertTrue(modal.firstResponder() === webView)
            XCTAssertEqual(modal.returnKeyAction(), .rejected)

            modal.close(animationType: .noneDelayed(duration: 0))

            XCTAssertTrue(web.session.isFinished)
            XCTAssertTrue(webView.window === window)
        }
    }

    func testPaymentWebUsesTheBetaWindowGeometry() throws {
        try withPresentedPaymentWeb { _, modal, presentation, _ in
            XCTAssertTrue(modal.shouldCloseAllTheSameModals)
            XCTAssertFalse(modal.headerEdgeOnlyWhenActive)
            let cases: [(NSSize, CGFloat)] = [
                (NSSize(width: 500, height: 700), 500),
                (NSSize(width: 400, height: 620), 500),
                (NSSize(width: 400, height: 550), 480),
                (NSSize(width: 350, height: 500), 430),
            ]
            for (windowSize, webHeight) in cases {
                modal.measure(size: windowSize)
                XCTAssertEqual(modal.view.frame.size, NSSize(width: 380, height: webHeight + 56))
                XCTAssertEqual(presentation.containerView.frame.size, NSSize(width: 382, height: webHeight + 58))
            }
        }
    }

    private func withPresentedPaymentWeb(_ body: (PaymentWebLoomLibrary.Screen, LoomModalController, Modal, Window) throws -> Void) throws {
        UITestBootstrap.install()
        let suite = "PaymentWebModalTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previousDefaults = LockdownMode.defaults
        LockdownMode.defaults = defaults
        LockdownMode.isEnabled = false
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previousDefaults
        }
        let web = PaymentWebLoomLibrary.make(url: "about:blank", intent: .externalVerification { _ in
            XCTFail("A blank fixture must never complete verification")
        })
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let modal = try XCTUnwrap(makePaymentWebModal(web, environment: environment, account: nil))
        let frame = NSRect(x: 0, y: 0, width: 500, height: 700)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = View(frame: frame)
        defer { window.close() }
        let presentation = Modal(controller: modal, for: window, animated: false, isOverlay: false, animationType: .bottomToCenter)
        defer { presentation.close(animationType: .noneDelayed(duration: 0)) }
        presentation.show()
        modal.screen.loomView?.updateNow()
        try body(web, modal, presentation, window)
    }

    private func firstWebView(in view: NSView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap { self.firstWebView(in: $0) }.first
    }
}
