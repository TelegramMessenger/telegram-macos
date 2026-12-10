import Cocoa
import XCTest
import Postbox
import TelegramContext
import TelegramCore
@testable import NewsUI

final class NewsAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.newsOpenMessage)
        AppActions.unregister(.newsOpenPeer)
        AppActions.unregister(.newsMakePostContent)
        AppActions.unregister(.newsOpenGallery)
        AppActions.unregister(.newsForward)
        AppActions.unregister(.newsShareExternally)
        AppActions.unregister(.newsOpenComments)
        super.tearDown()
    }

    func testNewsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(MessageId, EngineFeedRecommendation?), Void>.newsOpenMessage.name, "news.openMessage")
        XCTAssertEqual(AppAction<(PeerId, EngineFeedRecommendation?), Void>.newsOpenPeer.name, "news.openPeer")
        XCTAssertEqual(AppAction<(Message, CGFloat, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), NewsNativePostContent?>.newsMakePostContent.name, "news.makePostContent")
        XCTAssertEqual(AppAction<([Media], Message, Int, (Int) -> NSView?, (Int32) -> Void), Void>.newsOpenGallery.name, "news.openGallery")
        XCTAssertEqual(AppAction<([MessageId], () -> Void), Void>.newsForward.name, "news.forward")
        XCTAssertEqual(AppAction<(URL, NSView, () -> Void), Void>.newsShareExternally.name, "news.shareExternally")
        XCTAssertEqual(AppAction<MessageId, Void>.newsOpenComments.name, "news.openComments")
        AppActions.register(.newsOpenMessage) { _, _ in }
        AppActions.register(.newsOpenPeer) { _, _ in }
        AppActions.register(.newsMakePostContent) { _, _ in nil }
        AppActions.register(.newsOpenGallery) { _, _ in }
        AppActions.register(.newsForward) { _, _ in }
        AppActions.register(.newsShareExternally) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.newsOpenMessage))
        XCTAssertTrue(AppActions.isRegistered(.newsOpenPeer))
        XCTAssertTrue(AppActions.isRegistered(.newsMakePostContent))
        XCTAssertTrue(AppActions.isRegistered(.newsOpenGallery))
        XCTAssertTrue(AppActions.isRegistered(.newsForward))
        XCTAssertTrue(AppActions.isRegistered(.newsShareExternally))
    }
}
