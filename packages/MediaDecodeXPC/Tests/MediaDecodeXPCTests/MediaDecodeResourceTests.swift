import XCTest
import Darwin
@testable import MediaDecodeServer

final class MediaDecodeResourceTests: XCTestCase {
    func testSixteenPlaybackLanesKeepDisplayPriority() {
        let complete = expectation(description: "display lanes")
        complete.expectedFulfillmentCount = 16
        let lanes = (0..<16).map { _ in MediaDecodeExecutionLane() }
        for lane in lanes {
            lane.perform({ XCTFail("rejected") }) {
                XCTAssertEqual(qos_class_self(), QOS_CLASS_USER_INTERACTIVE)
                complete.fulfill()
            }
        }
        wait(for: [complete], timeout: 2)
    }

    func testBlockedStreamDoesNotBlockAnotherStreamOrThumbnail() {
        let first = MediaDecodeExecutionLane()
        let second = MediaDecodeExecutionLane()
        let thumbnail = MediaDecodeExecutionLane()
        let blocked = expectation(description: "blocked stream")
        let read = expectation(description: "healthy read")
        let preview = expectation(description: "thumbnail")
        let drained = expectation(description: "drained")
        let gate = DispatchSemaphore(value: 0)
        first.perform({ XCTFail("rejected") }) { blocked.fulfill(); gate.wait() }
        wait(for: [blocked], timeout: 2)
        second.perform({ XCTFail("rejected") }) { read.fulfill() }
        thumbnail.perform({ XCTFail("rejected") }) { preview.fulfill() }
        wait(for: [read, preview], timeout: 0.5)
        first.cleanup { drained.fulfill() }
        gate.signal()
        wait(for: [drained], timeout: 2)
    }

