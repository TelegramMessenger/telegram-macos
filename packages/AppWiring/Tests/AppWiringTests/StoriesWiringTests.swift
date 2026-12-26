import AppAnalytics
import AppWiring
import FeatureNavigation
import Postbox
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class StoriesWiringTests: WiringTestCase {
    func testEveryAppAnswersTheViewerPostingAndTheArchive() throws {
        AppHooks.install { nil }
        let hooks = StoriesHooks.shared
        XCTAssertNotNil(hooks.storyViewer)
        XCTAssertNotNil(hooks.storyViewers)
        XCTAssertNotNil(hooks.resolveStory)
        XCTAssertNotNil(hooks.storyPost)
        XCTAssertNotNil(hooks.storyEditor)
        XCTAssertNotNil(hooks.storyMedia)
        XCTAssertNotNil(hooks.restoreStoryCanvas)
        XCTAssertTrue(AppActions.isRegistered(.featureShowStories))
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertTrue(AppActions.isRegistered(.featurePushArchivedStories))
    }

    func testAStoryInAChatIsAskedForAndAMissingOneIsReported() throws {
        let context = try account(), story = StoryId(peerId: PeerId(7), id: 9)
        AppHooks.install { nil }
        var hooks = StoriesHooks.shared, asked: [StoryId] = [], missing = 0
        hooks.resolveStory = {
            asked.append($1)
            return .single(nil)
        }
        StoriesHooks.install(hooks)
        AppHooks.chat.showSingleStory(context, story, nil, { missing += 1 }, Analytics.shared.unresolvedContext())
        waitUntil("the missing story is reported") { missing == 1 }
        XCTAssertEqual(asked, [story])
    }

    func testTheEmojiRuleOfTheMacRunsInTheViewer() {
        XCTAssertEqual(StoriesHooks().fixUndefinedEmojies("\u{2665}", []).text, "\u{2665}")
        AppHooks.install { nil }
        XCTAssertEqual(StoriesHooks.shared.fixUndefinedEmojies("\u{2665}", []).text, "\u{2764}\u{fe0f}")
    }

    func testTheReplyFieldOfAStoryReportsItsText() throws {
        let context = try account()
        AppHooks.install { nil }
        let session = StoriesHooks.shared.makeStoryChatSession(context, Analytics.shared.unresolvedContext())
        defer { session.clean() }
        var texts: [String] = []
        session.onInputStateChanged = { input, _, _, _, _ in texts.append(input.inputText) }
        let observing = session.startObservingInput()
        defer { observing.dispose() }
        session.updateEffectiveInputState(.init(inputText: "Hello"))
        XCTAssertTrue(session.interactionContext === context)
        waitUntil("the text of the field arrives") { texts.last == "Hello" }
    }
}
