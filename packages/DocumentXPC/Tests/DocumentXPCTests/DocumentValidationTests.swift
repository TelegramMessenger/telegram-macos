import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentValidationTests: XCTestCase {
    func testRichTextRejectsRangesOutsideTextAndSplitSurrogates() {
        let invalid = DocumentAttributedText(text: "a😀b", runs: [.init(location: 1, length: 1, bold: true)])
        XCTAssertNil(invalid.makeAttributedString())
        XCTAssertNil(DocumentAttributedText(text: "a", runs: [.init(location: Int.max, length: 1)]).makeAttributedString())
    }

    func testRichTextRebuildsOnlyPlainAttributes() throws {
        let value = DocumentAttributedText(text: "bold link", runs: [.init(location: 0, length: 4, bold: true), .init(location: 5, length: 4, link: "https://telegram.org")])
        let result = try XCTUnwrap(value.makeAttributedString())
        XCTAssertEqual(result.string, "bold link")
        let font = try XCTUnwrap(result.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        XCTAssertEqual(result.attribute(.link, at: 5, effectiveRange: nil) as? String, "https://telegram.org")
        XCTAssertNil(result.attribute(.attachment, at: 0, effectiveRange: nil))
    }

    func testOversizedReplyAndUnknownFormatAreRejected() {
        XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: Data(count: DocumentLimits.maximumReplyBytes + 1)))
        XCTAssertNil(DocumentTextFormat(rawValue: 99))
    }

    func testSurfaceBoundsRejectOverflowAndWrongStride() {
        XCTAssertFalse(DocumentLimits.validPixels(width: Int.max, height: 10, bytesPerRow: Int.max))
        XCTAssertFalse(DocumentLimits.validPixels(width: 2, height: 2, bytesPerRow: 4))
        XCTAssertFalse(DocumentLimits.validPixels(width: 8193, height: 1, bytesPerRow: 8193 * 4))
        XCTAssertTrue(DocumentLimits.validPixels(width: 10, height: 20, bytesPerRow: 64))
    }

    func testMalformedPDFAndRTFAreRejected() {
        XCTAssertNil(DocumentParser.renderPDF(data: Data("not a PDF".utf8), page: 0, width: 16, height: 16, surface: nil))
        XCTAssertNil(DocumentParser.importText(data: Data([0xff, 0x00, 0xff]), format: .rtf))
    }

    func testRTFPreservesTextAndBoldWithoutArchivingObjects() throws {
        let input = Data("{\\rtf1\\ansi hello \\b world\\b0}".utf8)
        let plain = try XCTUnwrap(DocumentParser.importText(data: input, format: .rtf))
        let rebuilt = try XCTUnwrap(plain.makeAttributedString())
        XCTAssertEqual(rebuilt.string, "hello world")
        let font = try XCTUnwrap(rebuilt.attribute(.font, at: 7, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        XCTAssertNotNil(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(plain)))
    }

    func testPoisonRemainsTerminalAcrossReload() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        var policy = DocumentFailurePolicy(file: path)
        policy.record(Data(repeating: 7, count: 32))
        XCTAssertTrue(policy.contains(Data(repeating: 7, count: 32)))
        XCTAssertFalse(policy.contains(Data(repeating: 8, count: 32)))
        XCTAssertTrue(DocumentFailurePolicy(file: path).contains(Data(repeating: 7, count: 32)))
    }
}
