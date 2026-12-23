import ImageDecodeValidation
import XCTest

final class ImageDecodeDeliveryTests: XCTestCase {
    func testSequenceWindowAndSkippedRequests() {
        for queued in [false, true] {
            let delivery = ImageDecodeDelivery("image", inProcess: queued)
            let done = expectation(description: "drained")
            var calls: [String] = []
            func decode(_ n: UInt64) {
                delivery.decode(n, rejected: { calls.append("reject \(n)") }) { calls.append("\($0) \(n)") }
            }
            decode(2)
            decode(2)
            decode(UInt64(ImageDecodeLimits.maximumPending))
            decode(.max)
            delivery.skip(2) { calls.append("duplicate skip") }
            delivery.skip(1) { calls.append("skip") }
            decode(0)
            decode(0)
            delivery.send { _ in
                XCTAssertEqual(calls, ["reject 2", "reject \(ImageDecodeLimits.maximumPending)", "reject \(UInt64.max)",
                                       "duplicate skip", "skip", "image 0", "image 2", "reject 0"])
                done.fulfill()
            }
            wait(for: [done], timeout: 3)
        }
    }

    func testInvalidatingDropsWaitingAndLaterWork() {
        final class Token {
            let released: XCTestExpectation
            init(_ released: XCTestExpectation) { self.released = released }
            deinit { released.fulfill() }
        }
        let delivery = ImageDecodeDelivery(1, inProcess: true)
        let first = expectation(description: "earlier call")
        let pending = expectation(description: "waiting decode released")
        let last = expectation(description: "later call released")
        delivery.send { _ in first.fulfill() }
        delivery.decode(1, rejected: { XCTFail() }) { [token = Token(pending)] _ in XCTFail("\(token)") }
        delivery.invalidate()
        delivery.send { [token = Token(last)] _ in XCTFail("\(token)") }
        wait(for: [first, pending, last], timeout: 3, enforceOrder: true)
    }
}
