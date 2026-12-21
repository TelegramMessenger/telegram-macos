import Foundation
import LoomCore
import XCTest
import LoomTelegramAPI

final class LoomResourcePlaybackTests: XCTestCase {
    func testTimingLateSubscribersAndIdempotentRelease() {
        var emit: ((LoomResourcePlayback.Event) -> Void)?
        var started = 0, stopped = 0
        var allowed = false
        let playback = LoomResourcePlayback(allowed: { allowed }, start: { _, notify in
            started += 1
            emit = notify
            notify(.ready(75))
            return { stopped += 1 }
        }, dissolve: { _, _, _ in })
        var updates: [Value] = []
        let cancel = playback.observePlayback { updates.append($0) }
        let resource: LoomResourcePlayback.Resource = { _ in {} }
        playback.play(resource: resource)
        XCTAssertEqual(started, 0)
        allowed = true
        playback.play(resource: resource)
        playback.play(resource: resource)
        XCTAssertEqual(started, 1)
        XCTAssertEqual(updates.last, ["phase": "ready", "current": .double(0), "duration": .double(75), "time": .null])
        emit?(.playing(13, 75))
        XCTAssertEqual(updates.last, ["phase": "playing", "current": .double(13), "duration": .double(75), "time": .null])
        emit?(.paused(21, 75, Date(timeIntervalSince1970: 34)))
        XCTAssertEqual(updates.last, ["phase": "paused", "current": .double(21), "duration": .double(75), "time": .double(34)])
        var late: [Value] = []
        let unsubscribe = playback.observePlayback { late.append($0) }
        unsubscribe()
        XCTAssertEqual(late, [updates.last!])
        emit?(.finished)
        playback.stop()
        playback.releasePlayback()
        playback.play(resource: resource)
        emit?(.playing(22, 75))
        cancel()
        XCTAssertEqual(started, 1)
        XCTAssertEqual(stopped, 1)
        XCTAssertEqual(updates.last, ["phase": "finished"])
        XCTAssertEqual(updates.count, 5)
        XCTAssertEqual(late.count, 1)
    }

    func testReleaseDuringSynchronousStartCancelsReturnedSubscription() {
        var stopped = 0
        let playback = LoomResourcePlayback(allowed: { true }, start: { _, notify in
            notify(.finished)
            return { stopped += 1 }
        }, dissolve: { _, _, _ in })
        let cancel = playback.observePlayback { [weak playback] value in
            if value != .null { playback?.releasePlayback() }
        }
        playback.play { _ in {} }
        cancel()
        XCTAssertEqual(stopped, 1)
    }
}
