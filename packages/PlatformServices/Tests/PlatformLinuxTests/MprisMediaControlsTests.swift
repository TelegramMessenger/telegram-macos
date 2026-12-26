import Foundation
import PlatformServices
import XCTest
@testable import PlatformLinux

final class MprisMediaControlsTests: XCTestCase {
    private final class FakeBus: MprisBus {
        var calls: [String] = []
        var onPlayerChange: (() -> Void)?
        var player: MprisPlayer? { didSet { onPlayerChange?() } }
        var replies: [(Bool) -> Void] = []
        var acceptsAtOnce = true
        var handler: ((MprisEvent) -> Void)?

        func export(_ player: MprisPlayer, reply: @escaping (Bool) -> Void) {
            calls.append("export")
            self.player = player
            if acceptsAtOnce { reply(true) } else { replies.append(reply) }
        }

        func update(_ player: MprisPlayer, changed: Set<MprisProperty>) {
            calls.append("update " + changed.map(\.rawValue).sorted().joined(separator: ","))
            self.player = player
        }

        func seeked(to position: Int64) { calls.append("seeked \(position)") }
        func withdraw() { calls.append("withdraw") }

        func observe(_ handler: @escaping (MprisEvent) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation { [weak self] in self?.handler = nil }
        }

        func takeCalls() -> [String] {
            defer { calls = [] }
            return calls
        }
    }

    private let bus = FakeBus()
    private var clock = 100.0
    private var controls: MprisMediaControls!
    private var observation: PlatformObservation?
    private var received: [PlatformMediaCommand] = []

    override func setUp() {
        super.setUp()
        controls = MprisMediaControls(bus: bus) { [unowned self] in self.clock }
        observation = controls.observeCommands { [unowned self] in
            self.received.append($0)
            return true
        }
    }

    private func publish(_ title: String = "Song", artist: String? = "Artist", state: PlatformNowPlaying.State = .playing, duration: Double = 60, elapsed: Double = 0, rate: Double = 1, trackIdentity: UUID? = nil) {
        controls.publish(PlatformNowPlaying(title: title, artist: artist, kind: .audio, state: state, duration: duration, elapsed: elapsed, rate: rate, trackIdentity: trackIdentity))
    }

    private func send(_ event: MprisEvent) -> [PlatformMediaCommand] {
        received = []
        bus.handler?(event)
        return received
    }

    func testTheFirstItemExportsThePlayer() throws {
        controls.setAvailable([.nextTrack, .seek])
        XCTAssertEqual(bus.takeCalls(), [])
        publish("So\0ng", elapsed: 1.5, rate: 2)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        let player = try XCTUnwrap(bus.player)
        XCTAssertEqual(player.status.rawValue, "Playing")
        XCTAssertEqual(player.rate, 2)
        XCTAssertEqual(player.metadata, MprisMetadata(trackID: "/org/telegram/desktop/track/1", length: 60_000_000, title: "Song", artists: ["Artist"]))
        XCTAssertEqual([player.canGoNext, player.canGoPrevious, player.canSeek], [true, false, true])
        XCTAssertEqual(controls.position, 1_500_000)
        clock += 2
        XCTAssertEqual(controls.position, 5_500_000)
        clock += 1000
        XCTAssertEqual(controls.position, 60_000_000)
    }

    func testPausingKeepsTheLastRateAndHoldsThePosition() {
        publish(rate: 1.5)
        clock += 2
        publish(state: .paused, elapsed: 3, rate: 0)
        XCTAssertEqual(bus.takeCalls(), ["export", "update PlaybackStatus"])
        XCTAssertEqual(bus.player?.rate, 1.5)
        clock += 10
        XCTAssertEqual(controls.position, 3_000_000)
    }

    func testNonPlayingItemsHoldPositionWithPositiveRate() {
        for state in [PlatformNowPlaying.State.paused, .stopped] {
            publish(state: state, elapsed: 8, rate: 2)
            clock += 5
            XCTAssertEqual(controls.position, 8_000_000)
            controls.setAvailable(.seek)
            XCTAssertEqual(send(.seek(offset: 2_000_000)), [.seek(10)])
            controls.setAvailable([])
            XCTAssertFalse(bus.takeCalls().contains { $0.hasPrefix("seeked") })
        }
    }

    func testOnlyJumpsAreReportedAsSeeked() {
        publish()
        clock += 5
        publish(elapsed: 5.3)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        publish(elapsed: 30)
        XCTAssertEqual(bus.takeCalls(), ["seeked 30000000"])
        publish(state: .paused, elapsed: 30, rate: 0)
        publish(state: .paused, elapsed: 30.2, rate: 0)
        XCTAssertEqual(bus.takeCalls(), ["update PlaybackStatus", "seeked 30200000"])
    }

