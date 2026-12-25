import DocumentMessages
import DocumentRecords
import Foundation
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

    func testStringsComeBackAsTheyWereWrittenWithAByteOrderMarkAnywhere() throws {
        for text in ["\u{feff}", "\u{feff}x", "y\u{feff}x", "x\u{feff}", "\u{feff}\u{feff}x"] {
            var writer = DocumentWireWriter(data: Data(count: 8))
            writer.string(text)
            var reader = DocumentWireReader(data: writer.data)
            XCTAssertEqual(Array(try reader.string(limit: 16).utf8), Array(text.utf8))
            let value = DocumentAttributedText(text: text, runs: [DocumentTextRun(location: 0, length: text.utf16.count)])
            let data = try XCTUnwrap(DocumentTextWire.encode(value))
            XCTAssertEqual(DocumentTextWire.decode(data).map { Array($0.text.utf8) }, Array(text.utf8))
        }
        var writer = DocumentWireWriter(data: Data(count: 8))
        writer.content(Data([0xef, 0xbb]))
        var reader = DocumentWireReader(data: writer.data)
        XCTAssertThrowsError(try reader.string(limit: 16))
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
