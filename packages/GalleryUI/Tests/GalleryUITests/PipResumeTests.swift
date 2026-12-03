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
}
