import BroadcastPlayback
import XCTest

final class BroadcastPlaybackControllerTests: XCTestCase {
    func testResyncKeepsBufferedPartAndRejoinSkipsExpiredWindow() throws {
        final class Live: BroadcastPlaybackEnvironment, BroadcastCancellable {
            var now = 100.0
            var requests: [Int64] = []
            var answers: [(BroadcastPartOutcome, Int64?) -> Void] = []
            var starts: [Int64] = []
            var timers = 0
            var shown: [Int64] = []
            var discarded: [Int64] = []
            var readPart: ((UInt64) -> Void)?
            func answer(_ index: Int, _ outcome: BroadcastPartOutcome) throws {
                try XCTUnwrap(answers.indices.contains(index) ? answers[index] : nil)(outcome, requests[index])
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
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Int64?) -> Void) -> BroadcastCancellable {
                requests.append(request.timestampMs)
                answers.append(completion)
                return self
            }
            func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
                starts.append(segmentTimestampMs + Int64(offsetMs))
            }
            func seek(to positionMs: Int64) { starts.append(positionMs) }
            func read(_ part: Int64, id: UInt64) { readPart?(id) }
            func show(_ films: [BroadcastFilm]) {
                let films = films.map { Int64($0.start * 1000) }
                discarded += shown.filter { !films.contains($0) }
                shown = films
            }
            func requestRejoin() {}
        }
        let ready = BroadcastPartOutcome.data(bytes: 10, responseTimestamp: 100, info: .init())
        for format in [BroadcastFormat.listener, .unified] {
            let live = Live(), first: Int64 = format == .listener ? 97_000 : 98_000
            let player = BroadcastPlaybackController(format: format, environment: live)
            player.setNetworkClass("handoff \(format)")
            live.readPart = { [weak player] in player?.read($0, isFilm: true, sound: 1) }
            defer { player.stop() }
            format == .listener ? player.setMode(.broadcast, keepBroadcastIfWasEnabled: false) : player.joined()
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
            if format == .listener {
                player.setMode(.none, keepBroadcastIfWasEnabled: false)
                player.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
            } else {
                player.joined()
            }
            XCTAssertEqual(live.requests.suffix(2), [first + 40_000, first + 41_000])
            if format == .unified {
                for index in 5 ... 7 { try live.answer(index, ready) }
                XCTAssertEqual(live.starts, [first + 40_250])
                let timers = live.timers
                player.updatePlayback(position: Double(first + 41_250) / 1000, isPlaying: false)
                XCTAssertEqual(live.timers, timers)
                player.updatePlayback(position: Double(first + 41_250) / 1000, isPlaying: true)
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
            weak var part: NSObject?
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
                log.append("wait")
                callbacks.append(action)
                return Task { [unowned self] in log.append("cancel wait") }
            }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
                completion(.edge(reportedMs: 96_500))
                return Task { [unowned self] in log.append("cancel edge") }
            }
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, NSObject?) -> Void) -> BroadcastCancellable {
                let part = NSObject()
                self.part = part
                log.append("ask")
                callbacks.append(completion)
                completion(.notReady, part)
                log.append("asked")
                return Task { [unowned self] in log.append("cancel load") }
            }
            func requestRejoin() {}
        }
        let live = Live()
        var player: BroadcastPlaybackController<Live>? = BroadcastPlaybackController(format: .unified, environment: live)
        weak var gone = player
        player?.joined()
        XCTAssertEqual(live.log, ["ask", "asked", "wait", "ask", "asked", "wait"])
        XCTAssertNil(live.part)
        live.log = []
        player?.stop()
        XCTAssertEqual(live.log, ["cancel wait", "cancel wait"])
        player = nil
        XCTAssertEqual(live.callbacks.count, 4)
        XCTAssertNil(gone)
    }

    func testANewPlayStartsAfreshAndTheStoppedOneIsForgotten() throws {
        final class Listener: BroadcastPlaybackEnvironment {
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
        var session: BroadcastPlaybackController<Listener>? = BroadcastPlaybackController(format: .listener, environment: listener)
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
        part = NSObject()
        weak var given = part
        listener.loads[0].answer(ready, part)
        part = nil
        XCTAssertNil(given)
        XCTAssertEqual(listener.log, ["start", "stop", "start", "audio 127000", "play 127000"])
        XCTAssertEqual(listener.loads.count, 3)

        part = NSObject()
        weak var again = part
        listener.loads[1].answer(.resyncNeeded(responseTimestamp: 200), nil)
        listener.loads[1].answer(ready, part)
        part = nil
        XCTAssertNotNil(again)
        session?.stop()
        XCTAssertNil(again)
        session = nil
        XCTAssertNil(gone)
        listener.loads[1].answer(ready, NSObject())
        XCTAssertEqual(listener.log.last, "stop")
        listener.loads = []
        XCTAssertEqual(Listener.Task.alive, 0)
    }

    func testUnwatchReleasesVideoThatFinishedBeforeTheRestOfItsSegment() throws {
        final class Listener: BroadcastPlaybackEnvironment, BroadcastCancellable {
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
        let listener = Listener(), session = BroadcastPlaybackController(format: .listener, environment: listener)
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

    func testAVideoAskedTwiceStillCancelsItsTimer() throws {
        final class Listener: BroadcastPlaybackEnvironment {
            final class Task: BroadcastCancellable {
                var isCancelled = false
                func cancel() { isCancelled = true }
            }

            let now = 100.0
            var loads: [(request: BroadcastPartRequest, answer: (BroadcastPartOutcome, NSObject?) -> Void)] = []
            var timers: [Task] = []
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable { timers.append(Task()); return timers[timers.count - 1] }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable { completion(.edge(reportedMs: 100_000)); return Task() }
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, NSObject?) -> Void) -> BroadcastCancellable { loads.append((request, completion)); return Task() }
            func requestRejoin() {}
        }
        let listener = Listener(), session = BroadcastPlaybackController(format: .listener, environment: listener)
        session.setRequestedVideoChannels(Array(repeating: .init(endpointId: "one", minQuality: .full, maxQuality: .full), count: 2))
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        let ready = BroadcastPartOutcome.data(bytes: 10, responseTimestamp: 100, info: .init(videoChannels: ["one": 1]))
        listener.loads.removeFirst().answer(ready, NSObject())
        let videos = listener.loads.filter { $0.request.kind != .audio }
        XCTAssertEqual(videos.count, 2)
        videos.first?.answer(.notReady, nil)
        videos.last?.answer(ready, NSObject())
        session.stop()
        XCTAssertEqual(listener.timers.filter { !$0.isCancelled }.count, 0)
    }

    func testEveryOrderReachesTheSystem() throws {
        final class Live: BroadcastPlaybackEnvironment {
            final class Task: BroadcastCancellable {
                var isCancelled = false
                func cancel() { isCancelled = true }
            }

            let now = 100.0
            var player: BroadcastPlaybackController<Live>?
            var log: [String] = []
            var loads: [(request: BroadcastPartRequest, answer: (BroadcastPartOutcome, String?) -> Void)] = []
            var timers: [(task: Task, fire: () -> Void)] = []
            weak var asked: Task?
            func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
                let task = Task()
                timers.append((task, action))
                return task
            }
            func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
                completion(.edge(reportedMs: 98_000))
                return Task()
            }
            func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, String?) -> Void) -> BroadcastCancellable {
                let task = Task()
                loads.append((request, completion))
                asked = task
                return task
            }
            func requestRejoin() { log.append("rejoin") }
            func setPlaying(_ isPlaying: Bool) { log.append(isPlaying ? "start" : "stop") }
            func setState(isConnected: Bool, isTransitioningFromBroadcastToRtc: Bool) { log.append("state \(isConnected) \(isTransitioningFromBroadcastToRtc)") }
            func addAudio(_ part: String, at timestampMs: Int64) { log.append("sound \(timestampMs)") }
            func addVideo(_ part: String, of endpointId: String, at timestampMs: Int64) { log.append("\(part) of \(endpointId)") }
            func read(_ part: String, id: UInt64) { player?.read(id, isFilm: true, sound: 1.25) }
            func show(_ films: [BroadcastFilm]) { log.append("show \(films.map { [$0.start, $0.end, $0.sound] })") }
            func free(_ film: UInt64) { log.append("free \(film)") }
        }
        var live: Live? = Live()
        func answer(_ outcome: BroadcastPartOutcome) { live?.loads.removeFirst().answer(outcome, "part") }
        let sound = BroadcastPartOutcome.data(bytes: 10, responseTimestamp: 100, info: .init(videoChannels: ["one": 8, "two": 7], audioDurationMs: 1000))
        let second = ["sound 95000", "sound 96000", "sound 97000", "part of one", "part of two"]
        live?.player = BroadcastPlaybackController(format: .listener, environment: live!)
        live?.player?.setRequestedVideoChannels(["two", "one"].map { .init(endpointId: $0, minQuality: .full, maxQuality: .full) })
        live?.player?.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        live?.timers[0].fire()
        XCTAssertEqual(live?.log, ["start", "state false false", "state true false"])
        live?.log = []
        answer(sound)
        answer(sound)
        XCTAssertEqual(live?.timers.filter(\.task.isCancelled).count, 1)
        let set = live?.timers.count
        live?.timers.first { $0.task.isCancelled }?.fire()
        XCTAssertEqual(live?.timers.count, set)
        for _ in 0 ..< 3 { answer(sound) }
        XCTAssertEqual(live?.log, second)
        XCTAssertNil(live?.asked)
        live?.log = []
        live?.player?.setMode(.rtc, keepBroadcastIfWasEnabled: true)
        live?.player?.setRtcConnected(true)
        XCTAssertEqual(live?.log, ["state true true", "stop", "state true false"])
        live?.player?.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        for _ in 0 ..< 5 { answer(sound) }
        XCTAssertEqual(live?.log.suffix(7), ["start", "state false false"] + second)
        live?.player?.setMode(.none, keepBroadcastIfWasEnabled: false)
        live?.player?.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        answer(sound)
        answer(sound)
        live?.loads.swapAt(0, 1)
        answer(sound)
        answer(.data(bytes: 10, responseTimestamp: 100, info: .init(audioDurationMs: 1000)))
        XCTAssertEqual(live?.log.suffix(3), ["sound 95000", "sound 96000", "sound 97000"])

        weak var gone = live
        live = Live()
        XCTAssertNil(gone)
        live?.player = BroadcastPlaybackController(format: .unified, environment: live!)
        live?.player?.joined()
        answer(sound)
        answer(sound)
        XCTAssertEqual(live?.log, ["show [[96.0, 97.0, 96.0]]", "show [[96.0, 97.0, 96.0], [97.0, 98.0, 97.25]]"])
        answer(.rejoinNeeded)
        XCTAssertEqual(live?.log.last, "rejoin")
        live?.player?.updatePlayback(position: 98.001, isPlaying: false)
        XCTAssertEqual(live?.log.suffix(2), ["show [[97.0, 98.0, 97.25]]", "free 1"])
    }
}
