import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNaturalDiagnosticsTests: XCTestCase {
    func testRejectedNaturalInputReportsTheStageWithoutInputBytes() throws {
        let input = Data("private received document bytes".utf8)
        let reply = try XCTUnwrap(DocumentParser.renderNaturalReply(data: input, page: 0, includeText: false))
        XCTAssertEqual(DocumentNaturalWire.diagnostic(reply), "image import")
        XCTAssertNil(DocumentNaturalWire.decode(reply))
        XCTAssertFalse(reply.range(of: input) != nil)
    }

    func testDiagnosticEnvelopeIsBoundedAndUnambiguous() {
        XCTAssertEqual(DocumentNaturalWire.diagnostic(DocumentNaturalWire.failure("pixel dimensions")), "pixel dimensions")
        XCTAssertNil(DocumentNaturalWire.diagnostic(Data()))
        XCTAssertNil(DocumentNaturalWire.diagnostic(DocumentNaturalWire.failure("dimensions") + Data(repeating: 65, count: 512)))
        XCTAssertNil(DocumentNaturalWire.diagnostic(Data([68, 79, 67, 70, 65, 73, 76, 0, 255])))
    }
}
