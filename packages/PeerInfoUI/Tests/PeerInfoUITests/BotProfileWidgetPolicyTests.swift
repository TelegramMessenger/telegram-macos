import XCTest
@testable import PeerInfoUI
@testable import LockdownMode

final class BotProfileWidgetPolicyTests: XCTestCase {
    func testRestrictedMiniAppsStartOnNativeInfoBeforeCreatingAProfileWidget() {
        let suite = "BotProfileWidgetPolicyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        XCTAssertFalse(UserInfoState().showsBotInfo)
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.ask, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertTrue(UserInfoState().showsBotInfo)
        XCTAssertTrue(UserInfoState(editingState: nil, savingData: false, updatingPhotoState: nil, suggestingPhotoState: nil, businessHoursRevealed: false, businessHoursDisplayMyTimezone: true).showsBotInfo)
        LockdownMode.setRule(.allow, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
        LockdownMode.isEnabled = false
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
    }

    func testPrivacyPolicyAcceptsOnlyWebLinks() {
        XCTAssertNotNil(BotProfileWidgetPolicy.privacyPolicyURL("https://example.com/privacy"))
        XCTAssertNotNil(BotProfileWidgetPolicy.privacyPolicyURL("http://example.com/privacy"))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL("javascript:alert(1)"))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL("file:///etc/passwd"))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL(nil))
        XCTAssertNil(BotProfileWidgetPolicy.privacyPolicyURL(""))
    }

    func testTheWidgetFillsTheProfileUnderTheNavigationBar() {
        XCTAssertEqual(BotProfileWidgetPolicy.contentSafeAreaTop, Double(BotProfileWidgetPolicy.navigationBarHeight))
        XCTAssertEqual(BotProfileWidgetPolicy.viewportHeight(profileHeight: 800), 800 - BotProfileWidgetPolicy.cardInset * 2)
        XCTAssertEqual(BotProfileWidgetPolicy.viewportHeight(profileHeight: 0), 1)
    }
}
