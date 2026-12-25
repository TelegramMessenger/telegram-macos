import XCTest
@testable import DocumentClientCore

final class DocumentCancellationTests: XCTestCase {
    func testTheLatestActionRunsOnceAndALateActionRunsAtOnce() {
        let cancellation = DocumentCancellation()
        var calls: [String] = []
        cancellation.install { calls.append("replaced") }
        cancellation.install { calls.append("latest") }
        XCTAssertFalse(cancellation.isCancelled)
        XCTAssertEqual(calls, [])
        cancellation.cancel()
        cancellation.cancel()
        XCTAssertTrue(cancellation.isCancelled)
        XCTAssertEqual(calls, ["latest"])
        cancellation.install { calls.append("late") }
        XCTAssertEqual(calls, ["latest", "late"])
    }

    func testAnActionInstalledWhileCancellingRunsExactlyOnce() {
        for _ in 0 ..< 500 {
            let cancellation = DocumentCancellation(), calls = DocumentBudget(count: .max, bytes: .max)
            DispatchQueue.concurrentPerform(iterations: 4) { index in
                if index == 0 { cancellation.install { _ = calls.reserve(0) } } else { cancellation.cancel() }
            }
            XCTAssertEqual(calls.usage.count, 1)
        }
    }
}