    func testConcurrentStreamsRespectTheGlobalDecoderLimit() {
        let budget = MediaDecodeStreamBudget(maximum: 3)
        let lock = NSLock()
        var admitted = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            if budget.reserve() {
                lock.lock(); admitted += 1; lock.unlock()
            }
        }
        XCTAssertEqual(admitted, 3)
        XCTAssertFalse(budget.reserve())
        budget.release()
        XCTAssertTrue(budget.reserve())
    }

    func testConcurrentSurfaceReservationsStayWithinTheGlobalBudget() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 10)
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            _ = budget.reserve(owner: UUID(), surface: UInt32(index + 1), bytes: 10)
        }
        XCTAssertEqual(budget.reservedBytes, 100)
    }

    func testCleanupRunsAfterWorkAdmissionIsFull() {
        let queue = DispatchQueue(label: "MediaDecodeResourceTests.saturated")
        let admission = MediaDecodeWorkAdmission(queue: queue, maximumPending: 1)
        let entered = expectation(description: "worker entered")
        let cleaned = expectation(description: "cleanup ran")
        let closed = expectation(description: "close ran")
        let resumed = expectation(description: "admission released")
        let gate = DispatchSemaphore(value: 0)
        admission.perform({ XCTFail("first work rejected") }) {
            entered.fulfill()
            gate.wait()
        }
        wait(for: [entered], timeout: 2)
        var rejected = false
        admission.perform({ rejected = true }) { XCTFail("extra work admitted") }
        XCTAssertTrue(rejected)
        admission.cleanup(key: .frame(1, 1)) { cleaned.fulfill() }
        admission.cleanup { closed.fulfill() }
        gate.signal()
        wait(for: [cleaned, closed], timeout: 2)
        admission.perform({ XCTFail("completed work still admitted") }) { resumed.fulfill() }
        wait(for: [resumed], timeout: 2)
    }

    func testDuplicateFrameCleanupIsCoalescedWhileWorkerIsBlocked() {
        let queue = DispatchQueue(label: "MediaDecodeResourceTests.coalescing")
        let admission = MediaDecodeWorkAdmission(queue: queue, maximumPending: 1)
        let entered = expectation(description: "worker entered")
        let cleaned = expectation(description: "one cleanup")
        let drained = expectation(description: "drained")
        let gate = DispatchSemaphore(value: 0)
        admission.perform({ XCTFail("first work rejected") }) { entered.fulfill(); gate.wait() }
        wait(for: [entered], timeout: 2)
        admission.cleanup(key: .frame(8, 9)) { cleaned.fulfill() }
        for _ in 0 ..< 1000 {
            admission.cleanup(key: .frame(8, 9)) { XCTFail("duplicate cleanup ran") }
        }
        admission.cleanup { drained.fulfill() }
        gate.signal()
        wait(for: [cleaned, drained], timeout: 2)
        let again = expectation(description: "key released")
        admission.cleanup(key: .frame(8, 9)) { again.fulfill() }
        wait(for: [again], timeout: 2)
    }

    func testRecycledSurfaceIsAdmittedAtFullPoolBudget() {
        let owner = UUID()
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100, maximumSurfacesPerOwner: 8)
        XCTAssertTrue(budget.reserve(owner: owner, surface: 4, bytes: 100))
        XCTAssertEqual(budget.reservedBytes, 100)
        for _ in 0 ..< 20 { XCTAssertTrue(budget.reserve(owner: owner, surface: 4, bytes: 100)) }
        XCTAssertEqual(budget.reservedBytes, 100)
        XCTAssertFalse(budget.reserve(owner: owner, surface: 5, bytes: 1))
        budget.release(owner: owner)
        XCTAssertEqual(budget.reservedBytes, 0)
        XCTAssertTrue(budget.reserve(owner: UUID(), surface: 5, bytes: 100))
    }

    func testReleasedFramesDoNotAccumulateHistoricalSurfaceCharges() {
        let owner = UUID()
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 1000, maximumSurfaceBytes: 1000, maximumSurfacesPerOwner: 8)
        for surface in UInt32(1) ... 100 {
            XCTAssertTrue(budget.reserve(owner: owner, surface: surface, bytes: Int(surface)))
            budget.release(owner: owner, surface: surface)
            XCTAssertEqual(budget.reservedBytes, 0)
        }
    }

    func testSharedSurfaceRemainsChargedUntilEveryLeaseReturns() {
        let owner = UUID()
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        XCTAssertTrue(budget.reserve(owner: owner, surface: 1, bytes: 100))
        XCTAssertTrue(budget.reserve(owner: owner, surface: 1, bytes: 100))
        budget.release(owner: owner, surface: 1)
        XCTAssertEqual(budget.reservedBytes, 100)
        budget.release(owner: owner, surface: 1)
        XCTAssertEqual(budget.reservedBytes, 0)
        budget.release(owner: owner, surface: 1)
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testAudioFormatChangesCannotReuseTheOpenedRingFormat() {
        XCTAssertTrue(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 44100, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 2, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 0, channels: 1, expectedRate: 0, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 3, expectedRate: 48000, expectedChannels: 3))
    }

    func testReservationsAreOwnedAndRejectInvalidSizesOrIdentityChanges() {
        let first = UUID()
        let second = UUID()
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 50, maximumSurfacesPerOwner: 2)
        for size in [0, -1, 51, Int.max] { XCTAssertFalse(budget.reserve(owner: first, surface: 1, bytes: size)) }
        XCTAssertFalse(budget.reserve(owner: first, surface: 0, bytes: 10))
        XCTAssertTrue(budget.reserve(owner: first, surface: 1, bytes: 20))
        XCTAssertFalse(budget.reserve(owner: first, surface: 1, bytes: 21))
        XCTAssertTrue(budget.reserve(owner: first, surface: 2, bytes: 20))
        XCTAssertFalse(budget.reserve(owner: first, surface: 3, bytes: 1))
        XCTAssertTrue(budget.reserve(owner: second, surface: 1, bytes: 50))
        XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first)
        XCTAssertEqual(budget.reservedBytes, 50)
        budget.release(owner: first)
        XCTAssertEqual(budget.reservedBytes, 50)
        budget.release(owner: second)
        XCTAssertEqual(budget.reservedBytes, 0)
    }
}
