import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentPDFWireTests: XCTestCase {
    private let metadata = DocumentPDFMetadata(text: "Résumé 🦆", pageCount: 3, pageSize: CGSize(width: 403.5, height: 601.25), renderedSize: CGSize(width: 134, height: 200))

    func testPDFReplyHasFixedScalarOverheadAndExactUnicodeRoundTrip() throws {
        let data = try XCTUnwrap(DocumentWire.encode(metadata))
        XCTAssertEqual(data.count, 64 + metadata.text.utf8.count)
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentPDFMetadata.self, data: data))
        XCTAssertEqual(decoded.text, metadata.text)
        XCTAssertEqual(decoded.pageCount, metadata.pageCount)
        XCTAssertEqual(decoded.pageSize, metadata.pageSize)
        XCTAssertEqual(decoded.renderedSize, metadata.renderedSize)
        XCTAssertTrue(decoded.isValid)
    }

    func testRejectsTruncatedTrailingOrInvalidPDFMetadata() throws {
        let data = try XCTUnwrap(DocumentWire.encode(metadata))
        for count in 0 ..< data.count {
            XCTAssertNil(DocumentWire.decode(DocumentPDFMetadata.self, data: data.prefix(count)))
        }
        XCTAssertNil(DocumentWire.decode(DocumentPDFMetadata.self, data: data + Data([0])))
        for (offset, bytes) in [
            (0, Data([0])),
            (8, Data([0, 0, 0, 0])),
            (12, Data([0, 0, 0, 0, 0, 0, 248, 127])),
            (28, Data([0, 0, 0, 0, 0, 0, 0, 0])),
            (60, Data([255, 255, 255, 255])),
            (64, Data([255]))
        ] {
            var corrupt = data
            corrupt.replaceSubrange(offset ..< offset + bytes.count, with: bytes)
            XCTAssertNil(DocumentWire.decode(DocumentPDFMetadata.self, data: corrupt), "offset \(offset)")
        }
    }

    func testRejectsInvalidScalarsAndTextBeforeEncoding() {
        for value in [
            DocumentPDFMetadata(text: "", pageCount: 0, pageSize: CGSize(width: 1, height: 1)),
            DocumentPDFMetadata(text: "", pageCount: 100001, pageSize: CGSize(width: 1, height: 1)),
            DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: CGFloat.infinity, height: 1)),
            DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 1, height: 1), renderedSize: CGSize(width: 8193, height: 1)),
            DocumentPDFMetadata(text: String(repeating: "🦆", count: DocumentLimits.maximumTextUnits / 2 + 1), pageCount: 1, pageSize: CGSize(width: 1, height: 1))
        ] {
            XCTAssertNil(DocumentWire.encode(value))
        }
    }

    func testMaximumTextAndNonzeroDataStartIndex() throws {
        let value = DocumentPDFMetadata(text: String(repeating: "🦆", count: DocumentLimits.maximumTextUnits / 2), pageCount: 100000, pageSize: CGSize(width: 1000000, height: 1000000), renderedSize: CGSize(width: 8192, height: 8192))
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        let framed = Data([0, 1, 2]) + encoded
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentPDFMetadata.self, data: framed.dropFirst(3)))
        XCTAssertEqual(decoded.text, value.text)
        XCTAssertEqual(decoded.pageCount, value.pageCount)
        XCTAssertEqual(decoded.renderedSize, value.renderedSize)
    }
}
