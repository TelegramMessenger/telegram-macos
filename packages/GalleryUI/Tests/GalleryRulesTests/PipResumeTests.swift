import Foundation
import XCTest
@testable import GalleryRules

final class PipResumeTests: XCTestCase {
    func testOnlyAPipPausedForTheGalleryResumesWhenTheGalleryCloses() {
        for (forcePaused, isPlaying, resumes) in [(true, false, true), (false, false, false), (false, true, false), (true, true, false)] {
            XCTAssertEqual(shouldResumePip(forcePaused: forcePaused, isPlaying: isPlaying), resumes)
        }
    }

    func testPipOpensInTheTopRightCornerOfAScreenAwayFromTheOrigin() {
        let screen = CGRect(x: -2560, y: 200, width: 2560, height: 1440)
        XCTAssertEqual(pipOrigin(in: screen, size: CGSize(width: 250, height: 140)), CGPoint(x: -280, y: 1450))
    }

    func testQuarterTurnPreservesCenterAndRoundTrips() {
        let frame = CGRect(x: -1860, y: 340, width: 351, height: 200)
        let turned = pipRotatedFrame(frame)
        XCTAssertEqual(turned, CGRect(x: -1784.5, y: 264.5, width: 200, height: 351))
        XCTAssertEqual(pipRotatedFrame(turned), frame)
    }

    func testPipRespectsVisibleScreenEdgesAndDock() {
        let visible = CGRect(x: -1600, y: 80, width: 1550, height: 960)
        let inside = CGRect(x: -800, y: 280, width: 250, height: 140)
        XCTAssertEqual(pipAdjustedFrame(inside, in: visible), inside)
        let releases = (1...100).map { inside.offsetBy(dx: 0, dy: visible.maxY - inside.maxY + CGFloat($0)) }
        XCTAssertTrue(releases.allSatisfy { pipAdjustedFrame($0, in: visible).origin == CGPoint(x: -800, y: 870) })
        XCTAssertEqual(pipAdjustedFrame(CGRect(x: -265, y: 75, width: 250, height: 140), in: visible).origin, CGPoint(x: -330, y: 110))
        XCTAssertEqual(pipAdjustedFrame(CGRect(x: -1610, y: 120, width: 250, height: 140), in: visible).origin, CGPoint(x: -1570, y: 120))
    }

    func testClosingEndsAndPausesFullScreenPlaybackOnly() {
        var calls: [String] = []
        endFullScreenPlayback(isFullscreen: false, exit: { calls.append("exit") }, pause: { calls.append("pause") })
        XCTAssertEqual(calls, [])
        endFullScreenPlayback(isFullscreen: true, exit: { calls.append("exit") }, pause: { calls.append("pause") })
        XCTAssertEqual(calls, ["exit", "pause"])
    }

    func testDistantLoadedUnplayedVideoReleasesPlayer() {
        let retention = GalleryPlaybackRetention()
        for (isLoaded, isPictureInPicture, isFullscreen) in [(false, false, false), (true, true, false), (true, false, true)] {
            retention.requestRelease(isLoaded: isLoaded, isPictureInPicture: isPictureInPicture, isFullscreen: isFullscreen, position: { (0, 30) }, release: { XCTFail() })
        }
        retention.appeared()
        retention.requestRelease(isLoaded: true, isPictureInPicture: false, isFullscreen: false, position: { (0, 30) }, release: { XCTFail() })
        XCTAssertTrue(retention.disappeared())
        retention.requestRelease(isLoaded: true, isPictureInPicture: false, isFullscreen: false, position: { (0, 30) }, release: { XCTAssertTrue(retention.isReleased) })
        XCTAssertEqual(retention.restore(), 0)
    }
}
