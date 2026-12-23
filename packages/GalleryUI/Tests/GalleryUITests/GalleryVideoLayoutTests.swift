import LoomGeometry
import MediaPlayerCore
import XCTest
@testable import GalleryUI

final class GalleryVideoLayoutTests: XCTestCase {
    func testRotationKeepsThePlayerAndPreviewCenteredInFullScreen() {
        let video = CGSize(width: 640, height: 360), screen = CGSize(width: 1280, height: 800)
        for degrees: CGFloat in [-90, 90] {
            let rotation = GalleryVideoRotation(degrees: degrees)
            let frames = rotation.frames(in: screen, initial: video)
            XCTAssertEqual(frames.player, CGRect(x: 240, y: 175, width: 800, height: 450))
            XCTAssertEqual(frames.visual, CGRect(x: 415, y: 0, width: 450, height: 800))
            XCTAssertEqual(rotation.frames(in: video, initial: .zero).visual, CGRect(x: 219, y: 0, width: 202, height: 360))
        }
        for degrees: CGFloat in [0, 180] {
            let frames = GalleryVideoRotation(degrees: degrees).frames(in: screen, initial: video)
            XCTAssertEqual(frames.player, CGRect(origin: .zero, size: screen))
            XCTAssertEqual(frames.visual, frames.player)
        }
    }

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
