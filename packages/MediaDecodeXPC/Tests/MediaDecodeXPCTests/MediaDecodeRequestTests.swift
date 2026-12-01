import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeRequestTests: XCTestCase {
    func testCancellationBeforeSubmissionRunsInstalledActionOnce() {
        let request = MediaDecodeRequest()
        request.cancel()
        var calls = 0
        request.onCancel { calls += 1 }
        request.cancel()
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(request.isCancelled)
    }

    func testCompletionReleasesCancellationAndDoesNotCancelReusedSlot() {
        let request = MediaDecodeRequest()
        var calls = 0
        request.onCancel { calls += 1 }
        request.finish()
        request.cancel()
        XCTAssertEqual(calls, 0)
    }

    func testCancelReleasesItsCapturedOwner() {
        let request = MediaDecodeRequest()
        var owner: NSObject? = NSObject()
        weak var weakOwner = owner
        request.onCancel { [owner] in _ = owner }
        owner = nil
        XCTAssertNotNil(weakOwner)
        request.cancel()
        XCTAssertNil(weakOwner)
    }
}
