import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomAppKit; import Colors
import XCTest
@testable import StoriesUI

final class StoryViewerLoomMenusTests: XCTestCase {
    func testOnlyTaggedMenusAreHandledWhenTheirAnchorIsGone() throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let anchor = NSView(frame: .zero)
        let unrelated = LoomMenuHost()
        unrelated.name = "volume"
        XCTAssertFalse(StoryViewerLoomMenus.present(unrelated, event: event, for: anchor, media: { _, _ in nil }))

        let story = LoomMenuHost.menu([])
        story.name = StoryViewerLoomMenus.name
        var closed = 0
        story.options.onClose = { closed += 1 }
        XCTAssertTrue(StoryViewerLoomMenus.present(story, event: event, for: anchor, media: { _, _ in nil }))
        XCTAssertEqual(closed, 1)
    }
}
