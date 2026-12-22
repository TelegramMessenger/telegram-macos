import LoomGeometry
import MediaPlayerCore
import XCTest
@testable import GalleryUI

final class GalleryVideoLayoutTests: XCTestCase {
    func testEnteringFullScreenFitsVideoFromLocalCoordinates() {
        let video = LoomRect(x: 24, y: 62, width: 640, height: 360)
        let layout = GalleryVideoLayout.entering(video: video, screenHeight: 900)
        XCTAssertEqual(layout.frame, LoomRect(x: 24, y: 478, width: 640, height: 360))
        XCTAssertEqual(layout.gravity, .resizeAspect)
    }

    func testRestoringFillsTheSavedFrameOnAnOffsetScreen() {
        let video = LoomRect(x: 40, y: 16, width: 300, height: 500)
        let screen = LoomRect(x: -1440, y: 80, width: 1440, height: 900)
        let layout = GalleryVideoLayout.restoring(video: video, screen: screen, topInset: 32)
        XCTAssertEqual(layout.frame, LoomRect(x: -1400, y: 432, width: 300, height: 500))
        XCTAssertEqual(layout.gravity, .resizeAspectFill)
    }
}
