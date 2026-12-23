import XCTest
@testable import DocumentServer

final class DocumentServiceCancellationTests: XCTestCase {
    func testInvalidationCancelsActiveWarmupAndLateRequests() {
        let session = DocumentSession(sandboxed: true)
        var calls = [Int]()
        session.register([{ calls.append(1) }, { calls.append(2) }])
        session.register([{ calls.append(3) }], warmup: true)
        session.invalidate()
        XCTAssertEqual(calls, [1, 2, 3])
        session.register([{ calls.append(4) }])
        XCTAssertEqual(calls, [1, 2, 3, 4])
    }
}
