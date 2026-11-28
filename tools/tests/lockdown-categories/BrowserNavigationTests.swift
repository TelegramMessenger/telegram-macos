import XCTest
@testable import LockdownMode
@testable import LocalAgent

final class LockdownBrowserNavigationTests: XCTestCase {
    func testExistingPageControlsNeverUseTheLinksRule() {
        withDefaults {
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.never, for: .links)
            let browser = BrowserNavigationHarness()
            browser.reload()
            browser.navigateBack()
            browser.navigateForward()
            browser.navigateTo(historyItem: BrowserContentState.HistoryItem(webItem: "history"))
            XCTAssertEqual(browser.webView.actions, ["reload", "back", "forward", "history"])
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
            XCTAssertEqual(NavigationPrompts.blocked, 0)
        }
    }

    func testNewAddressNavigationKeepsBaseBehaviorUntilStricterRule() {
        withDefaults {
            LockdownMode.isEnabled = true
            let browser = BrowserNavigationHarness()
            browser.navigateTo(address: "https://example.com/default")
            XCTAssertEqual(browser.webView.actions, ["https://example.com/default"])
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
            LockdownMode.setRule(.never, for: .links)
            browser.navigateTo(address: "https://example.com/never")
            XCTAssertEqual(browser.webView.actions, ["https://example.com/default"])
            XCTAssertEqual(NavigationPrompts.blocked, 1)
            LockdownMode.isEnabled = false
            browser.navigateTo(address: "https://example.com/off")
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
