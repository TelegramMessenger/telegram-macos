import DocumentMessages
import DocumentRecords
import XCTest

final class DocumentTextWireTests: XCTestCase {
    func testStylesSurviveTheWire() throws {
        for styles in 0 ..< 8 {
            let run = DocumentTextRun(location: 0, length: 4, fontName: "Menlo", bold: styles & 1 != 0, italic: styles & 2 != 0, monospaced: styles & 4 != 0)
            let data = try XCTUnwrap(DocumentTextWire.encode(DocumentAttributedText(text: "text", runs: [run])))
            let decoded = try XCTUnwrap(DocumentTextWire.decode(data)?.runs.first)
            XCTAssertEqual([decoded.bold, decoded.italic, decoded.monospaced], [run.bold, run.italic, run.monospaced])
            XCTAssertEqual(decoded.fontName, "Menlo")
        }
    }

    func testUnknownStylesAreRejected() throws {
        var data = try XCTUnwrap(DocumentTextWire.encode(DocumentAttributedText(text: "text", runs: [DocumentTextRun(location: 0, length: 4)])))
        XCTAssertNotNil(DocumentTextWire.decode(data))
        let flags = data.count - 4
        data.replaceSubrange(flags..., with: [0, 32, 0, 0])
        XCTAssertNil(DocumentTextWire.decode(data))
        data.replaceSubrange(flags..., with: [0, 0, 32, 0])
        XCTAssertNil(DocumentTextWire.decode(data))
    }
}
