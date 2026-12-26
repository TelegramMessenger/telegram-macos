import PlatformServices
import XCTest
import AppKit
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

    func testTruncatedReceivedPDFAndFollowingPageThroughTheService() throws {
        let service = DocumentService.headless()
        let client = DocumentClient(poisonFile: try makeTempPoisonFile()) { service }
        let pdf = Data(DocumentServiceWarmup.pdfSample.utf8)
        let truncated: DocumentPDFPage? = awaitCallback { client.renderReceivedPDFPreview(data: pdf.prefix(8), completion: $0) }
        XCTAssertNil(truncated)
        let page: DocumentPDFPage? = awaitCallback { client.renderReceivedPDFPreview(data: pdf, completion: $0) }
        XCTAssertEqual(page?.pageCount, 1)
    }

    func testMalformedPDFAndRTFAreRejected() {
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: Data("not a PDF".utf8), page: 0))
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
        let policy = FailureLedger(file: path)
        policy.record(Data(repeating: 7, count: 32))
        XCTAssertTrue(policy.contains(Data(repeating: 7, count: 32)))
        XCTAssertFalse(policy.contains(Data(repeating: 8, count: 32)))
        XCTAssertTrue(FailureLedger(file: path).contains(Data(repeating: 7, count: 32)))
    }

    func testSixKDisplayedImageRetainsFullResolutionRecognition() {
        XCTAssertTrue(DocumentLimits.validPixels(width: 6000, height: 3375, bytesPerRow: 24000))
        XCTAssertGreaterThanOrEqual(DocumentLimits.maximumPendingBytes, 6000 * 3375 * 4)
    }

    func testValidationCannotBeForgedInCodableInput() throws {
        let json = Data(#"{"text":"🦆","runs":[{"location":0,"length":1,"bold":false,"italic":false,"monospaced":false}],"isValid":true}"#.utf8)
        let value = try JSONDecoder().decode(DocumentAttributedText.self, from: json)
        XCTAssertFalse(value.isValid)
        XCTAssertNil(value.makeAttributedString())
        XCTAssertNil(DocumentWire.encode(value))
    }

    func testValidationKeepsValueSemanticsAfterCallerMutatesRuns() throws {
        var runs = [DocumentTextRun(location: 0, length: 2, foreground: [0.2, 0.3, 0.4, 1])]
        let value = DocumentAttributedText(text: "🦆", runs: runs)
        runs[0].foreground = [Double.nan]
        XCTAssertTrue(value.isValid)
        XCTAssertFalse(DocumentAttributedText(text: "🦆", runs: runs).isValid)
        let roundTrip = try JSONDecoder().decode(DocumentAttributedText.self, from: JSONEncoder().encode(value))
        XCTAssertTrue(roundTrip.isValid)
        XCTAssertEqual(roundTrip.runs[0].foreground, value.runs[0].foreground)
        XCTAssertNotNil(roundTrip.makeAttributedString())
    }

    func testTextRebuildPreservesAdjacentRunsGapsAttachmentsAndRejectsOverlaps() throws {
        let styled = DocumentAttributedText(text: "bold italic linked", runs: [
            .init(location: 0, length: 5, fontName: "Helvetica", fontSize: 15, bold: true, foreground: [0.1, 0.2, 0.3, 1], alignment: NSTextAlignment.center.rawValue),
            .init(location: 5, length: 7, fontName: "Helvetica", fontSize: 11, italic: true, underline: 1, background: [0.7, 0.6, 0.5, 0.4], alignment: NSTextAlignment.right.rawValue),
            .init(location: 12, length: 6, strikethrough: 2, link: "https://telegram.org/")
        ])
        let rebuilt = try XCTUnwrap(styled.makeAttributedString())
        XCTAssertEqual(rebuilt.string, styled.text)
        let first = rebuilt.attributes(at: 0, effectiveRange: nil)
        XCTAssertTrue(try XCTUnwrap(first[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertEqual((first[.font] as? NSFont)?.pointSize, 15)
        XCTAssertEqual((first[.foregroundColor] as? NSColor)?.cgColor, NSColor(deviceRed: 0.1, green: 0.2, blue: 0.3, alpha: 1).cgColor)
        XCTAssertEqual((first[.paragraphStyle] as? NSParagraphStyle)?.alignment, .center)
        let second = rebuilt.attributes(at: 5, effectiveRange: nil)
        XCTAssertTrue(try XCTUnwrap(second[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.italic))
        XCTAssertEqual(second[.underlineStyle] as? Int, 1)
        XCTAssertEqual((second[.backgroundColor] as? NSColor)?.cgColor, NSColor(deviceRed: 0.7, green: 0.6, blue: 0.5, alpha: 0.4).cgColor)
        XCTAssertEqual((second[.paragraphStyle] as? NSParagraphStyle)?.alignment, .right)
        XCTAssertNil(second[.foregroundColor])
        let third = rebuilt.attributes(at: 12, effectiveRange: nil)
        XCTAssertEqual(third[.strikethroughStyle] as? Int, 2)
        XCTAssertEqual(third[.link] as? String, "https://telegram.org/")
        XCTAssertNil(third[.font])

        let gapped = try XCTUnwrap(DocumentAttributedText(text: "a b c d", runs: [.init(location: 0, length: 1, underline: 1), .init(location: 2, length: 1), .init(location: 6, length: 1, link: "tg://resolve?domain=telegram")]).makeAttributedString())
        for index in 1 ... 5 { XCTAssertTrue(gapped.attributes(at: index, effectiveRange: nil).isEmpty) }
        XCTAssertEqual(gapped.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
        XCTAssertEqual(gapped.attribute(.link, at: 6, effectiveRange: nil) as? String, "tg://resolve?domain=telegram")
        XCTAssertEqual(DocumentAttributedText(text: "", runs: []).makeAttributedString()?.string, "")

        let bytes = Data([0, 255, 1, 42])
        let withAttachment = try XCTUnwrap(DocumentAttributedText(text: "a\u{fffc}b", runs: [.init(location: 0, length: 1, foreground: [1, 0, 0, 1]), .init(location: 1, length: 1, attachment: .init(data: bytes, filename: "opaque.bin")), .init(location: 2, length: 1, bold: true)]).makeAttributedString())
        let attachment = try XCTUnwrap(withAttachment.attribute(.attachment, at: 1, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.fileWrapper?.regularFileContents, bytes)
        XCTAssertEqual(attachment.fileWrapper?.preferredFilename, "opaque.bin")
        XCTAssertNil(attachment.attachmentCell)
        XCTAssertNil(withAttachment.attribute(.foregroundColor, at: 1, effectiveRange: nil))
        XCTAssertNil(withAttachment.attribute(.attachment, at: 2, effectiveRange: nil))

        let overlap = DocumentAttributedText(text: "abcd", runs: [.init(location: 0, length: 3), .init(location: 2, length: 2, bold: true)])
        XCTAssertFalse(overlap.isValid)
        XCTAssertNil(overlap.makeAttributedString())
    }
}
