import XCTest
import CoreMedia
@testable import MediaDecodeXPC

final class MediaDecodeBufferedReaderTests: XCTestCase {
    func testFirstReadWaitsThroughSurfacePressureAndReturnsRetainedFrame() {
        let delivered = expectation(description: "retained first frame")
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 1, read: { reply in
            DispatchQueue.main.async {
                reply(.success(42))
            }
        }, seek: { _, reply in reply(true) })
        var attempts = 0
        let pressured = MediaDecodeBufferedReader<Int>(capacity: 1, read: { reply in
            attempts += 1
            if attempts <= 3 { reply(.failure(.busy)) }
            else { buffer.read(reply) }
        }, seek: { _, reply in reply(true) })
        pressured.read { result in
            XCTAssertEqual(try? result.get(), 42)
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 1)
        XCTAssertGreaterThanOrEqual(attempts, 4)
        pressured.close()
        buffer.close()
    }

    func testClosingFirstReadUnderPressureCancelsRetryAndCompletesOnce() {
        let delivered = expectation(description: "cancelled first frame")
        var reads = 0
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 1, read: { reply in
            reads += 1
            reply(.failure(.busy))
        }, seek: { _, reply in reply(true) })
        buffer.read { result in
            guard case .failure(.closed) = result else { return XCTFail("unexpected first frame") }
            delivered.fulfill()
        }
        buffer.close()
        let settled = expectation(description: "retry settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            XCTAssertEqual(reads, 1)
            settled.fulfill()
        }
        wait(for: [delivered, settled], timeout: 1)
    }

    func testReadAheadIsBoundedAndCachedFramesNeedNoReplyQueue() {
        var reads: [(Result<Int?, MediaDecodeError>) -> Void] = []
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 4, read: { reads.append($0) }, seek: { _, reply in reply(true) })
        buffer.start()
        for value in 0 ..< 4 {
            XCTAssertEqual(reads.count, 1)
            reads.removeFirst()(.success(value))
        }
        XCTAssertTrue(reads.isEmpty)
        for value in 0 ..< 4 {
            XCTAssertEqual(try? buffer.takeCached()?.get(), value)
        }
        XCTAssertEqual(reads.count, 1)
        buffer.close()
    }

    func testWaitingReadReturnsImmediatelyAndDeliversOnce() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 1, read: { pending = $0 }, seek: { _, reply in reply(true) })
        var received: [Int] = []
        buffer.read { received.append((try? $0.get()) ?? -1) }
        XCTAssertTrue(received.isEmpty)
        pending?(.success(7))
        XCTAssertEqual(received, [7])
        buffer.close()
    }

    func testSeekWaitsForOutstandingReadAndDiscardsItsReply() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        var sought: CMTime?
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 1, read: { pending = $0 }, seek: { time, reply in sought = time; reply(true) })
        buffer.start()
        var completed = false
        let time = CMTime(value: 3, timescale: 2)
        buffer.seek(to: time) { completed = $0 }
        XCTAssertNil(sought)
        pending?(.success(1))
        XCTAssertEqual(sought, time)
        XCTAssertTrue(completed)
        XCTAssertNil(buffer.takeCached())
        pending?(.success(2))
        XCTAssertEqual(try? buffer.takeCached()?.get(), 2)
        buffer.close()
    }

    func testTerminalFaultDiscardsReadyFramesAndLateReplies() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 2, read: { pending = $0 }, seek: { _, reply in reply(true) })
        buffer.start()
        pending?(.success(1))
        buffer.fail(.poisoned)
        pending?(.success(2))
        guard case .failure(.poisoned)? = buffer.takeCached() else { return XCTFail("poisoned frames survived") }
        var error: MediaDecodeError?
        buffer.read { if case let .failure(value) = $0 { error = value } }
        XCTAssertEqual(error, .poisoned)
    }

    func testEOFDrainsInOrderAndSeekRestarts() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        let buffer = MediaDecodeBufferedReader<Int>(capacity: 2, read: { pending = $0 }, seek: { _, reply in reply(true) })
        buffer.start()
        pending?(.success(1))
        pending?(.success(nil))
        XCTAssertEqual(try? buffer.takeCached()?.get(), 1)
        guard case .success(nil)? = buffer.takeCached() else { return XCTFail("EOF missing") }
        buffer.seek(to: .zero) { XCTAssertTrue($0) }
        pending?(.success(2))
        XCTAssertEqual(try? buffer.takeCached()?.get(), 2)
        buffer.close()
    }

    func testCloseCompletesWaiterAndReleasesOwner() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        var buffer: MediaDecodeBufferedReader<Int>? = MediaDecodeBufferedReader(capacity: 2, read: { pending = $0 }, seek: { _, reply in reply(true) })
        weak var weakBuffer = buffer
        var completed = false
        buffer?.read { if case .failure(.closed) = $0 { completed = true } }
        buffer?.close()
        XCTAssertTrue(completed)
        buffer = nil
        XCTAssertNil(weakBuffer)
        pending?(.success(1))
    }
}
