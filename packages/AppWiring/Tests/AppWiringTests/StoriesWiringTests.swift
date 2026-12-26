import AppWiring
import ChatCore
import FeatureNavigation
import Postbox
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramHelpers
import XCTest

final class StoriesWiringTests: WiringTestCase {
    func testEveryAppAnswersTheViewerPostingAndTheArchive() throws {
        AppHooks.install { nil }
        XCTAssertNotNil(StoriesHooks.restoreStoryCanvas)
        XCTAssertTrue(AppActions.isRegistered(.featureShowStories))
        XCTAssertTrue(AppActions.isRegistered(.featurePreloadStoryMedia))
        XCTAssertTrue(AppActions.isRegistered(.featureShowStoryCreator))
        XCTAssertTrue(AppActions.isRegistered(.featurePushArchivedStories))
    }

    func testTheEmojiRuleOfTheMacRunsInTheViewer() {
        XCTAssertEqual(fixingUndefinedEmojies("\u{2665}", entities: []).text, "\u{2764}\u{fe0f}")
    }

    func testTheReplyFieldOfAStoryReportsItsText() throws {
        let context = try account()
        AppHooks.install { nil }
        let session = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        defer { session.endEmbeddedSession() }
        var texts: [String] = []
        let observing = (session.presentationUpdates |> deliverOnMainQueue).start(next: { texts.append($0.value.effectiveInput.inputText) })
        defer { observing.dispose() }
        session.update { $0.withUpdatedEffectiveInputState(.init(inputText: "Hello")) }
        XCTAssertTrue(session.context === context)
        waitUntil("the text of the field arrives") { texts.last == "Hello" }
    }
}
