import Cocoa
import WebKit
import XCTest
@testable import LockdownMode
@testable import PaymentsUI

final class PaymentWebLockdownTests: XCTestCase {
    func testNeverBuildsAnAccessibleExplanationAndOffBuildsThePaymentPage() {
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
        let blocked = PaymentWebInteractionController(url: "about:blank", intent: .externalVerification { _ in }).initializer()
        XCTAssertFalse(blocked is WKWebView)
        let text = blocked.subviews.compactMap { $0 as? NSTextField }.first
        XCTAssertEqual(text?.accessibilityRole(), .staticText)
        XCTAssertEqual(text?.accessibilityLabel(), text?.stringValue)
        XCTAssertFalse(text?.stringValue.isEmpty ?? true)

        LockdownMode.isEnabled = false
        let allowed = PaymentWebInteractionController(url: "about:blank", intent: .externalVerification { _ in }).initializer()
        XCTAssertTrue(allowed is WKWebView)
    }
}
