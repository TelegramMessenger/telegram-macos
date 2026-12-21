import XCTest
import SwiftSignalKit
@testable import PeerInfoUI

final class PeerInfoInlineProgressTests: XCTestCase {
    func testLinkWorkIsBoundToThePageAndReleasesWaitersOnCancellation() throws {
        var starts: [Bool] = []
        let work = PeerInfoWork(started: { _, link in starts.append(link) }, declined: {})
        var track: ((Signal<Never, NoError>) -> Signal<Never, NoError>)?
        PeerInfoWork.during(work) { track = peerInfoActionWait(link: true) }
        var disposed = 0
        var finished = false
        let request = Signal<Never, NoError> { _ in ActionDisposable { disposed += 1 } }
        let subscription = try XCTUnwrap(track)(request).start(completed: { finished = true })
        let released = expectation(description: "Cancelled work released its waiter")
        work.wait {
            XCTAssertEqual(disposed, 1)
            released.fulfill()
        }
        XCTAssertEqual(starts, [true])
        work.cancel()
        subscription.dispose()
        XCTAssertEqual(disposed, 1)
        wait(for: [released], timeout: 1)
        XCTAssertFalse(finished)
    }

    func testFastWriteReleasesTheRowImmediately() {
        var starts: [Bool] = []
        let work = PeerInfoWork(started: { _, link in starts.append(link) }, declined: {})
        var finished = false
        PeerInfoWork.during(work) {
            let track: ((Signal<Never, NoError>) -> Signal<Never, NoError>)? = peerInfoActionWait()
            _ = track?(.complete()).start(completed: { finished = true })
        }
        var released = false
        work.wait { released = true }
        XCTAssertTrue(finished)
        XCTAssertEqual(starts, [false])
        XCTAssertTrue(released)
        XCTAssertNil(PeerInfoWork.current)
    }
}
