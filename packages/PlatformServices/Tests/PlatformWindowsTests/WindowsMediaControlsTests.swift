import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsMediaControlsTests: XCTestCase {
    private final class FakeHost: WindowsMediaControlsHost {
        var updates: [WindowsMediaControlsUpdate] = []
        var clearCalls = 0
        var acceptsUpdates = true
        var acceptsClear = true
        var handler: ((WindowsMediaControlsEvent) -> Void)?

        func apply(_ update: WindowsMediaControlsUpdate) -> Bool {
            updates.append(update)
            return acceptsUpdates
        }

        func clear() -> Bool {
            clearCalls += 1
            return acceptsClear
        }

        func observe(_ handler: @escaping (WindowsMediaControlsEvent) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation { [weak self] in self?.handler = nil }
        }

        func takeUpdates() -> [WindowsMediaControlsUpdate] {
            defer { updates = [] }
            return updates
        }
    }

    private final class FakeScheduler: WindowsMediaTimelineScheduling {
        var interval: TimeInterval?
        var handler: (() -> Void)?
        var scheduleCalls = 0
        var cancelCalls = 0

        func schedule(interval: TimeInterval, handler: @escaping () -> Void) -> PlatformObservation {
            self.interval = interval
            self.handler = handler
            scheduleCalls += 1
            return PlatformBlockObservation { [weak self] in
                self?.handler = nil
                self?.cancelCalls += 1
            }
        }

        func fire() {
            handler?()
        }
    }

    private let host = FakeHost()
    private let scheduler = FakeScheduler()
    private var clock = 100.0
    private var controls: WindowsMediaControls!
    private var commandObservation: PlatformObservation?
    private var received: [PlatformMediaCommand] = []

    override func setUp() {
        super.setUp()
        controls = WindowsMediaControls(host: host, scheduler: scheduler) { [unowned self] in self.clock }
        commandObservation = controls.observeCommands { [unowned self] in
            self.received.append($0)
            return true
        }
    }

    override func tearDown() {
        commandObservation?.cancel()
        controls = nil
        super.tearDown()
    }

    private func publish(_ title: String = "Song", artist: String? = "Artist", state: PlatformNowPlaying.State = .playing, duration: Double = 60, elapsed: Double = 0, rate: Double = 1) {
        controls.publish(PlatformNowPlaying(title: title, artist: artist, kind: .audio, state: state, duration: duration, elapsed: elapsed, rate: rate))
    }

    private func send(_ event: WindowsMediaControlsEvent) -> [PlatformMediaCommand] {
        received = []
        host.handler?(event)
        return received
    }

    func testTheFirstItemSendsASanitizedFullSnapshot() throws {
        controls.setAvailable([.nextTrack, .seek])
        XCTAssertTrue(host.updates.isEmpty)
        publish("So\0ng", artist: "Art\0ist", elapsed: 1.5, rate: 2)
        let update = try XCTUnwrap(host.updates.first)
        XCTAssertEqual(host.updates.count, 1)
        XCTAssertEqual(update.sections, .all)
        XCTAssertEqual(update.snapshot.metadata, WindowsMediaMetadata(title: "Song", artist: "Artist", isVideo: false))
        XCTAssertEqual(update.snapshot.playback, WindowsMediaPlayback(status: .playing, rate: 2))
        XCTAssertEqual(update.snapshot.commands, [.nextTrack, .seek])
        XCTAssertEqual(update.snapshot.timeline, WindowsMediaTimeline(positionTicks: 15_000_000, durationTicks: 600_000_000, rate: 2))
    }

    func testOnlyChangedPartsAreSent() {
        publish()
        XCTAssertEqual(host.takeUpdates().count, 1)

        clock += 2
        publish()
        XCTAssertTrue(host.takeUpdates().isEmpty)

        publish("Next")
        XCTAssertEqual(host.takeUpdates().first?.sections, .metadata)

        publish("Next", state: .paused)
        XCTAssertEqual(host.takeUpdates().first?.sections, .playback)

        controls.setAvailable([.previousTrack])
        XCTAssertEqual(host.takeUpdates().first?.sections, .commands)

        publish("Next", state: .paused, duration: 61)
        XCTAssertEqual(host.takeUpdates().first?.sections, .timeline)
    }

    func testTimelineIsRefreshedEveryFiveSecondsOnlyForPlayingMediaWithALength() {
        publish(elapsed: 10)
        XCTAssertEqual(scheduler.interval, 5)
        XCTAssertEqual(scheduler.scheduleCalls, 1)
        _ = host.takeUpdates()

        clock += 5
        scheduler.fire()
        let refresh = host.takeUpdates().first
        XCTAssertEqual(refresh?.sections, .timeline)
        XCTAssertEqual(refresh?.snapshot.timeline?.positionTicks, 150_000_000)

        scheduler.fire()
        XCTAssertEqual(host.takeUpdates().first?.sections, .timeline)
        XCTAssertEqual(scheduler.scheduleCalls, 1)

        publish(state: .paused)
        XCTAssertEqual(scheduler.cancelCalls, 1)
        XCTAssertNil(scheduler.handler)
        _ = host.takeUpdates()
        scheduler.fire()
        XCTAssertTrue(host.takeUpdates().isEmpty)
    }

    func testBufferingAndUnknownLengthDoNotRefreshTheTimeline() {
        publish(rate: 0)
        XCTAssertEqual(host.updates.first?.snapshot.playback.status, .buffering)
        XCTAssertNil(scheduler.handler)

        scheduler.handler = nil
        scheduler.scheduleCalls = 0
        publish(duration: .infinity)
        XCTAssertNil(host.updates.last?.snapshot.timeline?.durationTicks)
        XCTAssertNil(scheduler.handler)
    }

    func testUnknownAndUnavailableButtonsAreIgnored() {
        XCTAssertEqual(send(.button(.play)), [])
        publish()
        XCTAssertEqual(send(.unknownButton("shuffle")), [])
        XCTAssertEqual(send(.button(.stop)), [])
        XCTAssertEqual([WindowsMediaControlsEvent.button(.play), .button(.pause), .button(.togglePlayPause)].flatMap(send), [.play, .pause, .togglePlayPause])
        XCTAssertEqual(send(.button(.nextTrack)), [])
        XCTAssertEqual(send(.button(.previousTrack)), [])
        controls.setAvailable([.nextTrack, .previousTrack])
        XCTAssertEqual(send(.button(.nextTrack)), [.nextTrack])
        XCTAssertEqual(send(.button(.previousTrack)), [.previousTrack])
        commandObservation?.cancel()
        XCTAssertEqual(send(.button(.play)), [])
    }

    func testRequestedPositionsOutsideTheTrackAreIgnored() {
        controls.setAvailable(.seek)
        publish()
        XCTAssertEqual(send(.seek(positionTicks: -1)), [])
        XCTAssertEqual(send(.seek(positionTicks: 600_000_001)), [])
        XCTAssertEqual(send(.seek(positionTicks: 600_000_000)), [.seek(60)])
        XCTAssertEqual(send(.seek(positionTicks: 25_000_000)), [.seek(2.5)])

        controls.publish(nil)
        publish(duration: .infinity)
        XCTAssertEqual(send(.seek(positionTicks: 0)), [])
    }

    func testARefusedUpdateIsFollowedByAFullUpdate() {
        host.acceptsUpdates = false
        publish()
        XCTAssertEqual(host.updates.count, 1)
        XCTAssertEqual(host.updates.first?.sections, .all)
        XCTAssertEqual(send(.button(.play)), [])

        host.acceptsUpdates = true
        publish()
        XCTAssertEqual(host.updates.count, 2)
        XCTAssertEqual(host.updates.last?.sections, .all)
        XCTAssertEqual(send(.button(.play)), [.play])
    }

    func testLostControlsReturnWithAFullUpdate() {
        publish()
        _ = host.takeUpdates()
        host.handler?(.controlsLost)
        XCTAssertEqual(send(.button(.play)), [])
        host.handler?(.controlsAvailable)
        let updates = host.takeUpdates()
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(updates.first?.sections, .all)
        XCTAssertEqual(send(.button(.play)), [.play])
    }

    func testClearingIsIdempotent() {
        publish()
        controls.publish(nil)
        controls.publish(nil)
        XCTAssertEqual(host.clearCalls, 1)
        XCTAssertEqual(send(.button(.play)), [])
        publish("Next")
        XCTAssertEqual(host.updates.last?.sections, .all)
    }

    func testConcurrentPublishesReachTheHostAsWholeOrderedUpdates() {
        DispatchQueue.concurrentPerform(iterations: 40) { index in
            controls.publish(PlatformNowPlaying(title: "Song \(index)", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1))
        }
        XCTAssertEqual(host.updates.count, 40)
        XCTAssertEqual(Set(host.updates.map { $0.snapshot.metadata.title }).count, 40)
        XCTAssertTrue(host.updates.allSatisfy { !$0.sections.isEmpty })
    }

    func testReleasingTheControlsStopsListening() {
        XCTAssertNotNil(host.handler)
        controls = nil
        XCTAssertNil(host.handler)
    }
}
