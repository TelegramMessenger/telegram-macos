import Foundation
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoriesUI

final class StoryPlaybackAndGlitchTests: XCTestCase {
    private func isPlaying(_ state: StoryLayoutView.State) -> Bool {
        if case .playing = state { return true }
        return false
    }

    private func wait(seconds: Double) {
        let waited = expectation(description: "clock")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { waited.fulfill() }
        wait(for: [waited], timeout: seconds + 1)
    }

    func testAFilmStandsWhereItsPlayerStandsAndEndsOnlyWithIt() {
        let view = StoryVideoView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.apply(.init(generationTimestamp: 100, duration: 5, dimensions: .zero, timestamp: 0, baseRate: 1, volume: 1, seekId: 0, status: .buffering(initial: true, whilePlaying: true)))
        XCTAssertFalse(isPlaying(view.state))
        view.apply(.init(generationTimestamp: 0, duration: 5, dimensions: .zero, timestamp: 1, baseRate: 1, volume: 1, seekId: 0, status: .playing))
        XCTAssertFalse(isPlaying(view.state), "The bar must stand until the player reports its rate")
        view.apply(.init(generationTimestamp: 100, duration: 5, dimensions: .zero, timestamp: view.duration, baseRate: 1, volume: 1, seekId: 0, status: .playing))
        XCTAssertTrue(isPlaying(view.state))
        wait(seconds: 0.2)
        XCTAssertNotEqual(view.state, .finished, "No clock of the viewer's own ends a film")
        view.apply(.init(generationTimestamp: 100, duration: 5, dimensions: .zero, timestamp: 2, baseRate: 1, volume: 1, seekId: 0, status: .paused))
        XCTAssertEqual(view.state.status?.timestamp, 2)
        view.disappear()
    }

    func testAFilmThatDidNotOpenStillEnds() {
        let view = StoryVideoView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.apply(.init(generationTimestamp: 100, duration: 5, dimensions: .zero, timestamp: view.duration - 0.05, baseRate: 1, volume: 1, seekId: 0, status: .paused, isFailed: true))
        wait(seconds: 0.3)
        XCTAssertEqual(view.state, .finished)
        view.disappear()
    }

    func testAPhotoClockStandsWhilePausedAndStartsAgain() {
        let view = StoryLayoutView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.play()
        wait(seconds: 0.2)
        view.pause()
        let paused = view.state.status?.timestamp ?? 0
        XCTAssertEqual(paused, 0.2, accuracy: 0.15)
        wait(seconds: 0.2)
        view.play()
        XCTAssertTrue(isPlaying(view.state))
        XCTAssertEqual(view.state.status?.timestamp, paused)
        view.restart()
        XCTAssertEqual(view.state.status?.timestamp, 0)
        view.disappear()
    }

    func testPhotoStoryPlaysWhenHighQualityCacheCompletesBeforeLocalStatus() {
        let view = StoryImageView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.applyMediaStatus(.Fetching(isActive: true, progress: 0.5))
        view.play()
        XCTAssertEqual(view.state, .waiting)

        view.handleImageCacheResult()
        view.applyMediaStatus(.Local)
        XCTAssertTrue(isPlaying(view.state), "Photo story remained stuck instead of playing after local status arrived")
        view.disappear()
    }

    func testPhotoStoryDoesNotAutoPlayWhenPausedBeforeLocalStatus() {
        let view = StoryImageView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.applyMediaStatus(.Fetching(isActive: true, progress: 0.5))
        view.play()
        view.pause()
        view.applyMediaStatus(.Local)
        XCTAssertFalse(isPlaying(view.state), "Paused photo story should not auto-play when local status arrives")
        view.disappear()
    }

    func testAPhotoFillsItsCardAfterTheWindowChanges() throws {
        let view = StoryImageView(frame: CGRect(x: 0, y: 0, width: 200, height: 360)), zoom = try XCTUnwrap(view.magnify)
        for size in [CGSize(width: 400, height: 720), CGSize(width: 150, height: 270), CGSize(width: 200, height: 360)] {
            zoom.contentSize = size
            zoom.frame.size = size
            XCTAssertEqual(zoom.contentView.frame, zoom.bounds)
        }
        view.disappear()
    }

    func testRepeatedFetchingProgressReportsLoadingOnceUntilLocal() {
        let view = StoryVideoView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        var reports: [StoryLoading] = []
        view.onLoading = { reports.append($0) }
        view.updateStatus(.Fetching(isActive: true, progress: 0.1), animated: false)
        for step in 1 ... 5 {
            view.updateStatus(.Fetching(isActive: true, progress: Float(step) * 0.15), animated: true)
        }
        XCTAssertEqual(reports, [StoryLoading(on: true, animated: false)])
        view.updateStatus(.Local, animated: true)
        XCTAssertEqual(reports.last, StoryLoading(on: false, animated: true))
        XCTAssertEqual(view.loading, StoryLoading(on: false, animated: true))
        view.disappear()
    }
}
