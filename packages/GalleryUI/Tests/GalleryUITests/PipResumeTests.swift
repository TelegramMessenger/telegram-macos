import AppKit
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
        let screen = NSMakeRect(-2560, 200, 2560, 1440)
        XCTAssertEqual(pipOrigin(in: screen, size: NSMakeSize(250, 140)), NSMakePoint(-280, 1450))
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
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        let expected = try XCTUnwrap(context.makeImage())
        let stream = Signal<MediaPlayerFramePreviewResult, NoError> { subscriber in
            subscriber.putNext(.waitingForData)
            subscriber.putNext(.image(expected))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var received: CGImage?
        _ = firstFrameStepImage(from: stream).start(next: { image in
            received = image
        })
        XCTAssertNotNil(received)
    }
}
