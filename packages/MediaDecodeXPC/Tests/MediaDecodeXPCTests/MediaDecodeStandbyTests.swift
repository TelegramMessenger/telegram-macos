import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeStandbyTests: XCTestCase {
    private let queue = DispatchQueue(label: "test.mediadecode.standby")
    private var replies: [(Bool) -> Void] = []
    private var invalidated: [Int] = []
    private var transferred: [Int] = []
    private var active: () -> Int? = { 1 }

    private func makeStandby() -> MediaDecodeStandby<Int, Int> {
        MediaDecodeStandby(queue: queue, makeConnection: { 2 }, start: { _, reply in
            self.replies.append(reply)
            return self.replies.count
        }, detach: { connection, invalidate in
            if invalidate { self.invalidated.append(connection) } else { self.transferred.append(connection) }
        })
    }

    func testOnePingFor64WaitersAndOneTransferPerBoard() throws {
        let standby = makeStandby()
        var accepted: [Int] = [], denied: [Int] = []
        queue.sync {
            for index in 0 ... 64 {
                standby.prepare(timeout: 5) { if $0 { accepted.append(index) } else { denied.append(index) } }
            }
            XCTAssertEqual(denied, [64])
            XCTAssertNil(standby.take(replacing: &active))
        }
        let first = try XCTUnwrap(replies.first)
        first(true)
        first(true)
        queue.sync {
            XCTAssertEqual(accepted, Array(0 ..< 64))
            standby.prepare(timeout: 5) { XCTAssertTrue($0) }
            XCTAssertEqual(replies.count, 1)
            XCTAssertEqual(standby.take(replacing: &active)?.1, 1)
            XCTAssertNil(standby.take(replacing: &active))
            XCTAssertEqual(active(), 2)
            standby.prepare(timeout: 5)
        }
        first(false)
        replies.last?(true)
        queue.sync {
            XCTAssertEqual(standby.take(replacing: &active)?.1, 2)
            XCTAssertEqual(active(), 1)
            XCTAssertEqual(transferred, [2, 1])
            XCTAssertTrue(invalidated.isEmpty)
        }
    }

    func testDeniedAndInterruptedAttemptsCannotCompleteTheirReplacement() {
        let standby = makeStandby()
        var results: [Bool] = []
        func prepare() { queue.sync { standby.prepare(timeout: 5) { results.append($0) } } }
        prepare()
        replies.first?(false)
        prepare()
        replies.first?(true)
        queue.sync {
            XCTAssertEqual(results, [false])
            XCTAssertNil(standby.take(replacing: &active))
        }
        replies.last?(true)
        replies.last?(false)
        replies.last?(true)
        queue.sync {
            XCTAssertEqual(results, [false, true])
            XCTAssertFalse(standby.isReady)
            XCTAssertEqual(invalidated, [2, 2])
            XCTAssertEqual(active(), 1)
        }
    }

    func testTimeoutAndOwnerReleaseCompletePendingWaitersOnce() {
        var standby = Optional(makeStandby())
        let expired = expectation(description: "timeout")
        var results: [Bool] = []
        queue.sync { standby?.prepare(timeout: 0) { results.append($0); expired.fulfill() } }
        wait(for: [expired], timeout: 2)
        queue.sync {
            XCTAssertEqual(standby?.timeoutWakeups, 1)
            standby?.prepare(timeout: 5) { results.append($0) }
        }
        replies.first?(true)
        queue.sync { standby = nil }
        replies.last?(true)
        queue.sync {
            XCTAssertEqual(results, [false, false])
            XCTAssertEqual(invalidated, [2, 2])
        }
    }
}
