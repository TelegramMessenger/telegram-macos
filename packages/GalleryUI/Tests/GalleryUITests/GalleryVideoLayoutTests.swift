import Foundation
import MediaPlayerCore
import XCTest
@testable import GalleryUI

final class GalleryVideoLayoutTests: XCTestCase {
    func testRotationKeepsThePlayerCenteredInFullScreen() {
        let video = CGSize(width: 640, height: 360), screen = CGSize(width: 1280, height: 800)
        for degrees: CGFloat in [-90, 90] {
            XCTAssertEqual(GalleryVideoRotation(degrees: degrees).playerFrame(in: screen, initial: video), CGRect(x: 240, y: 175, width: 800, height: 450))
        }
        for degrees: CGFloat in [0, 180] {
            XCTAssertEqual(GalleryVideoRotation(degrees: degrees).playerFrame(in: screen, initial: video), CGRect(origin: .zero, size: screen))
        }
    }

    func testEnteringFullScreenFitsVideoFromLocalCoordinates() {
        let video = CGRect(x: 24, y: 62, width: 640, height: 360)
        let layout = GalleryVideoLayout.entering(video: video, screenHeight: 900)
        XCTAssertEqual(layout.frame, CGRect(x: 24, y: 478, width: 640, height: 360))
        XCTAssertEqual(layout.gravity, .resizeAspect)
    }

    func testRestoringFillsTheSavedFrameOnAnOffsetScreen() {
        let video = CGRect(x: 40, y: 16, width: 300, height: 500)
        let screen = CGRect(x: -1440, y: 80, width: 1440, height: 900)
        let layout = GalleryVideoLayout.restoring(video: video, screen: screen, topInset: 32)
        XCTAssertEqual(layout.frame, CGRect(x: -1400, y: 432, width: 300, height: 500))
        XCTAssertEqual(layout.gravity, .resizeAspectFill)
    }
}
