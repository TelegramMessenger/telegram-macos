import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeRequestTests: XCTestCase {
    private final class Owner {
        let release: () -> Void
        init(_ release: @escaping () -> Void) { self.release = release }
        deinit { release() }
    }

    func testCancellationBeforeRegistrationAndAfterCompletion() {
        let early = MediaDecodeOpenCancellation()
        early.cancel()
        var calls = 0
        early.register { calls += 1; early.cancel() }
        early.cancel()
        XCTAssertTrue(early.isCancelled)
        XCTAssertEqual(calls, 1)

        let finished = MediaDecodeOpenCancellation()
        finished.register { XCTFail("completed request was cancelled") }
        finished.register(nil)
        finished.cancel()
    }

    func testCancellationFiresOnceAndReleasesOwner() {
        let request = MediaDecodeOpenCancellation()
        var calls = 0
        var released = false
        request.register { [owner = Owner({ released = true })] in
            _ = owner
            calls += 1
            request.cancel()
        }
        XCTAssertFalse(released)
        request.cancel()
        request.cancel()
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(released)
    }

    func testDiscardedHandlersCanReadCancellationStateOnRelease() {
        let finished = expectation(description: "finished request")
        let replaced = expectation(description: "replaced handler")
        DispatchQueue.global().async {
            let request = MediaDecodeOpenCancellation()
            request.register { [owner = Owner({ XCTAssertFalse(request.isCancelled); finished.fulfill() })] in _ = owner }
            request.register(nil)

            let token = MediaDecodeOpenCancellation()
            token.register { [owner = Owner({ XCTAssertFalse(token.isCancelled); replaced.fulfill() })] in _ = owner }
            token.register {}
        }
        wait(for: [finished, replaced], timeout: 2)
    }

    func testRecoveryCancelsEachInputOncePerGeneration() {
        final class Input: MediaDecodeInputLifecycle {
            var resets = 0
            func cancelPendingReads() { resets += 1 }
        }
        let first = Input(), second = Input()
        MediaDecodeInputRecovery.cancelPendingReads([first, first, second])
        XCTAssertEqual(first.resets, 1)
        XCTAssertEqual(second.resets, 1)
        MediaDecodeInputRecovery.cancelPendingReads([second, second])
        XCTAssertEqual(second.resets, 2)
    }
}
