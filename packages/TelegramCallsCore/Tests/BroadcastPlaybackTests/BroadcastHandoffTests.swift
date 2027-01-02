import BroadcastPlayback
import CallRules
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

    func testResyncKeepsBufferedPartAndRejoinSkipsExpiredWindow() throws {
        final class Live: BroadcastPlaybackEnvironment, BroadcastCancellable {
            var now = 100.0
            var requests: [Int64] = []
            var answers: [(BroadcastPartOutcome) -> Void] = []
            var starts: [Int64] = []
            var timers = 0
            var discarded: [Int64] = []
            func answer(_ index: Int, _ outcome: BroadcastPartOutcome) throws {
                try XCTUnwrap(answers.indices.contains(index) ? answers[index] : nil)(outcome)
            }
            func cancel() {}
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
                timers += 1
                return self
            }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
                completion(.edge(reportedMs: 100_250))
                return self
            }
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
                requests.append(request.timestampMs)
                answers.append(completion)
                return self
            }
            func deliver(_ segment: BroadcastSegment) {}
            func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
                starts.append(segmentTimestampMs + Int64(offsetMs))
            }
            func setUnifiedPosition(_ positionMs: Int64) { starts.append(positionMs) }
            func discard(_ requests: [BroadcastPartRequest]) { discarded += requests.map(\.timestampMs) }
            func requestRejoin() {}
        }
        let ready = BroadcastPartOutcome.data(bytes: 10, responseTimestamp: 100, info: .init())
        for format in [BroadcastFormat.listener, .unified] {
            let live = Live(), first: Int64 = format == .listener ? 97_000 : 98_000
            let player = BroadcastPlaybackController(format: format, environment: live)
            player.setNetworkClass("handoff \(format)")
            defer { player.stop() }
            player.start()
            XCTAssertEqual(live.requests, [first, first + 1000])
            try live.answer(0, ready)
            XCTAssertEqual(live.requests, [first, first + 1000, first + 2000])
            try live.answer(1, .resyncNeeded(responseTimestamp: 100.25))
            XCTAssertEqual(live.requests.suffix(2), [first + 1000, first + 2000])
            try live.answer(3, ready)
            XCTAssertEqual(live.starts.first, format == .listener ? first + 250 : nil)
            try live.answer(4, .rejoinNeeded)
            XCTAssertEqual(live.requests.count, 5)
            live.now += 40
            player.rejoined()
            XCTAssertEqual(live.requests.suffix(2), [first + 40_000, first + 41_000])
            if format == .unified {
                for index in 5 ... 7 { try live.answer(index, ready) }
                XCTAssertEqual(live.starts, [first + 40_250])
                let timers = live.timers
                player.updatePlayback(positionMs: first + 41_250, isPlaying: false)
                XCTAssertEqual(live.timers, timers)
                player.updatePlayback(positionMs: first + 41_250, isPlaying: true)
                XCTAssertEqual(live.timers, timers + 1)
                live.discarded = []
                player.stop()
                XCTAssertEqual(live.discarded, [first + 41_000, first + 42_000])
            }
        }
    }

    func testAnAnswerInsideTheRequestWaitsForItsEnd() {
        final class Live: BroadcastPlaybackEnvironment {
            final class Task: BroadcastCancellable {
                let cancelled: () -> Void
                init(_ cancelled: @escaping () -> Void) { self.cancelled = cancelled }
                func cancel() { cancelled() }
            }

            let now = 100.0
            var log: [String] = []
            var callbacks: [Any] = []
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
                log.append("wait")
                callbacks.append(action)
                return Task { [unowned self] in log.append("cancel wait") }
            }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
                completion(.edge(reportedMs: 96_500))
                return Task { [unowned self] in log.append("cancel edge") }
            }
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
                log.append("ask")
                callbacks.append(completion)
                completion(.notReady)
                log.append("asked")
                return Task { [unowned self] in log.append("cancel load") }
            }
            func deliver(_ segment: BroadcastSegment) {}
            func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {}
            func setUnifiedPosition(_ positionMs: Int64) {}
            func discard(_ requests: [BroadcastPartRequest]) {}
            func requestRejoin() {}
        }
        let live = Live()
        var player: BroadcastPlaybackController? = BroadcastPlaybackController(format: .listener, environment: live)
        weak var gone = player
        player?.start()
        XCTAssertEqual(live.log, ["ask", "asked", "wait", "ask", "asked", "wait"])
        live.log = []
        player?.stop()
        XCTAssertEqual(live.log, ["cancel wait", "cancel wait"])
        player = nil
        XCTAssertEqual(live.callbacks.count, 4)
        XCTAssertNil(gone)
    }

    func testANewPlayStartsAfreshAndTheStoppedOneIsForgotten() throws {
        final class Listener: BroadcastListenerPlatform {
            final class Task: BroadcastCancellable {
                static var alive = 0
                init() { Task.alive += 1 }
                deinit { Task.alive -= 1 }
                func cancel() {}
            }

            var now = 100.0
            var loads: [(request: BroadcastPartRequest, answer: (BroadcastPartOutcome, NSObject?) -> Void)] = []
            var log: [String] = []
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable { Task() }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
                completion(.edge(reportedMs: Int64(now * 1000)))
                return Task()
            }
            func loadPart(
                _ request: BroadcastPartRequest,
                completion: @escaping (BroadcastPartOutcome, NSObject?) -> Void
            ) -> BroadcastCancellable {
                loads.append((request, completion))
                return Task()
            }
            func setPlaying(_ isPlaying: Bool) { log.append(isPlaying ? "start" : "stop") }
            func addAudio(_ part: NSObject, at timestampMs: Int64) { log.append("audio \(timestampMs)") }
            func addVideo(_ part: NSObject, of endpointId: String, at timestampMs: Int64) {}
            func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
                log.append("play \(segmentTimestampMs)")
            }
            func requestRejoin() {}
        }
        let listener = Listener()
        let ready = BroadcastPartOutcome.data(bytes: 10, responseTimestamp: 100, info: .init(audioDurationMs: 1000))
        var session: BroadcastListenerSession<Listener>? = BroadcastListenerSession(platform: listener)
        weak var gone = session
        session?.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(listener.loads.map(\.request.timestampMs), [97_000, 98_000])
        var part: NSObject? = NSObject()
        weak var held = part
        listener.loads[1].answer(ready, part)
        part = nil
        XCTAssertNotNil(held)
        session?.setMode(.none, keepBroadcastIfWasEnabled: false)
        XCTAssertNil(held)
        XCTAssertEqual(listener.log, ["start", "stop"])

        listener.now = 130
        session?.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        let late = listener.loads[0].answer
        listener.loads.removeFirst(listener.loads.count - 2)
        XCTAssertEqual(listener.loads.map(\.request.timestampMs), [127_000, 128_000])
        late(ready, NSObject())
        XCTAssertEqual(listener.log, ["start", "stop", "start"])
        listener.loads[0].answer(ready, NSObject())
        XCTAssertEqual(listener.log, ["start", "stop", "start", "audio 127000", "play 127000"])
        XCTAssertEqual(listener.loads.count, 3)

        session?.stop()
        session = nil
        XCTAssertNil(gone)
        listener.loads[1].answer(ready, NSObject())
        XCTAssertEqual(listener.log.last, "stop")
        listener.loads = []
        XCTAssertEqual(Listener.Task.alive, 0)
    }

    func testUnwatchReleasesVideoThatFinishedBeforeTheRestOfItsSegment() throws {
        final class Listener: BroadcastListenerPlatform, BroadcastCancellable {
            let now = 100.0
            var loads: [BroadcastPartRequest: (BroadcastPartOutcome, NSObject?) -> Void] = [:]
            func cancel() {}
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable { self }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable { completion(.edge(reportedMs: 100_000)); return self }
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, NSObject?) -> Void) -> BroadcastCancellable { loads[request] = completion; return self }
            func setPlaying(_ isPlaying: Bool) {}
            func addAudio(_ part: NSObject, at timestampMs: Int64) {}
            func addVideo(_ part: NSObject, of endpointId: String, at timestampMs: Int64) { XCTFail("Unwatched video delivered") }
            func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {}
            func requestRejoin() { XCTFail("Unexpected rejoin") }
        }
        let listener = Listener(), session = BroadcastListenerSession(platform: listener)
        defer { session.stop() }
        session.setRequestedVideoChannels([.init(endpointId: "one", minQuality: .thumbnail, maxQuality: .full)])
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        let first = try XCTUnwrap(listener.loads.keys.min { $0.timestampMs < $1.timestampMs })
        let ready = BroadcastPartOutcome.data(bytes: 10, responseTimestamp: listener.now, info: .init(videoChannels: ["one": 1]))
        try XCTUnwrap(listener.loads.removeValue(forKey: first))(ready, NSObject())
        let video = try XCTUnwrap(listener.loads.keys.first { if case .video = $0.kind { return true }; return false })
        var part: NSObject? = NSObject()
        weak var held = part
        try XCTUnwrap(listener.loads.removeValue(forKey: video))(ready, part)
        part = nil
        XCTAssertNotNil(held)
        session.setRequestedVideoChannels([])
        XCTAssertNil(held)
    }

    func testSwitchToRtcFromPlayingCallbackPublishesOnlyRtc() {
        var modes: [BroadcastHandoffCoordinator.Mode] = []
        call.networkStateUpdated = { modes.append($0.mode) }
        call.broadcastPlayingUpdated = { [weak call] playing in
            if playing {
                XCTAssertEqual(call?.networkState.mode, BroadcastHandoffCoordinator.Mode.none)
                call?.setMode(.rtc, keepBroadcastIfWasEnabled: false)
            }
        }
        call.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(modes, [.rtc])
        XCTAssertEqual(call.networkState.mode, .rtc)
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
