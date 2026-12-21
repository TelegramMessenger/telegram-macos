import XCTest
import CoreGraphics
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentWatchdogTests: XCTestCase {
    func testWatchdogBudgetClearOverlapIdleNoPollAndColdInitTolerance() throws {
        var time: TimeInterval = 0, terminations = 0
        let marker = DocumentMarker(DocumentLimits.makeBoard()!)!
        marker.value = 0
        let watchdog = DocumentWatchdog(limit: 0.2, clock: { time }, terminate: { terminations += 1 })
        watchdog.guarded(marker: marker) {
            XCTAssertEqual(marker.value, DocumentLimits.boardSlotBusy)
            time = 0.199; watchdog.check(); XCTAssertEqual(terminations, 0)
            time = 0.2; watchdog.check(); XCTAssertEqual(terminations, 1)
            XCTAssertEqual(marker.value, DocumentLimits.boardSlotCulprit)
            watchdog.check(); XCTAssertEqual(terminations, 1)
        }
        XCTAssertEqual(marker.value, DocumentLimits.boardSlotCulprit)
        time = 10; watchdog.check(); XCTAssertEqual(terminations, 1)

        var okTime: TimeInterval = 0
        marker.value = 0
        let ok = DocumentWatchdog(limit: 0.2, clock: { okTime }, terminate: { XCTFail() })
        ok.guarded(marker: marker) { okTime = 0.1 }
        XCTAssertEqual(marker.value, 0)
        okTime = 0.25
        ok.guarded(marker: marker) { ok.check(); okTime = 0.4; ok.check() }
        XCTAssertEqual(marker.value, 0)

        let expired = expectation(description: "independent watchdog")
        let done = DispatchSemaphore(value: 0)
        let live = DocumentWatchdog(limit: 0.05, terminate: { expired.fulfill(); done.signal() })
        DispatchQueue.global().async { live.guarded(marker: nil) { XCTAssertEqual(done.wait(timeout: .now() + 1), .success) } }
        wait(for: [expired], timeout: 1)

        let lock = NSLock()
        var reads = 0
        let idle = DocumentWatchdog(limit: 0.01, clock: { lock.lock(); reads += 1; lock.unlock(); return ProcessInfo.processInfo.systemUptime }, terminate: { XCTFail() })
        idle.start()
        awaitCallback("idle interval", timeout: 1) { done in DispatchQueue.global().asyncAfter(deadline: .now() + 0.05, execute: done) }
        lock.lock(); XCTAssertEqual(reads, 0); lock.unlock()

        var now: TimeInterval = 0
        let overlap = DocumentWatchdog(limit: 1.0, clock: { now }, terminate: { XCTFail() })
        overlap.guarded(marker: nil, lane: 0) {
            XCTAssertEqual(overlap.scheduledDelay ?? -1, 1.0, accuracy: 0.001)
            now = 0.7
            overlap.guarded(marker: nil, lane: 1) { XCTAssertEqual(overlap.scheduledDelay ?? -1, 0.3, accuracy: 0.001); now = 0.8 }
            XCTAssertEqual(overlap.scheduledDelay ?? -1, 0.2, accuracy: 0.001)
        }
        XCTAssertNil(overlap.scheduledDelay)

        var coldTime: TimeInterval = 0, coldTerm = 0
        let cold = DocumentWatchdog(limit: DocumentLimits.watchdog, clock: { coldTime }, terminate: { coldTerm += 1 })
        cold.guarded(marker: nil) { coldTime = 39.513; cold.check() }
        XCTAssertEqual(coldTerm, 0)

        let opaque = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)?.makeImage())
        XCTAssertTrue(DocumentClient.usesBGRATransport(opaque))
    }
}
