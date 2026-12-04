import XCTest
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
@testable import QuickSwitcher

final class QuickSwitcherAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.quickSwitcherNavigateToChat)
        AppActions.unregister(.quickSwitcherNavigateToChatWithFocus)
        AppActions.unregister(.quickSwitcherRecentlyPeerUsed)
        AppActions.unregister(.quickSwitcherOpenForumTopic)
        AppActions.unregister(.quickSwitcherInAppLink)
        AppActions.unregister(.quickSwitcherForumChatListView)
        AppActions.unregister(.quickSwitcherShowAccountsLimit)
        AppActions.unregister(.quickSwitcherMakeTopicIconFile)
        super.tearDown()
    }

    func testQuickSwitcherAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation), Void>.quickSwitcherNavigateToChat.name, "quickSwitcher.navigateToChat")
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation, MessageId?), Void>.quickSwitcherNavigateToChatWithFocus.name, "quickSwitcher.navigateToChatWithFocus")
        XCTAssertEqual(AppAction<Void, [PeerId]>.quickSwitcherRecentlyPeerUsed.name, "quickSwitcher.recentlyPeerUsed")
        XCTAssertEqual(AppAction<(Int64, PeerId, Bool), Signal<Bool, NoError>>.quickSwitcherOpenForumTopic.name, "quickSwitcher.openForumTopic")
        XCTAssertEqual(AppAction<(NSString, PeerId), QuickSwitcherInAppLink>.quickSwitcherInAppLink.name, "quickSwitcher.inAppLink")
        XCTAssertEqual(AppAction<PeerId, Signal<QuickSwitcherChatListUpdate, NoError>>.quickSwitcherForumChatListView.name, "quickSwitcher.forumChatListView")
        XCTAssertEqual(AppAction<Int, Void>.quickSwitcherShowAccountsLimit.name, "quickSwitcher.showAccountsLimit")
        XCTAssertEqual(AppAction<(String, Int32, Bool), TelegramMediaFile>.quickSwitcherMakeTopicIconFile.name, "quickSwitcher.makeTopicIconFile")
        AppActions.register(.quickSwitcherNavigateToChat) { _, _ in }
        AppActions.register(.quickSwitcherNavigateToChatWithFocus) { _, _ in }
        AppActions.register(.quickSwitcherRecentlyPeerUsed) { _, _ in [] }
        AppActions.register(.quickSwitcherOpenForumTopic) { _, _ in .single(false) }
        AppActions.register(.quickSwitcherInAppLink) { _, _ in .other }
        AppActions.register(.quickSwitcherForumChatListView) { _, _ in .never() }
        AppActions.register(.quickSwitcherShowAccountsLimit) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherNavigateToChat))
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherNavigateToChatWithFocus))
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherRecentlyPeerUsed))
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherOpenForumTopic))
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherInAppLink))
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherForumChatListView))
        XCTAssertTrue(AppActions.isRegistered(.quickSwitcherShowAccountsLimit))
    }
}
