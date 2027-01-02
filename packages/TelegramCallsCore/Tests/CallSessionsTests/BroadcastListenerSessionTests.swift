import BroadcastPlayback
import CallEngine
import Foundation
import SwiftSignalKit
import XCTest
@testable import CallSessions

private final class QuitAfterTests: NSObject, XCTestObservation {
    func testBundleDidFinish(_: Bundle) { CallInstance.prepareToQuit() }
}

final class BroadcastListenerSessionTests: XCTestCase {
    override class func setUp() { XCTestObservationCenter.shared.addTestObserver(QuitAfterTests()) }

    private final class Token: BroadcastCancellable {
        var isCancelled = false
        func cancel() { isCancelled = true }
    }

    private final class Platform: BroadcastPlaybackEnvironment {
        var now = 100.0
        var log: [String] = []
        var states: [Bool] = []
        var asksForRejoin = false
        private var timers: [(time: Double, token: Token, action: () -> Void)] = []

        func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
            let token = Token()
            timers.append((now + delay, token, action))
            return token
        }

        func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
            completion(.edge(reportedMs: Int64(now * 1000)))
            return Token()
        }

        func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Data?) -> Void) -> BroadcastCancellable {
            let isReady = request.timestampMs + 1000 <= Int64(now * 1000)
            return schedule(after: 0.05) { [self] in
                if asksForRejoin { return completion(.rejoinNeeded, nil) }
                isReady ? completion(.data(bytes: 9, responseTimestamp: now, info: .init(videoChannels: ["one": 1], audioDurationMs: 1000)), Data("\(request.timestampMs)".utf8)) : completion(.notReady, nil)
            }
        }

        func setPlaying(_ isPlaying: Bool) { log.append(isPlaying ? "start" : "stop") }
        func setState(isConnected: Bool, isTransitioningFromBroadcastToRtc _: Bool) { states.append(isConnected) }
        func addAudio(_ data: Data, at timestampMs: Int64) { log.append("audio \(timestampMs) \(String(decoding: data, as: UTF8.self) == "\(timestampMs)")") }
        func addVideo(_ data: Data, of endpointId: String, at timestampMs: Int64) { log.append("video \(endpointId) \(timestampMs)") }
        func play(segmentTimestampMs: Int64, at _: Double, offsetMs _: Int) { log.append("play \(segmentTimestampMs)") }
        func requestRejoin() { log.append("rejoin") }

        func run(_ seconds: Double) {
            let end = now + seconds
            while let next = timers.indices.filter({ timers[$0].time <= end }).min(by: { timers[$0].time < timers[$1].time }) {
                let timer = timers.remove(at: next)
                now = max(now, timer.time)
                if !timer.token.isCancelled { timer.action() }
            }
            now = end
        }
    }

    func testAReconnectOffersANewJoin() {
        var configuration = GroupCallInstance.Configuration()
        configuration.audio = .external(isProcessed: true)
        let media = GroupCallMedia(configuration, camera: nil, identify: { _, answer in answer([:]) }, rejoin: {})
        let offered = [expectation(description: "first"), expectation(description: "second")]
        var payloads: [String] = []
        let disposable = (media.joinPayload |> deliverOnMainQueue).start(next: { payload, _ in
            payloads.append(payload)
            offered[min(payloads.count, 2) - 1].fulfill()
            if payloads.count == 1 { media.setMode(.none) }
        })
        wait(for: offered, timeout: 10)
        XCTAssertNotEqual(payloads[0], payloads[1])
        disposable.dispose()
        media.stop()
    }

    func testAReconnectNeverOffersTheOldJoinOrState() {
        var configuration = GroupCallInstance.Configuration()
        configuration.audio = .external(isProcessed: true)
        let media = GroupCallMedia(configuration, camera: nil, identify: { _, answer in answer([:]) }, rejoin: nil)
        let first = expectation(description: "first"), second = expectation(description: "second")
        var old = ""
        _ = (media.joinPayload |> take(1) |> deliverOnMainQueue).start(next: { payload, _ in
            old = payload
            first.fulfill()
        })
        wait(for: [first], timeout: 10)
        media.queue.async { Thread.sleep(forTimeInterval: 0.3) }
        media.setMode(.none)
        _ = (media.joinPayload |> take(1) |> deliverOnMainQueue).start(next: { payload, _ in
            XCTAssertNotEqual(payload, old)
            second.fulfill()
        })
        wait(for: [second], timeout: 10)
        media.stop()
    }

    func testABroadcastPlaysOnThroughARejoinAndStopsOnce() {
        let platform = Platform()
        let session = BroadcastPlaybackController(format: .listener, environment: platform)
        session.setRequestedVideoChannels([.init(endpointId: "one", minQuality: .thumbnail, maxQuality: .thumbnail)])
        platform.run(1)
        XCTAssertEqual(platform.log, [])
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.run(4)
        session.setRequestedVideoChannels([.init(endpointId: "one", minQuality: .full, maxQuality: .full)])
        platform.run(4)
        XCTAssertEqual(platform.log.first, "start")
        XCTAssertEqual(platform.states.last, true)
        let audio = platform.log.filter { $0.hasPrefix("audio") }
        XCTAssertGreaterThan(audio.count, 4)
        XCTAssertEqual(Set(audio).count, audio.count)
        XCTAssertTrue(audio.allSatisfy { $0.hasSuffix("true") })
        let video = platform.log.filter { $0.hasPrefix("video one") }
        XCTAssertGreaterThan(Set(video).count, 2)
        XCTAssertGreaterThan(video.count, Set(video).count)
        XCTAssertGreaterThan(platform.log.filter { $0.hasPrefix("play") }.count, 3)

        platform.asksForRejoin = true
        platform.run(3)
        XCTAssertTrue(platform.log.contains("rejoin"))
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        platform.asksForRejoin = false
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.run(3)
        XCTAssertFalse(platform.log.contains("stop"))

        session.stop()
        let count = platform.log.count
        session.stop()
        session.setRtcConnected(true)
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.run(5)
        XCTAssertEqual(platform.log.last, "stop")
        XCTAssertEqual(platform.log.count, count)
    }
}
