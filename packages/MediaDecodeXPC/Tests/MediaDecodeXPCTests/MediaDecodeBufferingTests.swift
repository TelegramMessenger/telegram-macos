import XCTest
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeBufferingTests: XCTestCase {
    private func prefetch(_ cap: Int, read: @escaping (@escaping (Result<Int?, MediaDecodeError>) -> Void) -> Void, seek: @escaping (TimeInterval, @escaping (Bool) -> Void) -> Void = { _, d in d(true) }) -> MediaDecodePrefetch<Int, TimeInterval> {
        MediaDecodePrefetch<Int, TimeInterval>(capacity: cap, read: read, seek: seek)
    }

    private func reader(_ cap: Int, read: @escaping (@escaping (Result<Int?, MediaDecodeError>) -> Void) -> Void, seek: @escaping (TimeInterval, @escaping (Bool) -> Void) -> Void = { _, d in d(true) }) -> MediaDecodeBufferedReader<Int, TimeInterval> {
        MediaDecodeBufferedReader<Int, TimeInterval>(capacity: cap, read: read, seek: seek)
    }

    func testQueuedSeeksKeepOnlyTheLatestExactPosition() {
        struct Position: Equatable {
            let ticks: Int64
            let timescale: Int32
        }
        let first = Position(ticks: 1 << 54, timescale: 90_000)
        let last = Position(ticks: first.ticks + 1, timescale: first.timescale)
        var prefetched: [Position] = [], buffered: [Position] = []
        var prefetchReply: ((Result<Int?, MediaDecodeError>) -> Void)?
        var readerReply: ((Result<Int?, MediaDecodeError>) -> Void)?
        let prefetch = MediaDecodePrefetch<Int, Position>(capacity: 1, read: { prefetchReply = $0 }, seek: { prefetched.append($0); $1(true) })
        let reader = MediaDecodeBufferedReader<Int, Position>(capacity: 1, read: { readerReply = $0 }, seek: { buffered.append($0); $1(true) })
        prefetch.start()
        reader.start()
        var completed: [Bool] = []
        for position in [first, last] {
            prefetch.seek(to: position)
            reader.seek(to: position) { completed.append($0) }
        }
        XCTAssertEqual(completed, [false])
        XCTAssertTrue(prefetched.isEmpty && buffered.isEmpty)
        prefetchReply?(.success(1))
        readerReply?(.success(1))
        XCTAssertEqual(prefetched, [last])
        XCTAssertEqual(buffered, [last])
        XCTAssertEqual(completed, [false, true])
        if case .waiting = prefetch.take() {} else { XCTFail("stale frame after seek") }
        XCTAssertNil(reader.takeCached())
    }

    func testPrefetchBackpressureRetriesAndCloseCancelsRetry() {
        let ready = expectation(description: "capacity returned")
        var attempts = 0
        let retrying = prefetch(1, read: { attempts += 1; if attempts < 4 { $0(.failure(.busy)) } else { $0(.success(7)); ready.fulfill() } })
        retrying.start()
        if case .waiting = retrying.take() {} else { XCTFail("backpressure became terminal") }
        wait(for: [ready], timeout: 1)
        retrying.close()
        XCTAssertEqual(attempts, 4)

        var cancelled = 0
        let closing = prefetch(1, read: { cancelled += 1; $0(.failure(.busy)) })
        closing.start(); closing.close()
        Thread.sleep(forTimeInterval: 0.03)
        XCTAssertEqual(cancelled, 1)
    }

    func testPrefetchCapacityWaitingAndEOFOrdering() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?
        let waiting = prefetch(2, read: { pending = $0 })
        waiting.start()
        if case .waiting = waiting.take() {} else { XCTFail("empty pending read must wait") }
        pending?(.success(7))
        if case let .value(v) = waiting.take() { XCTAssertEqual(v, 7) } else { XCTFail("missing decoded output") }

        var reads = 0
        let bounded = prefetch(3, read: { reads += 1; $0(.success(reads)) })
        bounded.start()
        XCTAssertEqual(reads, 3)
        if case let .value(v) = bounded.take() { XCTAssertEqual(v, 1) } else { XCTFail("missing frame") }
        XCTAssertEqual(reads, 4)

        var values: [Int?] = [1, 2, nil]
        let eof = prefetch(4, read: { $0(.success(values.removeFirst())) })
        eof.start()
        for expected in [1, 2] {
            if case let .value(v) = eof.take() { XCTAssertEqual(v, expected) } else { XCTFail("lost buffered frame") }
        }
        if case .end = eof.take() {} else { XCTFail("missing end") }
    }

    func testPrefetchSeekCloseAndImmediateSeekDuringBackoff() {
        var pending: ((Result<Int?, MediaDecodeError>) -> Void)?, seeks = 0
        let seeking = prefetch(2, read: { pending = $0 }, seek: { _, d in seeks += 1; d(true) })
        seeking.start(); seeking.seek(to: .zero)
        XCTAssertEqual(seeks, 0)
        pending?(.success(99))
        XCTAssertEqual(seeks, 1)
        if case .waiting = seeking.take() {} else { XCTFail("late frame crossed seek") }
        pending?(.success(3))
        if case let .value(v) = seeking.take() { XCTAssertEqual(v, 3) } else { XCTFail("missing new generation") }

        var closePending: ((Result<Int?, MediaDecodeError>) -> Void)?, closeReads = 0
        let closing = prefetch(2, read: { closeReads += 1; closePending = $0 })
        closing.start(); closing.close(); closePending?(.success(99))
        XCTAssertEqual(closeReads, 1)
        if case .failed(.closed) = closing.take() {} else { XCTFail("closed buffer revived") }

        var backoffSeeks = 0, backoffReads = 0
        let backoff = prefetch(2, read: { backoffReads += 1; if backoffReads == 1 { $0(.failure(.busy)) } }, seek: { _, d in backoffSeeks += 1; d(true) })
        backoff.start(); XCTAssertEqual(backoffReads, 1)
        backoff.seek(to: 5)
        XCTAssertEqual(backoffSeeks, 1); XCTAssertEqual(backoffReads, 2)
        backoff.close()
    }

    func testBufferedReaderPressureRetryAndCloseCancel() {
        let delivered = expectation(description: "retained first frame")
        let inner = reader(1, read: { reply in DispatchQueue.main.async { reply(.success(42)) } })
        var attempts = 0
        let pressured = reader(1, read: { attempts += 1; if attempts <= 3 { $0(.failure(.busy)) } else { inner.read($0) } })
        pressured.read { XCTAssertEqual(try? $0.get(), 42); delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        XCTAssertGreaterThanOrEqual(attempts, 4)
        pressured.close(); inner.close()

        let cancelled = expectation(description: "cancelled first frame")
        var reads = 0
        let closing = reader(1, read: { reads += 1; $0(.failure(.busy)) })
        closing.read { if case .failure(.closed) = $0 { cancelled.fulfill() } else { XCTFail("unexpected first frame") } }
        closing.close()
        wait(for: [cancelled], timeout: 1)
        Thread.sleep(forTimeInterval: 0.02)
        XCTAssertEqual(reads, 1)
    }

    func testBufferedReaderReadAheadWaiterAndSeekSemantics() {
        var reads: [(Result<Int?, MediaDecodeError>) -> Void] = []
        let bounded = reader(4, read: { reads.append($0) })
        bounded.start()
        for value in 0 ..< 4 { XCTAssertEqual(reads.count, 1); reads.removeFirst()(.success(value)) }
        XCTAssertTrue(reads.isEmpty)
        for value in 0 ..< 4 { XCTAssertEqual(try? bounded.takeCached()?.get(), value) }
        XCTAssertEqual(reads.count, 1)
        bounded.close()

        var waitPending: ((Result<Int?, MediaDecodeError>) -> Void)?, received: [Int] = []
        let waiting = reader(1, read: { waitPending = $0 })
        waiting.read { received.append((try? $0.get()) ?? -1) }
        XCTAssertTrue(received.isEmpty); waitPending?(.success(7)); XCTAssertEqual(received, [7])
        waiting.close()

        var seekPending: ((Result<Int?, MediaDecodeError>) -> Void)?, sought: TimeInterval?, completed = false
        let seeking = reader(1, read: { seekPending = $0 }, seek: { sought = $0; $1(true) })
        seeking.start()
        let time = 1.5
        seeking.seek(to: time) { completed = $0 }
        XCTAssertNil(sought); seekPending?(.success(1))
        XCTAssertEqual(sought, time); XCTAssertTrue(completed); XCTAssertNil(seeking.takeCached())
        seekPending?(.success(2)); XCTAssertEqual(try? seeking.takeCached()?.get(), 2)
        seeking.close()
    }

    func testBufferedReaderFaultEOFCloseAndImmediateSeekDuringBackoff() {
        var faultPending: ((Result<Int?, MediaDecodeError>) -> Void)?, error: MediaDecodeError?
        let faulted = reader(2, read: { faultPending = $0 })
        faulted.start(); faultPending?(.success(1)); faulted.fail(.poisoned); faultPending?(.success(2))
        guard case .failure(.poisoned)? = faulted.takeCached() else { return XCTFail("poisoned frames survived") }
        faulted.read { if case let .failure(v) = $0 { error = v } }
        XCTAssertEqual(error, .poisoned)

        var eofPending: ((Result<Int?, MediaDecodeError>) -> Void)?
        let eof = reader(2, read: { eofPending = $0 })
        eof.start(); eofPending?(.success(1)); eofPending?(.success(nil))
        XCTAssertEqual(try? eof.takeCached()?.get(), 1)
        guard case .success(nil)? = eof.takeCached() else { return XCTFail("EOF missing") }
        eof.seek(to: .zero) { XCTAssertTrue($0) }
        eofPending?(.success(2)); XCTAssertEqual(try? eof.takeCached()?.get(), 2)
        eof.close()

        var closePending: ((Result<Int?, MediaDecodeError>) -> Void)?, closed = false
        var owned: MediaDecodeBufferedReader<Int, TimeInterval>? = reader(2, read: { closePending = $0 })
        weak var weakOwned = owned
        owned?.read { if case .failure(.closed) = $0 { closed = true } }
        owned?.close(); XCTAssertTrue(closed); owned = nil; XCTAssertNil(weakOwned); closePending?(.success(1))

        var backoffReads = 0, sought: TimeInterval?, seekDone = false
        let backoff = reader(1, read: { backoffReads += 1; $0(backoffReads == 1 ? .failure(.busy) : .success(9)) }, seek: { sought = $0; $1(true) })
        backoff.start(); XCTAssertEqual(backoffReads, 1)
        let target = 5.0
        backoff.seek(to: target) { seekDone = $0 }
        XCTAssertEqual(sought, target); XCTAssertTrue(seekDone); XCTAssertEqual(try? backoff.takeCached()?.get(), 9)
        backoff.close()
    }

    func testServerReadAheadOverlapReleaseAndBackpressure() {
        var reads = 0
        let overlap = MediaDecodeReadAhead<Int>(read: { reads += 1; return (1, reads) }, release: { _ in })
        overlap.prefetch(); overlap.prefetch(); XCTAssertEqual(reads, 1); XCTAssertEqual(overlap.take().1, 1); XCTAssertEqual(reads, 1)
        overlap.prefetch(); XCTAssertEqual(reads, 2); XCTAssertEqual(overlap.take().1, 2)

        var resetReads = 0, released: [Int] = []
        let resetting = MediaDecodeReadAhead<Int>(read: { resetReads += 1; return (1, resetReads) }, release: { released.append($0) })
        resetting.prefetch(); resetting.reset(); resetting.reset()
        XCTAssertEqual(released, [1]); XCTAssertEqual(resetting.take().1, 2); XCTAssertEqual(released, [1])

        var busyReads = 0
        let busy = MediaDecodeReadAhead<Int>(read: { busyReads += 1; return (busyReads == 1 ? -2 : 0, 0) }, release: { _ in })
        busy.prefetch(); busy.prefetch(); busy.prefetch()
        XCTAssertEqual(busyReads, 2); XCTAssertEqual(busy.take().0, 0)
    }
}
