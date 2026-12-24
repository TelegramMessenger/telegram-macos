import XCTest
import Foundation
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentVisionRecoveryTests: XCTestCase {
    func testFrameworkFailuresAreDistinctFromExplicitRejections() throws {
        let error = NSError(domain: "VisionRecovery", code: 1)
        XCTAssertThrowsError(try DocumentParser.recognize(preferred: { throw error }, fallback: { throw error }))
        XCTAssertNil(try DocumentParser.recognize(preferred: { nil }, fallback: { nil }))
        XCTAssertNil(try DocumentParser.recognize(preferred: { nil }, fallback: { throw error }))
        XCTAssertNil(try DocumentParser.recognize(preferred: { throw error }, fallback: { nil }))
        XCTAssertEqual(try DocumentParser.recognize(preferred: { throw error }, fallback: { [] })?.count, 0)
        var fallbackCalls = 0
        XCTAssertEqual(try DocumentParser.recognize(preferred: { [] }, fallback: { fallbackCalls += 1; return nil })?.count, 0)
        XCTAssertEqual(fallbackCalls, 0)

    }
}
