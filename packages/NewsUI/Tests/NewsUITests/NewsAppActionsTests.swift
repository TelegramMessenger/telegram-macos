import Cocoa
import InputDataUI
import XCTest
import Postbox
import TelegramContext
import TelegramCore
@testable import NewsUI

final class NewsAppActionsTests: XCTestCase {
    func testNewsSettingsRoutesKeepTheirAccountRequirements() {
        let routes = ["": true, ".hidden": true, ".language": true, ".interests": false, ".folders": false]
        NewsLoomScreens.register()
        for (suffix, needsAccount) in routes {
            let id = "news.settings" + suffix
            XCTAssertEqual(LoomScreenRegistry.entry(id)?.requiresAccount, needsAccount)
            LoomScreenRegistry.unregister(id)
        }
    }

    override func tearDown() {
        AppActions.unregister(.newsOpenMessage)
        AppActions.unregister(.newsOpenPeer)
        AppActions.unregister(.newsMakePostContent)
        AppActions.unregister(.newsOpenGallery)
        AppActions.unregister(.newsForward)
        AppActions.unregister(.newsOpenComments)
        super.tearDown()
    }

    func testNewsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(MessageId, EngineFeedRecommendation?, (from: String, to: String)?), Void>.newsOpenMessage.name, "news.openMessage")
        XCTAssertEqual(AppAction<(PeerId, EngineFeedRecommendation?, (from: String, to: String)?), Void>.newsOpenPeer.name, "news.openPeer")
        XCTAssertEqual(AppAction<(Message, CGFloat, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), NewsNativePostContent?>.newsMakePostContent.name, "news.makePostContent")
        XCTAssertEqual(AppAction<([Media], Message, Int, (Int) -> NSView?, (Int32) -> Void), Void>.newsOpenGallery.name, "news.openGallery")
        XCTAssertEqual(AppAction<([MessageId], () -> Void), Void>.newsForward.name, "news.forward")
        XCTAssertEqual(AppAction<MessageId, Void>.newsOpenComments.name, "news.openComments")
        AppActions.register(.newsOpenMessage) { _, _ in }
        AppActions.register(.newsOpenPeer) { _, _ in }
        AppActions.register(.newsMakePostContent) { _, _ in nil }
        AppActions.register(.newsOpenGallery) { _, _ in }
        AppActions.register(.newsForward) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.newsOpenMessage))
        XCTAssertTrue(AppActions.isRegistered(.newsOpenPeer))
        XCTAssertTrue(AppActions.isRegistered(.newsMakePostContent))
        XCTAssertTrue(AppActions.isRegistered(.newsOpenGallery))
        XCTAssertTrue(AppActions.isRegistered(.newsForward))
    }
}
