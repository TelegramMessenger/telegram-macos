import Cocoa
import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
@testable import StoriesUI

final class StoriesAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.storiesNavigateToChat)
        AppActions.unregister(.storiesPushPeerInfo)
        AppActions.unregister(.storiesPushMyStories)
        AppActions.unregister(.storiesShowListStory)
        AppActions.unregister(.storiesMakeStoryCanvas)
        AppActions.unregister(.storiesCropStoryPhoto)
        AppActions.unregister(.storiesShowShareLink)
        AppActions.unregister(.storiesPushPeerInfoIfNeeded)
        AppActions.unregister(.storiesShowShareStory)
        AppActions.unregister(.storiesMakeInAppLink)
        AppActions.unregister(.storiesBlockedPeersContext)
        super.tearDown()
    }

    func testStoriesAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation), Void>.storiesNavigateToChat.name, "stories.navigateToChat")
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.storiesPushPeerInfo.name, "stories.pushPeerInfo")
        XCTAssertEqual(AppAction<Void, Void>.storiesPushMyStories.name, "stories.pushMyStories")
        XCTAssertEqual(AppAction<(StoryListContext, PeerId, StoryInitialIndex?, AnalyticsContext?), Void>.storiesShowListStory.name, "stories.showListStory")
        XCTAssertEqual(AppAction<(CGImage, StoryCanvasSetup, (any StoryCanvasEdits)?, ((any StoryCanvasEdits)?) -> Void, () -> Void), ViewController?>.storiesMakeStoryCanvas.name, "stories.makeStoryCanvas")
        XCTAssertEqual(AppAction<(Window, URL, (URL?) -> Void), Void>.storiesCropStoryPhoto.name, "stories.cropStoryPhoto")
        XCTAssertEqual(AppAction<(String, Window), Void>.storiesShowShareLink.name, "stories.showShareLink")
        XCTAssertEqual(AppAction<PeerId, Void>.storiesPushPeerInfoIfNeeded.name, "stories.pushPeerInfoIfNeeded")
        XCTAssertEqual(AppAction<(TelegramMediaStory, Bool, StoryId, () -> Void, TelegramPresentationTheme), Void>.storiesShowShareStory.name, "stories.showShareStory")
        XCTAssertEqual(AppAction<(NSString, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Any>.storiesMakeInAppLink.name, "stories.makeInAppLink")
        XCTAssertEqual(AppAction<Void, BlockedPeersContext>.storiesBlockedPeersContext.name, "stories.blockedPeersContext")
        AppActions.register(.storiesNavigateToChat) { _, _ in }
        AppActions.register(.storiesPushPeerInfo) { _, _ in }
        AppActions.register(.storiesPushMyStories) { _, _ in }
        AppActions.register(.storiesShowListStory) { _, _ in }
        AppActions.register(.storiesMakeStoryCanvas) { _, _ in nil }
        AppActions.register(.storiesCropStoryPhoto) { _, _ in }
        AppActions.register(.storiesShowShareLink) { _, _ in }
        AppActions.register(.storiesPushPeerInfoIfNeeded) { _, _ in }
        AppActions.register(.storiesShowShareStory) { _, _ in }
        AppActions.register(.storiesMakeInAppLink) { _, input in input.0 }
        XCTAssertTrue(AppActions.isRegistered(.storiesNavigateToChat))
        XCTAssertTrue(AppActions.isRegistered(.storiesPushPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.storiesPushMyStories))
        XCTAssertTrue(AppActions.isRegistered(.storiesShowListStory))
        XCTAssertTrue(AppActions.isRegistered(.storiesMakeStoryCanvas))
        XCTAssertTrue(AppActions.isRegistered(.storiesCropStoryPhoto))
        XCTAssertTrue(AppActions.isRegistered(.storiesShowShareLink))
        XCTAssertTrue(AppActions.isRegistered(.storiesPushPeerInfoIfNeeded))
        XCTAssertTrue(AppActions.isRegistered(.storiesShowShareStory))
        XCTAssertTrue(AppActions.isRegistered(.storiesMakeInAppLink))
    }
}
