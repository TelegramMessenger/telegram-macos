import XCTest
import AppKit
import TGUIKit
import TelegramMedia
@testable import ChatUI

final class InstantVideoPIPVideoViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testRingAndVideoFillTheBubbleWhenLoomSizesIt() {
        let video = GIFPlayerView()
        XCTAssertEqual(video.frame.size, .zero)
        let view = InstantVideoPIPLoomLibrary.VideoView(video)
        view.frame = NSMakeRect(40, 60, 200, 200)
        XCTAssertEqual(view.ring.frame, view.bounds)
        XCTAssertEqual(view.video.frame, view.bounds)
        view.frame = NSMakeRect(0, 0, 120, 120)
        XCTAssertEqual(view.ring.frame, NSMakeRect(0, 0, 120, 120))
        XCTAssertTrue(view.ring.superview === view)
        XCTAssertTrue(view.subviews.last === view.ring)
    }

    func testMediaKeyDrivesTheRing() {
        let view = InstantVideoPIPLoomLibrary.VideoView(GIFPlayerView())
        view.apply(key: "videoPip:video:impossible:0.35:false")
        XCTAssertEqual(view.ring.state, .ImpossibleFetching(progress: 0.35, force: false))
        view.apply(key: "videoPip:video:impossible:0.6:true")
        XCTAssertEqual(view.ring.state, .ImpossibleFetching(progress: 0.6, force: true))
        view.apply(key: "videoPip:video:none:0:false")
        XCTAssertEqual(view.ring.state, .None)
    }
}
