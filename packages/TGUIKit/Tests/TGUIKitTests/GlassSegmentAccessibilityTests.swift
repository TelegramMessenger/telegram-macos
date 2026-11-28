import XCTest
import AppKit
@testable import TGUIKit

final class GlassSegmentAccessibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    func testItemFramesFollowTheTitles() {
        let segments = GlassSegmentView(frame: NSMakeRect(0, 0, 300, GlassSegmentView.height))
        segments.set(titles: ["Emoji", "Stickers", "GIFs"], selected: 0, animated: false)
        let frames = segments.itemFrames
        XCTAssertEqual(frames.count, 3, "panels that expose the tabs to VoiceOver read one frame per title")
        XCTAssertTrue(frames.allSatisfy { $0.width > 0 && $0.height == GlassSegmentView.height })
        XCTAssertLessThan(frames[0].midX, frames[1].midX)
        XCTAssertLessThan(frames[1].midX, frames[2].midX)
    }

    func testACompactControlKeepsItsOwnHeightAndTheStandardOneIsUnchanged() {
        let standard = GlassSegmentView(frame: NSMakeRect(0, 0, 300, GlassSegmentView.height))
        let compact = GlassSegmentView(frame: NSMakeRect(0, 0, 300, 30), height: 30, font: .medium(.text))
        standard.set(titles: ["Saved", "Learned"], selected: 0, animated: false)
        compact.set(titles: ["Saved", "Learned"], selected: 0, animated: false)
        XCTAssertEqual(standard.contentSize.height, 40)
        XCTAssertEqual(compact.contentSize.height, 30)
        XCTAssertTrue(compact.itemFrames.allSatisfy { $0.height == 30 })
        XCTAssertLessThan(compact.contentSize.width, standard.contentSize.width, "the smaller type makes a compact control narrower too")
    }
}
