import XCTest
@testable import DocumentServer

final class DocumentWarmTransactionTests: XCTestCase {
    func testSessionRetainsWarmReplyUntilReleaseAndBoundsRepeatedHolds() {
        let session = DocumentSession(sandboxed: true)
        var replies = 0
        session.retainWarmth { replies += 1 }
        XCTAssertEqual(replies, 0)
        session.retainWarmth { replies += 1 }
        XCTAssertEqual(replies, 1)
        session.releaseWarmth()
        session.releaseWarmth()
        XCTAssertEqual(replies, 2)
    }

    func testInvalidationReleasesWarmTransactionAndRejectsLaterHolds() {
        let session = DocumentSession(sandboxed: true)
        var replies = 0
        session.retainWarmth { replies += 1 }
        session.invalidate()
        XCTAssertEqual(replies, 1)
        session.retainWarmth { replies += 1 }
        session.releaseWarmth()
        XCTAssertEqual(replies, 2)
    }

    func testUnsandboxedSessionCannotHoldWarmTransaction() {
        let session = DocumentSession(sandboxed: false)
        var replies = 0
        session.retainWarmth { replies += 1 }
        XCTAssertEqual(replies, 1)
    }
}
