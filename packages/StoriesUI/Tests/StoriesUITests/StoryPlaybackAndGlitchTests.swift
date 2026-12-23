import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoriesUI

final class StoryPlaybackAndGlitchTests: XCTestCase {
    func testPausedVideoSeekUpdatesStateTimestamp() {
        let view = StoryVideoView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.play()
        view.pause()
        let before = view.state.status?.timestamp ?? 0
        view.seek(toProgress: 0.6)
        XCTAssertGreaterThan(view.state.status?.timestamp ?? 0, before + 2.0)
        XCTAssertEqual(view.state.status?.timestamp ?? 0, view.duration * 0.6, accuracy: 0.05)

        view.play()
        if case let .playing(status) = view.state {
            XCTAssertEqual(status.timestamp, view.duration * 0.6, accuracy: 0.05)
        } else {
            XCTFail("Expected playing state after resume")
        }
        view.disappear()
    }

    func testPlayingSeekInvalidatesPreviousFinishTimer() {
        let view = StoryVideoView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.play()
        view.seek(toProgress: 0.97)
        view.seek(toProgress: 0.0)

        let waited = expectation(description: "old finish timer window elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            waited.fulfill()
        }
        wait(for: [waited], timeout: 1.0)

        if case .finished = view.state {
            XCTFail("Previous finish timer was not invalidated on seek")
        }
        view.disappear()
    }

    func testPlaybackAndBufferingKeepTheirClocksAndResumeVolumes() throws {
        let view = StoryLayoutView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        defer { view.disappear() }
        view.play()
        let initial = try XCTUnwrap(view.state.status)
        XCTAssertEqual(initial.timestamp, 0)
        view.pause()
        let paused = try XCTUnwrap(view.state.status)
        XCTAssertEqual(paused.generationTimestamp, initial.generationTimestamp)
        XCTAssertGreaterThanOrEqual(paused.timestamp, initial.timestamp)
        XCTAssertEqual(paused.volume, initial.volume)
        view.pause()
        XCTAssertEqual(view.state.status, paused)

        view.bufferingPlay()
        let buffered = try XCTUnwrap(view.state.status)
        XCTAssertEqual(buffered.timestamp, paused.timestamp)
        XCTAssertEqual(buffered.volume, initial.volume)
        view.bufferingPause()
        let bufferingPaused = try XCTUnwrap(view.state.status)
        XCTAssertEqual(bufferingPaused.generationTimestamp, buffered.generationTimestamp)
        XCTAssertEqual(bufferingPaused.volume, 1)
        view.play()
        XCTAssertEqual(view.state.status?.timestamp, bufferingPaused.timestamp)
        XCTAssertEqual(view.state.status?.volume, 1)
        view.restart()
        XCTAssertEqual(view.state.status?.timestamp, 0)
        XCTAssertEqual(view.state.status?.volume, initial.volume)
    }

    func testPhotoStoryPlaysWhenHighQualityCacheCompletesBeforeLocalStatus() {
        let view = StoryImageView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.applyMediaStatus(.Fetching(isActive: true, progress: 0.5))
        view.play()
        XCTAssertEqual(view.state, .waiting)

        view.handleImageCacheResult(hasImage: true)
        view.applyMediaStatus(.Local)

        if case .playing = view.state {
        } else {
            XCTFail("Photo story remained stuck instead of playing after local status arrived")
        }
        view.disappear()
    }

    func testPhotoStoryDoesNotAutoPlayWhenPausedBeforeLocalStatus() {
        let view = StoryImageView(frame: CGRect(x: 0, y: 0, width: 200, height: 360))
        view.applyMediaStatus(.Fetching(isActive: true, progress: 0.5))
        view.play()
        view.pause()
        view.applyMediaStatus(.Local)

        if case .playing = view.state {
            XCTFail("Paused photo story should not auto-play when local status arrives")
        }
        view.disappear()
    }

    func testStoryContentContextClaimMissingStoryKeysMarksKeysAsRequested() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
        let keyA = StoryKey(peerId: peerId, id: 1)
        let keyB = StoryKey(peerId: peerId, id: 2)
        var requested = Set<StoryKey>()

        let first = StoryContentContextImpl.claimMissingStoryKeys([keyA, keyB], requested: &requested)
        XCTAssertEqual(first, Set([keyA, keyB]))
        XCTAssertEqual(requested, Set([keyA, keyB]))

        let second = StoryContentContextImpl.claimMissingStoryKeys([keyA, keyB], requested: &requested)
        XCTAssertTrue(second.isEmpty)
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
