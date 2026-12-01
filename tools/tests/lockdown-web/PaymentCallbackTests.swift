import XCTest
@testable import LockdownMode
@testable import LockdownWebPolicyHarness

final class PaymentCallbackTests: XCTestCase {
    private func withStoredRules(_ test: () -> Void) {
        let suite = "PaymentCallbackTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        for stored in [nil, "never", "allow", "ask", "invalid", true] as [Any?] {
            defaults.removePersistentDomain(forName: suite)
            if let stored {
                defaults.set(stored, forKey: "lockdown_mode_rule_webPayments")
            }
            test()
        }
    }

    func testEnablingLockdownKeepsAnInFlightSubmissionCallback() {
        withStoredRules {
            var tokens: [BotCheckoutPaymentWebToken] = []
            let host = PaymentCallbackHost(intent: .addPaymentMethod { tokens.append($0) })
            LockdownMode.isEnabled = true
            let message = WKScriptMessage(body: [
                "eventName": "payment_form_submit",
                "eventData": "{\"title\":\"Card\",\"credentials\":{\"id\":\"token\"}}"
            ])
            host.submit(message)
            XCTAssertEqual(tokens.count, 1)
            XCTAssertEqual(tokens.first?.title, "Card")
            XCTAssertEqual(tokens.first?.data, "{\"id\":\"token\"}")
            XCTAssertEqual(host.closed, 1)
            host.submit(message)
            XCTAssertEqual(tokens.count, 1)
        }
    }

    func testEnablingLockdownKeepsAnInFlightVerificationCallback() {
        withStoredRules {
            var verified: [Bool] = []
            let host = PaymentCallbackHost(intent: .externalVerification { verified.append($0) })
            LockdownMode.isEnabled = true
            let navigation = WKNavigationAction(url: "https://telegram.me/payment/complete")
            var decisions: [WKNavigationActionPolicy] = []
            host.webView(WKWebView(), decidePolicyFor: navigation) { decisions.append($0) }
            XCTAssertEqual(verified, [true])
            XCTAssertEqual(decisions, [.cancel])
            XCTAssertEqual(host.closed, 1)
            host.webView(WKWebView(), decidePolicyFor: navigation) { decisions.append($0) }
            XCTAssertEqual(verified, [true])
            XCTAssertEqual(decisions, [.cancel, .cancel])
        }
    }

    func testEnablingLockdownKeepsAnInFlightPaymentNavigation() {
        withStoredRules {
            let host = PaymentCallbackHost(intent: .externalVerification { _ in XCTFail() })
            LockdownMode.isEnabled = true
            var decisions: [WKNavigationActionPolicy] = []
            host.webView(WKWebView(), decidePolicyFor: WKNavigationAction(url: "https://payments.example/verify")) {
                decisions.append($0)
            }
            XCTAssertEqual(decisions, [.allow])
            XCTAssertEqual(host.closed, 0)
        }
    }
}
