import Cocoa
import XCTest
@testable import EntertainmentUI

final class EntertainmentHostedPageViewTests: XCTestCase {
    func testHostedViewFillsPageAfterResizeWithoutFractionalOrigin() {
        let hosted = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 510))
        let page = EntertainmentHostedPageView(hosted: hosted)
        XCTAssertEqual(hosted.frame, page.bounds)

        page.setFrameSize(NSSize(width: 350, height: 744))

        XCTAssertEqual(hosted.frame, NSRect(x: 0, y: 0, width: 350, height: 744))
        XCTAssertEqual(hosted.frame.origin.x, 0)
    }

    func testHostedViewTracksWidthChangesExactly() {
        let hosted = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 510))
        let page = EntertainmentHostedPageView(hosted: hosted)

        page.setFrameSize(NSSize(width: 351.3, height: 510))
        page.setFrameSize(NSSize(width: 350, height: 744))

        XCTAssertEqual(hosted.frame, page.bounds)
    }

    func testHostedViewFillsThePageEvenWithItsOwnAutoresizingMask() {
        let hosted = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 510))
        hosted.autoresizingMask = [.width, .height, .minXMargin]
        let page = EntertainmentHostedPageView(hosted: hosted)
        page.setFrameSize(NSSize(width: 350, height: 510))

        page.setFrameSize(NSSize(width: 351.3, height: 600))
        page.setFrameSize(NSSize(width: 350, height: 744))

        XCTAssertEqual(hosted.frame, page.bounds)
    }
}
