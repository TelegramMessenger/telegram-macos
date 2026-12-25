import Cocoa
import WebKit
import XCTest
import AppAnalytics; import InputDataUI
@testable import LockdownMode
import LoomCore
import LoomUI
import PlatformServices
@testable import StarsUI
extension PaymentWebLockdownTests {
    func testLockdownBlocksPaymentWebAndClosingStopsNavigation() throws {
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
        let session = PaymentWebSession("about:blank", analytics: Analytics.shared.unresolvedContext())
        XCTAssertNil(PaymentWebPage(session: session, verification: true, changed: { _ in }))
        LockdownMode.isEnabled = false
        let page = try XCTUnwrap(PaymentWebPage(session: session, verification: true, changed: { _ in }))
        let web = try XCTUnwrap(page.web?.host as? WKWebView)
        XCTAssertNotNil(web.navigationDelegate)
        page.finish()
        XCTAssertTrue(page.isFinished)
        XCTAssertNil(web.navigationDelegate)
    }
}
