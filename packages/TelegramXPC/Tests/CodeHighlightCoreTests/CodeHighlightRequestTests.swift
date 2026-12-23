import CodeHighlightCore
import Foundation
import XCTest

final class CodeHighlightRequestTests: XCTestCase {
    func testARequestCarriesItsLanguageAndCodeWithExplicitByteCounts() throws {
        let request = try XCTUnwrap(CodeHighlightRequest(code: "é", language: "C"))
        XCTAssertEqual(request.payload, Data([1, 0x63, 2, 0, 0, 0, 0xc3, 0xa9]))
        for code in ["", "let 🐻 = \"e\u{301}\u{0}\"", String(repeating: "x", count: 65536)] {
            let request = try XCTUnwrap(CodeHighlightRequest(code: code, language: "swift"))
            XCTAssertEqual(CodeHighlightRequest(request.payload), request)
        }
    }

    func testMalformedRequestsAreRejected() throws {
        let payload = try XCTUnwrap(CodeHighlightRequest(code: "é", language: "swift")).payload
        for count in 0 ..< payload.count { XCTAssertNil(CodeHighlightRequest(payload.prefix(count))) }
        let malformed: [[UInt8]] = [[1, 0x63, 1, 0, 0, 0, 0xc3], [1, 0x63, 255, 255, 255, 255, 0], [1, 0xff, 0, 0, 0, 0], [1, 0x43, 0, 0, 0, 0],
                                    [0, 0, 0, 0, 0], [255, 0x63, 0, 0, 0, 0], Array(payload) + [0]]
        for bytes in malformed { XCTAssertNil(CodeHighlightRequest(Data(bytes))) }
        XCTAssertNil(CodeHighlightRequest(code: "a", language: "../../swift"))
        XCTAssertNil(CodeHighlightRequest(code: String(repeating: "x", count: 65537), language: "swift"))
    }
}
