import XCTest
import TelegramCore
import WidgetSandbox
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
        for rule in [LockdownMode.Rule.never] {
            LockdownMode.setRule(rule, for: .miniApps)
            XCTAssertTrue(UserInfoState().showsBotInfo)
            XCTAssertTrue(UserInfoState(editingState: nil, savingData: false, updatingPhotoState: nil, suggestingPhotoState: nil, businessHoursRevealed: false, businessHoursDisplayMyTimezone: true).showsBotInfo)
        }
        LockdownMode.setRule(.allow, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
        LockdownMode.isEnabled = false
        LockdownMode.setRule(.never, for: .miniApps)
        XCTAssertFalse(UserInfoState().showsBotInfo)
    }

    private func widget(payload: Data = Data([1]), canQuery: Bool = false, backgroundQuery: Bool = false, chatData: Data? = nil, publicData: Data? = nil) -> BotProfileWidget {
        return BotProfileWidget(canQuery: canQuery, backgroundQuery: backgroundQuery, payload: payload, publicData: publicData, publicDataHash: nil, chatData: chatData)
    }

    func testMenuKeepsTheDestructiveItemLast() {
        let items = BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: false, isBlocked: false, hasUsername: true)
        XCTAssertEqual(items, [.viewInfo, .openChat, .search, .mute(isMuted: false), .invite, .share, .privacyPolicy, .report, .stopBot(isBlocked: false)])
    }

    func testMenuReflectsMuteAndBlockState() {
        let items = BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: true, isBlocked: true, hasUsername: true)
        XCTAssertTrue(items.contains(.mute(isMuted: true)))
        XCTAssertTrue(items.contains(.stopBot(isBlocked: true)))
    }

    func testShareNeedsAUsername() {
        XCTAssertFalse(BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: false, isBlocked: false, hasUsername: false).contains(.share))
    }

    func testOwnBotKeepsOnlyNavigationItems() {
        XCTAssertEqual(BotProfileWidgetPolicy.menuItems(isSelf: true, isMuted: false, isBlocked: false, hasUsername: true), [.viewInfo, .openChat, .search])
    }

    func testInfoScreenMenuOffersTheWayBackToTheWidget() {
        let items = BotProfileWidgetPolicy.menuItems(isSelf: false, isMuted: false, isBlocked: false, hasUsername: true, showsInfo: true)
        XCTAssertEqual(items, [.viewWidget, .openChat, .search, .mute(isMuted: false), .invite, .share, .privacyPolicy, .report, .stopBot(isBlocked: false)])
    }

    func testHostIsRecreatedOnlyWhenPayloadOrFlagsChange() {
        let base = widget(payload: Data([1]), canQuery: false)
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: nil, next: base))
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([2]), canQuery: false)))
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([1]), canQuery: true)))
        XCTAssertTrue(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([1]), canQuery: false, backgroundQuery: true)))
        XCTAssertFalse(BotProfileWidgetPolicy.needsNewHost(previous: base, next: widget(payload: Data([1]), canQuery: false, chatData: Data("c".utf8), publicData: Data("p".utf8))))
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
        let area = BotProfileWidgetPolicy.contentSafeArea()
        XCTAssertEqual(area, WidgetContentSafeArea(top: Double(BotProfileWidgetPolicy.navigationBarHeight)))
        XCTAssertEqual(BotProfileWidgetPolicy.viewportHeight(profileHeight: 800), 800 - BotProfileWidgetPolicy.cardInset * 2)
        XCTAssertEqual(BotProfileWidgetPolicy.viewportHeight(profileHeight: 0), 1)
    }
}
