import Cocoa
import XCTest
import AppAnalytics
import ChatModeTypes
import Postbox
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
@testable import StoriesUI

final class StoriesAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.storiesPushMyStories)
        AppActions.unregister(.storiesShowListStory)
        AppActions.unregister(.storiesMakeStoryCanvas)
        AppActions.unregister(.storiesCropStoryPhoto)
        AppActions.unregister(.storiesShowShareLink)
        AppActions.unregister(.storiesPushPeerInfoIfNeeded)
        AppActions.unregister(.storiesShowShareStory)
        AppActions.unregister(.storiesMakeInAppLink)
        super.tearDown()
    }

    func testStoriesAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Void>.storiesPushMyStories.name, "stories.pushMyStories")
        XCTAssertEqual(AppAction<(StoryListContext, PeerId, StoryInitialIndex?, AnalyticsContext?), Void>.storiesShowListStory.name, "stories.showListStory")
        XCTAssertEqual(AppAction<(CGImage, StoryCanvasSetup, (any StoryCanvasEdits)?, ((any StoryCanvasEdits)?) -> Void, () -> Void), LoomScreenHost?>.storiesMakeStoryCanvas.name, "stories.makeStoryCanvas")
        XCTAssertEqual(AppAction<(Window, URL, (URL?) -> Void), Void>.storiesCropStoryPhoto.name, "stories.cropStoryPhoto")
        XCTAssertEqual(AppAction<(String, Window), Void>.storiesShowShareLink.name, "stories.showShareLink")
        XCTAssertEqual(AppAction<PeerId, Void>.storiesPushPeerInfoIfNeeded.name, "stories.pushPeerInfoIfNeeded")
        XCTAssertEqual(AppAction<(TelegramMediaStory, Bool, StoryId, () -> Void, TelegramPresentationTheme), Void>.storiesShowShareStory.name, "stories.showShareStory")
        XCTAssertEqual(AppAction<(NSString, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Any>.storiesMakeInAppLink.name, "stories.makeInAppLink")
        AppActions.register(.storiesPushMyStories) { _, _ in }
        AppActions.register(.storiesShowListStory) { _, _ in }
        AppActions.register(.storiesMakeStoryCanvas) { _, _ in nil }
        AppActions.register(.storiesCropStoryPhoto) { _, _ in }
        AppActions.register(.storiesShowShareLink) { _, _ in }
        AppActions.register(.storiesPushPeerInfoIfNeeded) { _, _ in }
        AppActions.register(.storiesShowShareStory) { _, _ in }
        AppActions.register(.storiesMakeInAppLink) { _, input in input.0 }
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
