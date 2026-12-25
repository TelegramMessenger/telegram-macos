import BroadcastPlayback
import XCTest

final class BroadcastHandoffTests: XCTestCase {
    private final class Tick: BroadcastCancellable {
        let delay: Double
        let fire: () -> Void
        var cancellations = 0

        init(_ delay: Double, _ fire: @escaping () -> Void) {
            self.delay = delay
            self.fire = fire
        }

        func cancel() { cancellations += 1 }
    }

    private var ticks: [Tick] = []
    private lazy var call = BroadcastHandoffCoordinator { [weak self] delay, fire in
        let tick = Tick(delay, fire)
        self?.ticks.append(tick)
        return tick
    }

    func testListenerKeepsPlayingUntilRtcConnects() throws {
        var playing: [Bool] = []
        call.broadcastPlayingUpdated = { playing.append($0) }
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(playing, [true])
        XCTAssertFalse(call.networkState.isConnected)
        try XCTUnwrap(ticks.first).fire()
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: false, mode: .broadcast))
        call.setMode(.none, keepBroadcastIfWasEnabled: true)
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: true, mode: .none))
        call.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        call.setRtcConnected(false)
        try XCTUnwrap(ticks.last).fire()
        XCTAssertEqual(ticks.map(\.delay), [0, 0.5, 0.5])
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: true, mode: .rtc))
        XCTAssertEqual(playing, [true])
        call.setRtcConnected(true)
        XCTAssertEqual(playing, [true, false])
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
    }

    func testKeptListenerConnectsOnFirstTickDuringRejoin() throws {
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        call.setMode(.none, keepBroadcastIfWasEnabled: true)
        call.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(call.isBroadcastPlaying)
        XCTAssertEqual(call.networkState, .init(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
        try XCTUnwrap(ticks.first).fire()
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: true, mode: .rtc))
    }

    func testLosingRtcEndsTheHandoff() throws {
        call.setRtcConnected(true)
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        try XCTUnwrap(ticks.first).fire()
        call.setMode(.rtc, keepBroadcastIfWasEnabled: true)
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: true, mode: .rtc))
        call.setRtcConnected(false)
        XCTAssertFalse(call.isBroadcastPlaying)
        XCTAssertEqual(call.networkState, .init(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
    }

    func testLosingRtcStopsKeptPlaybackEvenAfterReenteringBroadcast() throws {
        call.setRtcConnected(true)
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        try XCTUnwrap(ticks.first).fire()
        call.setMode(.none, keepBroadcastIfWasEnabled: true)
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(call.isBroadcastPlaying)
        XCTAssertEqual(call.networkState, .init(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .broadcast))
        try XCTUnwrap(ticks.last).fire()
        XCTAssertEqual(call.networkState, .init(isConnected: true, isTransitioningFromBroadcastToRtc: false, mode: .broadcast))
        call.setRtcConnected(false)
        XCTAssertFalse(call.isBroadcastPlaying)
    }

    func testLeavingWithoutKeepStopsImmediately() throws {
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        try XCTUnwrap(ticks.first).fire()
        call.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        XCTAssertFalse(call.isBroadcastPlaying)
        XCTAssertEqual(call.networkState, .init(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
        var updates = 0
        call.networkStateUpdated = { _ in updates += 1 }
        call.stop()
        call.setRtcConnected(true)
        XCTAssertEqual(call.networkState, .init(isConnected: false, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
        XCTAssertEqual(updates, 0)
    }

    func testStopCancelsOnceAndIgnoresLateTick() throws {
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        let tick = try XCTUnwrap(ticks.first)
        let state = call.networkState
        var updates = 0
        call.networkStateUpdated = { _ in updates += 1 }
        call.stop()
        call.stop()
        tick.fire()
        call.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        call.setRtcConnected(true)
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(tick.cancellations, 1)
        XCTAssertEqual(ticks.count, 1)
        XCTAssertEqual(call.networkState, state)
        XCTAssertEqual(updates, 0)
        XCTAssertFalse(call.isBroadcastPlaying)
    }

    func testStopFromConnectedCallbackDoesNotScheduleAnotherTick() throws {
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        call.networkStateUpdated = { [weak call] state in
            if state.isConnected { call?.stop() }
        }
        try XCTUnwrap(ticks.first).fire()
        XCTAssertFalse(call.isBroadcastPlaying)
        XCTAssertEqual(ticks.map(\.delay), [0])
    }
}
