import AppKit
@testable import InputDataUI
import LoomTelegram
import LoomAppKit; import Colors
import XCTest
@testable import StoriesUI

final class StoryViewerLoomMenusTests: XCTestCase {
    func testOnlyPreparedMenusCloseWhenTheirAnchorIsGone() throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let anchor = NSView(frame: .zero)
        let story = LoomMenuHost.menu([ContextMenuItem("Copy Link")])
        XCTAssertFalse(story.options.blocksParentInput)
        StoryViewerLoomMenus.prepare(story)
        XCTAssertTrue(story.options.blocksParentInput)
        XCTAssertNotNil(story.options.announceAccessibility)
        var closed = 0
        story.options.onClose = { closed += 1 }
        LoomAppMenu(menu: story).show(event: event, view: anchor)
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(LoomMenuPresenter.isShown)
    }
}
