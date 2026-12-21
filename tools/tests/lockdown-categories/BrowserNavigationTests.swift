import XCTest
@testable import LockdownMode
@testable import LocalAgent

final class LockdownBrowserNavigationTests: XCTestCase {
    func testExistingPageControlsNeverUseTheLinksRule() {
        withDefaults {
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.never, for: .links)
            let browser = BrowserNavigationHarness()
            browser.backList = ["previous"]
            browser.forwardList = ["next"]
            for action in ["reload", "back", "forward"] { browser.navigate(action, target: .null) }
            for action in ["backHistory", "forwardHistory"] {
                for index in [-1, 0, 1] { browser.navigate(action, target: .int(index)) }
            }
            XCTAssertEqual(browser.webView.actions, ["reload", "back", "forward", "previous", "next"])
            XCTAssertEqual([NavigationPrompts.confirmations, NavigationPrompts.blocked], [0, 0])
        }
    }

    func testNewAddressNavigationKeepsBaseBehaviorUntilStricterRule() {
        withDefaults {
            LockdownMode.isEnabled = true
            let browser = BrowserNavigationHarness()
            browser.navigate("address", target: .string("https://example.com/default"))
            XCTAssertEqual(browser.webView.actions, ["https://example.com/default"])
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
            LockdownMode.setRule(.never, for: .links)
            browser.navigate("address", target: .string("https://example.com/never"))
            XCTAssertEqual(browser.webView.actions, ["https://example.com/default"])
            XCTAssertEqual(NavigationPrompts.blocked, 1)
            LockdownMode.isEnabled = false
            browser.navigate("address", target: .string("https://example.com/off"))
            XCTAssertEqual(browser.webView.actions, ["https://example.com/default", "https://example.com/off"])
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
        }
    }

    private func withDefaults(_ test: () -> Void) {
        let suite = "LockdownBrowserNavigationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        NavigationPrompts.confirmations = 0
        NavigationPrompts.blocked = 0
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        test()
    }
}
