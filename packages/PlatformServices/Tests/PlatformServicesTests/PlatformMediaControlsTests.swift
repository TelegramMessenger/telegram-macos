import XCTest
@testable import PlatformServices

final class PlatformMediaControlsTests: XCTestCase {
    private func item(_ title: String = "Song", state: PlatformNowPlaying.State = .playing, duration: Double = 60, elapsed: Double = 12, rate: Double = 1.5, trackIdentity: UUID? = nil) -> PlatformNowPlaying {
        PlatformNowPlaying(title: title, artist: "Artist", kind: .audio, state: state, duration: duration, elapsed: elapsed, rate: rate, trackIdentity: trackIdentity)
    }

    func testTimesStayInsideTheItem() {
        for (duration, elapsed, rate) in [(Double.infinity, Double.nan, Double.nan), (-10, -5, -2)] {
            let value = item(duration: duration, elapsed: elapsed, rate: rate)
            XCTAssertEqual([value.duration, value.elapsed, value.rate], [0, 0, 0])
        }
        XCTAssertEqual(item(elapsed: 100).elapsed, 60)
    }

    func testAdvancingFollowsTheRateAndStopsAtTheEnd() {
        XCTAssertEqual(item().advanced(by: 10).elapsed, 27)
        XCTAssertEqual(item().advanced(by: 1000).elapsed, 60)
        XCTAssertEqual(item().advanced(by: -5).elapsed, 12)
        XCTAssertEqual(item(rate: 0).advanced(by: 10).elapsed, 12)
    }

    func testOnlyThePositionMayDifferForTheSamePlayback() {
        XCTAssertTrue(item(elapsed: 40).differsOnlyInPosition(from: item()))
        for other in [item("Other"), item(state: .paused), item(duration: 61), item(rate: 1)] {
            XCTAssertFalse(other.differsOnlyInPosition(from: item()))
        }
        XCTAssertFalse(PlatformNowPlaying(title: "Song", artist: "Artist", kind: .video, state: .playing, duration: 60, elapsed: 12, rate: 1.5).differsOnlyInPosition(from: item()))
    }

    func testTrackIdentitySurvivesAdvancingAndDistinguishesIdenticalMetadata() {
        let identity = UUID()
        let original = item(trackIdentity: identity)
        let advanced = original.advanced(by: 10)
        XCTAssertEqual(advanced.trackIdentity, identity)
        XCTAssertTrue(advanced.differsOnlyInPosition(from: original))
        XCTAssertFalse(original.differsOnlyInPosition(from: item(trackIdentity: UUID())))
        XCTAssertFalse(original.differsOnlyInPosition(from: item()))
    }

    func testMemoryControlsRefuseUnavailableCommandsAndStopAfterCancelling() {
        let controls = MemoryMediaControls()
        var received: [PlatformMediaCommand] = []
        let observation = controls.observeCommands { received.append($0); return true }
        XCTAssertFalse(controls.send(.nextTrack))
        XCTAssertFalse(controls.send(.seek(3)))
        XCTAssertTrue(controls.send(.play))
        controls.setAvailable([.nextTrack, .seek])
        XCTAssertTrue(controls.send(.nextTrack))
        XCTAssertTrue(controls.send(.seek(3)))
        XCTAssertFalse(controls.send(.previousTrack))
        XCTAssertEqual(received, [.play, .nextTrack, .seek(3)])
        observation.cancel()
        XCTAssertFalse(controls.send(.play))
        XCTAssertEqual(controls.handlers.count, 0)
    }

    func testTheNewestHandlerAnswersFirstAndMayPassTheCommandOn() {
        let handlers = PlatformMediaCommandHandlers()
        var calls: [String] = []
        let first = handlers.add { _ in calls.append("first"); return true }
        let second = handlers.add { command in calls.append("second"); return command == .pause }
        XCTAssertTrue(handlers.send(.pause))
        XCTAssertEqual(calls, ["second"])
        XCTAssertTrue(handlers.send(.play))
        XCTAssertEqual(calls, ["second", "second", "first"])
        first.cancel()
        XCTAssertFalse(handlers.send(.play))
        second.cancel()
    }

    func testCommandDeliveryKeepsItsSnapshotWhenHandlersChange() {
        let handlers = PlatformMediaCommandHandlers()
        var calls: [String] = []
        var lifetime: PlatformObservation? = PlatformBlockObservation { XCTAssertEqual(handlers.count, 2) }
        weak var released = lifetime
        let first = handlers.add { [lifetime] _ in calls.append("first"); return lifetime != nil }
        lifetime = nil
        var added: PlatformObservation?
        let second = handlers.add { _ in
            calls.append("second")
            first.cancel()
            added = handlers.add { _ in calls.append("added"); return true }
            return false
        }
        XCTAssertTrue(handlers.send(.play))
        XCTAssertEqual(calls, ["second", "first"])
        XCTAssertNil(released)
        XCTAssertTrue(handlers.send(.pause))
        XCTAssertEqual(calls, ["second", "first", "added"])
        withExtendedLifetime(added) { second.cancel() }
    }

    func testTheHeadlessPlatformKeepsWhatIsPublished() throws {
        let controls = try XCTUnwrap(Platform.headless(windows: HeadlessWindows()).mediaControls as? MemoryMediaControls)
        controls.publish(item())
        XCTAssertEqual(controls.item?.title, "Song")
        controls.publish(nil)
        XCTAssertNil(controls.item)
    }
}
