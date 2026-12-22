import Cocoa
import WebKit
import XCTest
import AppAnalytics; import InputDataUI
import LoomAppKit; import Colors
@testable import LockdownMode
import LoomCore
import LoomUI
@testable import StarsUI
final class PaymentWebLockdownTests: XCTestCase {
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
        XCTAssertNil(PaymentWebControl(session: session, verification: true, changed: { _ in }))
        LockdownMode.isEnabled = false
        let page = try XCTUnwrap(PaymentWebControl(session: session, verification: true, changed: { _ in }))
        let web = page.webView
        XCTAssertTrue(web.navigationDelegate === page)
        page.finish()
        XCTAssertTrue(page.isFinished)
        XCTAssertNil(web.navigationDelegate)
    }
}
