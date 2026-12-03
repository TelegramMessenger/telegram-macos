import XCTest
@testable import DocumentXPC

final class DocumentProgressTests: XCTestCase {
    func testPendingProgressIsCoalescedWithoutLosingLatestValue() {
        let queue = DispatchQueue(label: "DocumentProgressTests")
        let gate = DispatchSemaphore(value: 0)
        queue.async { _ = gate.wait(timeout: .now() + 1) }
        let updated = expectation(description: "one latest progress callback")
        let receiver = DocumentProgressReceiver(queue: queue) { request, fraction in
            XCTAssertEqual(request, 7)
            XCTAssertEqual(fraction, 1)
            updated.fulfill()
        }
        for index in 0 ... 1000 { receiver.progress(7, fraction: Double(index) / 1000) }
        gate.signal()
        wait(for: [updated], timeout: 1)
    }
}