    func testReachingTheEndIsNotASeek() {
        publish(elapsed: 59, rate: 2)
        clock += 1
        XCTAssertEqual(controls.position, 60_000_000)
        controls.setAvailable(.seek)
        clock += 3
        controls.setAvailable(.seek)
        XCTAssertEqual(bus.takeCalls(), ["export", "update CanSeek"])
        clock += 1
        publish(state: .paused, elapsed: 60, rate: 0)
        XCTAssertEqual(bus.takeCalls(), ["update PlaybackStatus"])
        publish(elapsed: 15, rate: 2)
        XCTAssertEqual(bus.takeCalls(), ["update PlaybackStatus", "seeked 15000000"])
    }

    func testBufferingIsCorrectedOncePlaybackContinues() {
        publish(elapsed: 10)
        publish(elapsed: 10, rate: 0)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        clock += 4
        XCTAssertEqual(controls.position, 10_000_000)
        publish(elapsed: 10)
        XCTAssertEqual(bus.takeCalls(), ["seeked 10000000"])
    }

    func testANewTrackGetsItsOwnIdentifierWithoutSeeked() {
        publish(elapsed: 40)
        publish("Next")
        XCTAssertEqual(bus.takeCalls(), ["export", "update Metadata"])
        XCTAssertEqual(bus.player?.metadata.trackID, "/org/telegram/desktop/track/2")
        publish("Next", duration: 61)
        XCTAssertEqual(bus.player?.metadata.trackID, "/org/telegram/desktop/track/2")
    }

    func testIdenticalMetadataWithDifferentIdentitiesRejectsTheOldSetPosition() throws {
        controls.setAvailable(.seek)
        publish(trackIdentity: UUID())
        let first = try XCTUnwrap(bus.player?.metadata.trackID)
        publish(trackIdentity: UUID())
        let second = try XCTUnwrap(bus.player?.metadata.trackID)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(bus.takeCalls(), ["export", "update Metadata"])
        XCTAssertEqual(send(.setPosition(trackID: first, position: 2_000_000)), [])
        XCTAssertEqual(send(.setPosition(trackID: second, position: 2_000_000)), [.seek(2)])
    }

    func testExplicitIdentitySurvivesSeekAndMetadataChanges() throws {
        let identity = UUID()
        publish(trackIdentity: identity)
        let track = try XCTUnwrap(bus.player?.metadata.trackID)
        publish(elapsed: 12, trackIdentity: identity)
        XCTAssertEqual(bus.player?.metadata.trackID, track)
        publish("Renamed", artist: "Updated", duration: 61, elapsed: 12, trackIdentity: identity)
        XCTAssertEqual(bus.player?.metadata.trackID, track)
        XCTAssertEqual(bus.takeCalls(), ["export", "seeked 12000000", "update Metadata"])
    }

    func testANewTrackThatResumesPartwayReportsItsPosition() {
        publish()
        clock += 5
        publish("Next", elapsed: 30)
        XCTAssertEqual(bus.takeCalls(), ["export", "update Metadata", "seeked 30000000"])
        clock += 1
        publish("Third", elapsed: 0.2)
        XCTAssertEqual(bus.takeCalls(), ["update Metadata"])
        publish("Fourth", state: .paused, elapsed: 12, rate: 0)
        XCTAssertEqual(bus.takeCalls(), ["update Metadata,PlaybackStatus", "seeked 12000000"])
    }

    func testAnUnknownLengthIsLeftOutAndCannotBeSeeked() {
        controls.setAvailable(.seek)
        publish(artist: "", duration: .infinity)
        clock += 2
        controls.setAvailable(.seek)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        XCTAssertNil(bus.player?.metadata.length)
        XCTAssertEqual(bus.player?.metadata.artists, [])
        XCTAssertEqual(bus.player?.canSeek, false)
        XCTAssertEqual(send(.seek(offset: 5)), [])
        XCTAssertEqual(send(.setPosition(trackID: "/org/telegram/desktop/track/1", position: 0)), [])
    }

    func testPlaybackMethodsBecomeCommands() {
        XCTAssertEqual(send(.play), [])
        publish()
        XCTAssertEqual([MprisEvent.play, .pause, .playPause, .stop].flatMap(send), [.play, .pause, .togglePlayPause, .pause])
        XCTAssertEqual([MprisEvent.next, .previous, .seek(offset: 1)].flatMap(send), [])
        controls.setAvailable([.nextTrack, .previousTrack])
        XCTAssertEqual([MprisEvent.next, .previous].flatMap(send), [.nextTrack, .previousTrack])
        observation?.cancel()
        XCTAssertEqual(send(.play), [])
    }

    func testRelativeSeekStartsAtTheCurrentPosition() {
        controls.setAvailable([.nextTrack, .seek])
        publish(elapsed: 10)
        clock += 5
        XCTAssertEqual(send(.seek(offset: 3_000_000)), [.seek(18)])
        XCTAssertEqual(send(.seek(offset: -20_000_000)), [.seek(0)])
        XCTAssertEqual(send(.seek(offset: .min)), [.seek(0)])
        XCTAssertEqual(send(.seek(offset: .max)), [.nextTrack])
        controls.setAvailable(.seek)
        XCTAssertEqual(send(.seek(offset: 60_000_000)), [])
    }

