import Foundation
import LoomCore
import LoomUI
import MediaPlayerCore
import SwiftSignalKit
import XCTest
@testable import GalleryUI

final class PipResumeTests: XCTestCase {
    func testPipPausedForTheGalleryResumesWhenTheGalleryCloses() {
        XCTAssertTrue(shouldResumePip(forcePaused: true, isPlaying: false))
    }

    func testPipPausedByTheUserStaysPaused() {
        XCTAssertFalse(shouldResumePip(forcePaused: false, isPlaying: false))
    }

    func testPlayingPipIsLeftAlone() {
        XCTAssertFalse(shouldResumePip(forcePaused: false, isPlaying: true))
        XCTAssertFalse(shouldResumePip(forcePaused: true, isPlaying: true))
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
        retention.requestRelease(isLoaded: false, isPictureInPicture: false, isFullscreen: false, position: { (0, 30) }, release: { XCTFail() })
        retention.requestRelease(isLoaded: true, isPictureInPicture: false, isFullscreen: false, position: { (0, 30) }, release: { XCTAssertTrue(retention.isReleased) })
        XCTAssertEqual(retention.restore(), 0)
    }

    func testFrameStepPreviewSkipsWaitingForDataAndDeliversImage() throws {
        let pixels = [UInt8](repeating: 0, count: 4 * 4 * 4)
        let expected = try XCTUnwrap(LoomBitmap.image(pixels, width: 4, height: 4, bytesPerRow: 16, space: LoomRasterSpace.sRGB))
        let later = try XCTUnwrap(LoomBitmap.image([0, 0, 0, 255], width: 1, height: 1, bytesPerRow: 4, space: LoomRasterSpace.sRGB))
        let stream = Signal<MediaPlayerFramePreviewResult, NoError> { subscriber in
            subscriber.putNext(.waitingForData)
            subscriber.putNext(.image(expected))
            subscriber.putNext(.image(later))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var received: [LoomPixelImage] = []
        _ = firstFrameStepImage(from: stream).start(next: { received.append($0) })
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received.first === expected)
    }
}
