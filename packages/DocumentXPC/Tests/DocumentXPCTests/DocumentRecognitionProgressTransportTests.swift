import XCTest
import Vision
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentRecognitionProgressTransportTests: XCTestCase {
    func testProgressCoalescingFramerateInvalidFilterAndCancellation() {
        var burst: [Double] = []
        let burstProgress = DocumentRecognitionProgress(now: { 0 }) { burst.append($0) }
        for step in 0 ... 1000 { burstProgress.update(Double(step) / 1000) }
        XCTAssertEqual(burst, [0, 1])

        var now: UInt64 = 0, framed: [Double] = []
        let framedProgress = DocumentRecognitionProgress(now: { now }) { framed.append($0) }
        framedProgress.update(0.1)
        now = 16_666_666; framedProgress.update(0.2); XCTAssertEqual(framed, [0.1])
        now = 16_666_667; framedProgress.update(0.3); XCTAssertEqual(framed, [0.1, 0.3])
        now = 16_666_668; framedProgress.update(1); XCTAssertEqual(framed, [0.1, 0.3, 1])

        var terminalNow: UInt64 = 0, terminal: [Double] = []
        let terminalProgress = DocumentRecognitionProgress(now: { terminalNow }) { terminal.append($0) }
        for _ in 0 ..< 100 { terminalProgress.update(1); terminalNow += 20_000_000 }
        XCTAssertEqual(terminal, [1])

        var filtered: [Double] = []
        let filterProgress = DocumentRecognitionProgress(now: { 0 }) { filtered.append($0) }
        for fraction in [Double.nan, .infinity, -.infinity, -0.1, 1.1] { filterProgress.update(fraction) }
        XCTAssertTrue(filtered.isEmpty)
        filterProgress.update(0.5); filterProgress.update(1); XCTAssertEqual(filtered, [0.5, 1])

        var active = true, cancelNow: UInt64 = 0, cancelled: [Double] = []
        let cancelProgress = DocumentRecognitionProgress(now: { cancelNow }) { if active { cancelled.append($0) } }
        cancelProgress.update(0.1); active = false; cancelNow = 50_000_000
        cancelProgress.update(0.5); cancelProgress.update(1); XCTAssertEqual(cancelled, [0.1])

        let queue = DispatchQueue(label: "DocumentProgressTests")
        let gate = DispatchSemaphore(value: 0)
        queue.async { _ = gate.wait(timeout: .now() + 1) }
        let updated = expectation(description: "coalesced receiver")
        let receiver = DocumentProgressReceiver(queue: queue) { XCTAssertEqual($0, 7); XCTAssertEqual($1, 1); updated.fulfill() }
        for index in 0 ... 1000 { receiver.progress(7, fraction: Double(index) / 1000) }
        gate.signal()
        wait(for: [updated], timeout: 1)
    }

    @available(macOS 10.15, *)
    func testVisionProgressHandlerOnlyInstalledWhenSubscribed() {
        let runtime = DocumentRecognitionRuntime()
        let plain = runtime.withRequests(progress: nil) { $0 }
        XCTAssertNil(plain.text.value(forKey: "progressHandler"))
        XCTAssertTrue(plain.text.preferBackgroundProcessing && plain.text.usesLanguageCorrection)
        XCTAssertEqual(plain.text.recognitionLevel, .accurate)
        XCTAssertEqual(plain.qr.symbologies, [.qr])

        var fractions: [Double] = []
        runtime.withRequests(progress: { fractions.append($0) }) { subscribed in
            XCTAssertTrue(plain.text === subscribed.text)
            subscribed.text.progressHandler(subscribed.text, 0.5, nil)
            subscribed.text.progressHandler(subscribed.text, 1, nil)
            XCTAssertEqual(fractions, [0.5, 1])
            subscribed.text.cancel(); subscribed.qr.cancel()
            XCTAssertNotNil(subscribed.text.value(forKey: "progressHandler"))
        }
        XCTAssertNil(plain.text.value(forKey: "progressHandler"))
    }
}