    func testRelativeSeekUsesTheAdvertisedMicroseconds() {
        controls.setAvailable([.nextTrack, .seek])
        publish(duration: 60.3, elapsed: 57.1)
        XCTAssertEqual(send(.seek(offset: 3_200_000)), [.seek(60.3)])
        XCTAssertEqual(send(.seek(offset: 3_200_001)), [.nextTrack])
        publish(duration: 10, elapsed: 4.0000004)
        XCTAssertEqual(controls.position, 4_000_000)
        XCTAssertEqual(send(.seek(offset: 6_000_000)), [.seek(10)])
        XCTAssertEqual(send(.seek(offset: -4_000_000)), [.seek(0)])
        controls.setAvailable(.seek)
        XCTAssertEqual(send(.seek(offset: 6_000_000)), [.seek(10)])
        XCTAssertEqual(send(.seek(offset: 6_000_001)), [])
    }

    func testSetPositionIgnoresOldTracksAndPositionsOutsideTheTrack() {
        controls.setAvailable(.seek)
        publish()
        bus.onPlayerChange = { [unowned self] in XCTAssertEqual(send(.setPosition(trackID: "/org/telegram/desktop/track/1", position: 1_000_000)), []) }
        publish("Next")
        let current = "/org/telegram/desktop/track/2"
        XCTAssertEqual(send(.setPosition(trackID: "/org/telegram/desktop/track/1", position: 1_000_000)), [])
        XCTAssertEqual(send(.setPosition(trackID: current, position: -1)), [])
        XCTAssertEqual(send(.setPosition(trackID: current, position: 60_000_001)), [])
        XCTAssertEqual(send(.setPosition(trackID: current, position: 60_000_000)), [.seek(60)])
        XCTAssertEqual(send(.setPosition(trackID: current, position: 2_500_000)), [.seek(2.5)])
    }

    func testChangesDuringTheExportFollowItsReply() {
        bus.acceptsAtOnce = false
        publish()
        publish("Next")
        controls.setAvailable(.nextTrack)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        XCTAssertEqual(send(.play), [])
        bus.replies.removeFirst()(true)
        XCTAssertEqual(bus.takeCalls(), ["update CanGoNext,Metadata"])
        XCTAssertEqual(send(.play), [.play])
    }

    func testARefusedOrLatePlayerIsNotUpdated() {
        bus.acceptsAtOnce = false
        publish()
        controls.publish(nil)
        bus.replies.removeFirst()(true)
        XCTAssertEqual(bus.takeCalls(), ["export", "withdraw"])
        publish()
        bus.replies.removeFirst()(false)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        XCTAssertEqual(send(.play), [])
        bus.acceptsAtOnce = true
        publish(state: .paused, rate: 0)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        XCTAssertEqual(send(.play), [.play])
    }

    func testTheCurrentItemReturnsWithTheBus() {
        publish()
        _ = bus.takeCalls()
        XCTAssertEqual(send(.busLost), [])
        XCTAssertEqual(send(.play), [])
        bus.handler?(.busAvailable)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        controls.publish(nil)
        controls.publish(nil)
        bus.handler?(.busAvailable)
        XCTAssertEqual(bus.takeCalls(), ["withdraw"])
    }

    func testChangesWhileDisconnectedWaitForTheBus() {
        publish()
        _ = bus.takeCalls()
        bus.handler?(.busLost)
        publish("Next")
        controls.setAvailable(.nextTrack)
        XCTAssertEqual(bus.takeCalls(), [])
        XCTAssertEqual(send(.next), [])
        bus.handler?(.busAvailable)
        XCTAssertEqual(bus.takeCalls(), ["export"])
        XCTAssertEqual(bus.player?.metadata.title, "Next")
        XCTAssertEqual(send(.next), [.nextTrack])
    }

    func testReleaseWithdrawsAnActiveOrPendingExport() {
        for immediate in [true, false] {
            let bus = FakeBus()
            bus.acceptsAtOnce = immediate
            var owner: MprisMediaControls? = MprisMediaControls(bus: bus)
            owner?.publish(PlatformNowPlaying(title: "Song", kind: .audio, state: .playing, duration: 60, elapsed: 0, rate: 1))
            owner = nil
            bus.replies.first?(true)
            XCTAssertEqual(bus.takeCalls(), ["export", "withdraw"])
            XCTAssertNil(bus.handler)
        }
    }

    func testReleasingTheControlsStopsListening() {
        XCTAssertNotNil(bus.handler)
        controls = nil
        XCTAssertNil(bus.handler)
    }
}
