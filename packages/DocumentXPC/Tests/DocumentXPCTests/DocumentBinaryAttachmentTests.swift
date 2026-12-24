import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentBinaryAttachmentTests: XCTestCase {
    func testSmallStyledTextHasBoundedTransportOverhead() throws {
        let value = DocumentAttributedText(text: "bold and italic", runs: [.init(location: 0, length: 4, bold: true), .init(location: 4, length: 5), .init(location: 9, length: 6, italic: true)])
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        XCTAssertLessThanOrEqual(encoded.count, value.text.utf8.count + 16 + value.runs.count * 16)
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: encoded))
        XCTAssertEqual(decoded.text, value.text)
        XCTAssertTrue(decoded.runs[0].bold)
        XCTAssertTrue(decoded.runs[2].italic)
    }

    func testLargeAttachmentWireKeepsRawBytesWithoutBase64Expansion() throws {
        let bytes = Data((0 ..< 10 * 1024 * 1024).map { UInt8(truncatingIfNeeded: $0) })
        let value = DocumentAttributedText(text: "caption \u{fffc}", runs: [.init(location: 0, length: 8, bold: true), .init(location: 8, length: 1, attachment: .init(data: bytes, filename: "scan.pdf"))])
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        XCTAssertLessThan(encoded.count, bytes.count + 1024)
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: encoded))
        XCTAssertEqual(decoded.text, value.text)
        XCTAssertEqual(decoded.runs.last?.attachment?.data, bytes)
        XCTAssertEqual(decoded.runs.last?.attachment?.filename, "scan.pdf")
        XCTAssertTrue(decoded.runs.first?.bold == true)
    }

    func testAttachmentWireRejectsTruncationAndTrailingBytes() throws {
        let value = DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data([9, 8, 7]), filename: "file.bin"))])
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        for count in 0 ..< encoded.count {
            XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: Data(encoded.prefix(count))))
        }
        XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: encoded + Data([0])))
    }

    func testMultipleAndEmptyAttachmentsRetainTheirRun() throws {
        let value = DocumentAttributedText(text: "\u{fffc}a\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data(), filename: "empty")), .init(location: 1, length: 1, italic: true), .init(location: 2, length: 1, attachment: .init(data: Data([255, 0]), filename: "bytes"))])
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(value)))
        XCTAssertEqual(decoded.runs[0].attachment?.data, Data())
        XCTAssertNil(decoded.runs[1].attachment)
        XCTAssertTrue(decoded.runs[1].italic)
        XCTAssertEqual(decoded.runs[2].attachment?.data, Data([255, 0]))
    }

    func testAllPlainAttributesRoundTripIncludingNonzeroDataIndices() throws {
        let run = DocumentTextRun(location: 0, length: 2, fontName: "Helvetica", fontSize: 17.5, bold: true, italic: true, underline: 1, strikethrough: 2, foreground: [0.1, 0.2, 0.3, 0.4], background: [1, 0, 0.5, 1], link: "https://telegram.org/🦆", alignment: 2)
        let value = DocumentAttributedText(text: "🦆", runs: [run])
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        let padded = Data([0, 1, 2]) + encoded
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: padded.dropFirst(3)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(decoded), try encoder.encode(value))
        XCTAssertNotNil(decoded.makeAttributedString())
    }

    func testMalformedCountsFlagsUTF8AndNumbersAreRejected() throws {
        let value = DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, fontSize: 12)])
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        for offset in [8, 13, 17, 21, 25] {
            var malformed = encoded
            malformed.replaceSubrange(offset ..< offset + 4, with: [255, 255, 255, 255])
            XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: malformed))
        }
        var invalidUTF8 = encoded
        invalidUTF8[12] = 255
        XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: invalidUTF8))
        var nan = encoded
        nan.replaceSubrange(29 ..< 37, with: [0, 0, 0, 0, 0, 0, 248, 127])
        XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: nan))
    }
}
