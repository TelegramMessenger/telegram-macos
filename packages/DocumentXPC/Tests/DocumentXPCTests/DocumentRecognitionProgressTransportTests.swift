import XCTest
import Vision
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentRecognitionProgressTransportTests: XCTestCase {
    func testProgressReceiverDeliversOnlyTheLatestFraction() {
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
        let plain = DocumentParser.recognitionRequests(progress: nil)
        XCTAssertNil(plain.text.value(forKey: "progressHandler"))
        XCTAssertTrue(plain.text.preferBackgroundProcessing && plain.text.usesLanguageCorrection)
        XCTAssertEqual(plain.text.recognitionLevel, .accurate)
        XCTAssertEqual(plain.qr.symbologies, [.qr])

        var fractions: [Double] = []
        let subscribed = DocumentParser.recognitionRequests { fractions.append($0) }
        subscribed.text.progressHandler(subscribed.text, 0.5, nil)
        subscribed.text.progressHandler(subscribed.text, 1, nil)
        XCTAssertEqual(fractions, [0.5, 1])
        subscribed.text.cancel(); subscribed.qr.cancel()
        XCTAssertNotNil(subscribed.text.value(forKey: "progressHandler"))
    }
}
