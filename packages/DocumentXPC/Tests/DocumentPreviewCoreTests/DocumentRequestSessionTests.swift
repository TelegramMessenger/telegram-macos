import DocumentPreviewCore
import XCTest

final class DocumentRequestSessionTests: XCTestCase {
    private final class Surface {
        var inUse = false
    }

    private let queue = DispatchQueue(label: "DocumentRequestSessionTests")

    func testCancellationStopsTheWorkAndReleasesTheBuffer() {
        let pool = DocumentReceivedPDFBufferPool([10]), session = DocumentRequestSession(), lane = DocumentRequestLane()
        var fractions: [Double] = [], discarded = 0
        for (request, stop) in [(1, { session.cancel(1) }), (2, session.invalidate)] as [(Int64, () -> Void)] {
            let started = expectation(description: "started"), replied = expectation(description: "replied")
            let cancelled = DispatchSemaphore(value: 0)
            XCTAssertTrue(session.begin(request))
            XCTAssertFalse(session.begin(9))
            session.run(in: lane, on: queue, discarded: { discarded += 1 }, body: { () -> Int? in
                let slot = pool.take(request: request) { _ in true }
                let progress = DocumentRecognitionProgress { if session.isActive(request) { fractions.append($0) } }
                session.register { cancelled.signal() }
                progress.update(0)
                started.fulfill()
                XCTAssertEqual(cancelled.wait(timeout: .now() + 5), .success)
                progress.update(1)
                return slot?.buffer
            }, reply: { result in
                XCTAssertNil(result)
                if result == nil { pool.abandon(request: request) }
                replied.fulfill()
            })
            wait(for: [started], timeout: 5)
            XCTAssertNil(pool.take(request: 9) { _ in true })
            session.cancel(9)
            XCTAssertTrue(session.isActive(request))
            stop()
            wait(for: [replied], timeout: 5)
            XCTAssertEqual(pool.take(request: 9) { _ in true }?.buffer, 10)
            pool.abandon(request: 9)
        }
        XCTAssertEqual(fractions, [0, 0])
        XCTAssertEqual(discarded, 2)
        XCTAssertFalse(session.begin(3))
        var late = false
        session.register { late = true }
        XCTAssertTrue(late)
    }

    func testRequestsQueueUpToTheLimitAndSkipCancelledWork() {
        let lane = DocumentRequestLane(), gate = DispatchSemaphore(value: 0)
        var ran: [Int] = [], replies: [Int: Int?] = [:]
        let sessions = (0 ..< 17).map { _ in DocumentRequestSession() }
        let finished = expectation(description: "finished")
        finished.expectedFulfillmentCount = 16
        for (index, session) in sessions.enumerated() {
            XCTAssertTrue(session.begin(1))
            if index == 16 {
                var refused = false
                session.run(in: lane, on: queue, body: { 16 }, reply: { XCTAssertNil($0); refused = true })
                XCTAssertTrue(refused)
                XCTAssertTrue(session.isIdle)
                continue
            }
            session.run(in: lane, on: queue, body: { () -> Int? in
                if index == 0 { gate.wait() }
                ran.append(index)
                return index
            }, reply: { replies[index] = .some($0); finished.fulfill() })
        }
        sessions[3].cancel(1)
        gate.signal()
        wait(for: [finished], timeout: 5)
        queue.sync {
            XCTAssertEqual(ran, (0 ..< 16).filter { $0 != 3 })
            XCTAssertEqual(replies.count, 16)
            XCTAssertEqual(replies[3], .some(nil))
            XCTAssertEqual(replies[15], 15)
        }
        XCTAssertTrue(sessions[3].isIdle)
    }

    func testBufferPoolReusesOnlyReleasedAndUnusedBuffers() {
        let bounded = DocumentReceivedPDFBufferPool([10, 20, 30])
        XCTAssertEqual(bounded.buffers, [10, 20])
        XCTAssertEqual(bounded.take(request: 1, available: { _ in true })?.index, 0)
        XCTAssertEqual(bounded.take(request: 2, available: { _ in true })?.index, 1)
        XCTAssertNil(bounded.take(request: 3, available: { _ in true }))
        bounded.acknowledge(request: 99)
        XCTAssertNil(bounded.take(request: 3, available: { _ in true }))
        bounded.acknowledge(request: 1)
        XCTAssertEqual(bounded.take(request: 3, available: { _ in true })?.buffer, 10)
        XCTAssertNil(bounded.take(request: 4, available: { _ in true }))
        bounded.acknowledge(request: 2)
        bounded.acknowledge(request: 3)
        XCTAssertNil(bounded.take(request: 4, available: { _ in false }))
        XCTAssertEqual(bounded.take(request: 4, available: { $0 == 20 })?.buffer, 20)
        bounded.acknowledge(request: 2)
        XCTAssertNil(bounded.take(request: 5, available: { $0 == 20 }))
        bounded.abandon(request: 4)
        XCTAssertEqual(bounded.take(request: 5, available: { $0 == 20 })?.buffer, 20)
    }

    func testSurfaceLeaseRequiresMatchingAcknowledgementUnusedStateAndExpirySafety() {
        let lease = DocumentReceivedPDFSurfaceLease<Surface>(lifetime: 60), surface = Surface()
        surface.inUse = true
        lease.store(surface, request: 2)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 2)
        XCTAssertNil(lease.take { !$0.inUse })
        surface.inUse = false
        XCTAssertTrue(lease.take { !$0.inUse } === surface)
        XCTAssertNil(lease.take { !$0.inUse })

        weak var replaced: Surface?
        func storeTemporary(in lease: DocumentReceivedPDFSurfaceLease<Surface>) {
            let value = Surface()
            replaced = value
            lease.store(value, request: 1)
            lease.acknowledge(request: 1)
        }
        storeTemporary(in: lease)
        XCTAssertNotNil(replaced)
        let replacement = Surface()
        lease.store(replacement, request: 2)
        XCTAssertNil(replaced)
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 2)
        XCTAssertTrue(lease.take { _ in true } === replacement)
        storeTemporary(in: lease)
        lease.clear()
        XCTAssertNil(replaced)

        let expiring = DocumentReceivedPDFSurfaceLease<Surface>(lifetime: 0.05)
        storeTemporary(in: expiring)
        for _ in 0 ..< 500 where replaced != nil { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertNil(replaced)
        let stale = DocumentReceivedPDFSurfaceLease<Surface>(lifetime: 0.5)
        stale.store(Surface(), request: 1)
        Thread.sleep(forTimeInterval: 0.3)
        stale.store(surface, request: 2)
        stale.acknowledge(request: 2)
        Thread.sleep(forTimeInterval: 0.25)
        XCTAssertTrue(stale.take { _ in true } === surface)
    }

    func testProgressKeepsTheFrameRateAndDropsInvalidFractions() {
        var now: UInt64 = 0, delivered: [Double] = []
        let progress = DocumentRecognitionProgress(now: { now }) { delivered.append($0) }
        for fraction in [Double.nan, .infinity, -.infinity, -0.1, 1.1] { progress.update(fraction) }
        XCTAssertEqual(delivered, [])
        progress.update(0.1)
        now = 16_666_666
        progress.update(0.2)
        XCTAssertEqual(delivered, [0.1])
        now = 16_666_667
        progress.update(0.3)
        now += 1
        for _ in 0 ..< 3 { progress.update(1); now += 20_000_000 }
        XCTAssertEqual(delivered, [0.1, 0.3, 1])
    }
}
