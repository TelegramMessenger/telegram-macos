import DocumentImportCore
import XCTest

final class DocumentRecognitionCacheTests: XCTestCase {
    private final class Requests {
        var progress: ((Double) -> Void)?
    }

    private func cache() -> DocumentRecognitionCache<Requests> {
        DocumentRecognitionCache(make: Requests.init) { $0.progress = $1 }
    }

    func testReusesOnlyWithinOneSessionUntilReset() {
        let session = cache()
        let first = session.withRequests(progress: nil) { $0 }
        let empty: Int? = session.withRequests(progress: nil) { requests in
            XCTAssertTrue(requests === first)
            return nil
        }
        XCTAssertNil(empty)
        XCTAssertTrue(session.withRequests(progress: nil) { $0 === first })
        XCTAssertFalse(cache().withRequests(progress: nil) { $0 === first })
        session.reset()
        XCTAssertFalse(session.withRequests(progress: nil) { $0 === first })
    }

    func testFailureClearsProgressAndDiscardsRequests() {
        enum Failure: Error { case cancelled }
        let session = cache()
        var values: [Double] = []
        let first = session.withRequests(progress: { values.append($0) }) { requests in
            requests.progress?(0.25)
            return requests
        }
        XCTAssertNil(first.progress)
        XCTAssertThrowsError(try session.withRequests(progress: { values.append($0) }) { requests in
            XCTAssertTrue(requests === first)
            requests.progress?(0.75)
            throw Failure.cancelled
        })
        XCTAssertNil(first.progress)
        XCTAssertEqual(values, [0.25, 0.75])
        XCTAssertFalse(session.withRequests(progress: nil) { $0 === first })
    }

    func testNestedRecognitionDoesNotBorrowTheActiveRequests() {
        let session = cache()
        let first = session.withRequests(progress: nil) { $0 }
        session.withRequests(progress: { _ in }) { outer in
            XCTAssertTrue(outer === first)
            session.withRequests(progress: nil) { inner in
                XCTAssertFalse(inner === outer)
                XCTAssertNil(inner.progress)
            }
            XCTAssertNotNil(outer.progress)
        }
        XCTAssertNil(first.progress)
        XCTAssertTrue(session.withRequests(progress: nil) { $0 === first })
    }
}
