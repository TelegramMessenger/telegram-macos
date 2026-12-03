import XCTest
import CoreMedia
@testable import MediaDecodeXPC

final class MediaDecodePrefetchTests: XCTestCase {
    func testTemporarySurfaceBackpressureRetriesWithoutDroppingPlayback() {
        let ready = expectation(description: "capacity returned")
        var attempts = 0
        let buffer = MediaDecodePrefetch<Int>(capacity: 1, read: { completion in
            attempts += 1
            if attempts < 4 { completion(.failure(.busy)) }
            else { completion(.success(7)); ready.fulfill() }
        }, seek: { _, done in done(true) })
        buffer.start()
        if case .waiting = buffer.take() {} else { XCTFail("backpressure became terminal") }
        wait(for: [ready], timeout: 1)
        buffer.close()
        XCTAssertEqual(attempts, 4)
    }

    func testCloseCancelsSurfaceBackpressureRetry() {
        var attempts = 0
        let buffer = MediaDecodePrefetch<Int>(capacity: 1, read: { completion in
            attempts += 1
            completion(.failure(.busy))
        }, seek: { _, done in done(true) })
        buffer.start()
        buffer.close()
        let settled = expectation(description: "retry drained")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { settled.fulfill() }
        wait(for: [settled], timeout: 1)
        XCTAssertEqual(attempts, 1)
    }

    func testWaitingDoesNotBecomeEndOfStream() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        let buffer = MediaDecodePrefetch<Int>(capacity: 2, read: { pending = $0 }, seek: { _, done in done(true) })
        buffer.start()
        if case .waiting = buffer.take() {} else { XCTFail("empty pending read must wait") }
        pending?(.success(7))
        if case let .value(value) = buffer.take() { XCTAssertEqual(value, 7) } else { XCTFail("missing decoded output") }
    }

    func testPrefetchStopsAtCapacityAndResumesWhenConsumed() {
        var reads = 0
        let buffer = MediaDecodePrefetch<Int>(capacity: 3, read: { callback in reads += 1; callback(.success(reads)) }, seek: { _, done in done(true) })
        buffer.start()
        XCTAssertEqual(reads, 3)
        if case let .value(value) = buffer.take() { XCTAssertEqual(value, 1) } else { XCTFail("missing frame") }
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(buffer.count, 3)
    }

    func testEndOfStreamWaitsForQueuedFrames() {
        var values: [Int?] = [1, 2, nil]
        let buffer = MediaDecodePrefetch<Int>(capacity: 4, read: { $0(.success(values.removeFirst())) }, seek: { _, done in done(true) })
        buffer.start()
        for expected in [1, 2] {
            if case let .value(value) = buffer.take() { XCTAssertEqual(value, expected) } else { XCTFail("lost buffered frame") }
        }
        if case .end = buffer.take() {} else { XCTFail("missing end") }
    }

    func testSeekDiscardsLateReadAndWaitsUntilItCompletes() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        var seeks = 0
        let buffer = MediaDecodePrefetch<Int>(capacity: 2, read: { pending = $0 }, seek: { _, done in seeks += 1; done(true) })
        buffer.start()
        buffer.seek(to: .zero)
        XCTAssertEqual(seeks, 0)
        pending?(.success(99))
        XCTAssertEqual(seeks, 1)
        if case .waiting = buffer.take() {} else { XCTFail("late frame crossed seek") }
        pending?(.success(3))
        if case let .value(value) = buffer.take() { XCTAssertEqual(value, 3) } else { XCTFail("missing new generation") }
    }

    func testCloseDiscardsLateReadAndDoesNotRestart() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        var reads = 0
        let buffer = MediaDecodePrefetch<Int>(capacity: 2, read: { reads += 1; pending = $0 }, seek: { _, done in done(true) })
        buffer.start()
        buffer.close()
        pending?(.success(99))
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(buffer.count, 0)
        if case .failed(.closed) = buffer.take() {} else { XCTFail("closed buffer revived") }
    }
}
