import XCTest
import Foundation
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentVisionRecoveryTests: XCTestCase {
    func testFrameworkFailuresAreDistinctFromExplicitRejections() throws {
        let error = NSError(domain: "VisionRecovery", code: 1)
        XCTAssertNil(DocumentParser.recognitionReply(preferred: { throw error }, fallback: { throw error }))
        XCTAssertEqual(DocumentParser.recognitionReply(preferred: { nil }, fallback: { nil }), Data())
        XCTAssertEqual(DocumentParser.recognitionReply(preferred: { nil }, fallback: { throw error }), Data())
        XCTAssertEqual(DocumentWire.decode([DocumentRecognition].self, data: DocumentParser.recognitionReply(preferred: { throw error }, fallback: { [] }))?.count, 0)
        var fallbackCalls = 0
        XCTAssertEqual(DocumentWire.decode([DocumentRecognition].self, data: DocumentParser.recognitionReply(preferred: { [] }, fallback: { fallbackCalls += 1; return nil }))?.count, 0)
        XCTAssertEqual(fallbackCalls, 0)

    }
}
