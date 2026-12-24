import Colors
import AppKit
import DocumentXPC
import PDFKit
import PlatformMac
import XCTest
@testable import InstantPageRendering

final class DocumentPreviewTests: XCTestCase {
    func testRichRunsMatchPasteboardTypographyWithGaps() throws {
        let value = DocumentAttributedText(text: "😀 bold link", runs: [
            .init(location: 3, length: 4, fontSize: 18, bold: true, italic: true, underline: 9, foreground: [1, 0, 0, 1], alignment: NSTextAlignment.center.rawValue),
            .init(location: 8, length: 4, strikethrough: 2, background: [0, 1, 0, 1], link: "https://example.org")
        ])
        let label = try XCTUnwrap(DocumentPreviewRenderer.label(.rich(value)))
        let expected = NSMutableAttributedString(string: value.text)
        let manager = NSFontManager.shared
        let bold = manager.convert(NSFont.systemFont(ofSize: 18), toHaveTrait: .boldFontMask)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        expected.setAttributes([.font: manager.convert(bold, toHaveTrait: .italicFontMask), .underlineStyle: 9,
                                .foregroundColor: PlatformColor(red: 1, green: 0, blue: 0, alpha: 1).nsColor, .paragraphStyle: paragraph], range: NSRange(3..<7))
        expected.setAttributes([.strikethroughStyle: 2, .backgroundColor: PlatformColor(red: 0, green: 1, blue: 0, alpha: 1).nsColor,
                                .link: "https://example.org"], range: NSRange(8..<12))
        XCTAssertEqual(label.bridged, expected)
        try compareRaster(.rich(value), expected)
        XCTAssertNil(DocumentPreviewRenderer.label(.rich(.init(text: value.text, runs: [.init(location: 1, length: 1)]))))
    }

    func testMarkdownMatchesNativeAttributes() throws {
        let markdown = DocumentInlineMarkdown(text: "😀 a b c d e", entities: [
            .init(range: 3..<4, type: .Bold), .init(range: 5..<6, type: .Italic), .init(range: 7..<8, type: .Code),
            .init(range: 9..<10, type: .Strikethrough), .init(range: 11..<12, type: .TextUrl(url: "https://example.org"))
        ], wantsPage: false)
        let font = NSFont.systemFont(ofSize: 14)
        let expected = NSMutableAttributedString(string: markdown.text, attributes: [.font: font])
        expected.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 14), range: NSRange(3..<4))
        expected.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask), range: NSRange(5..<6))
        expected.addAttribute(.font, value: try XCTUnwrap(NSFont.userFixedPitchFont(ofSize: 14)), range: NSRange(7..<8))
        expected.addAttribute(.strikethroughStyle, value: 1, range: NSRange(9..<10))
        expected.addAttribute(.link, value: "https://example.org", range: NSRange(11..<12))
        XCTAssertEqual(DocumentPreviewRenderer.label(.markdown(markdown))?.bridged, expected)
        try compareRaster(.markdown(markdown), expected)
    }

    private func compareRaster(_ content: DocumentFilePreview.Text, _ reference: NSAttributedString) throws {
        let size = CGSize(width: 144, height: 96)
        let actual = try XCTUnwrap(DocumentPreviewRenderer.raster(content, size: size)?.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: 144, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(PlatformColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        reference.draw(with: CGRect(x: 16, y: 16, width: 112, height: 64), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        let expected = try XCTUnwrap(context.makeImage())
        XCTAssertEqual(try XCTUnwrap(actual.dataProvider?.data) as Data, try XCTUnwrap(expected.dataProvider?.data) as Data)
    }

    func testCompleteTextPreviewIncludesTailOnLaterPages() throws {
        let input = DocumentInlineMarkdown(text: String(repeating: "Received line with formatting.\n", count: 1000) + "DOCUMENT TAIL", entities: [], wantsPage: false)
        let data = try XCTUnwrap(DocumentPreviewRenderer.pdf(.markdown(input)))
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(document.pageCount, 1)
        XCTAssertTrue(try XCTUnwrap(document.string).contains("DOCUMENT TAIL"))
        XCTAssertTrue(try XCTUnwrap(document.page(at: document.pageCount - 1)?.string).contains("DOCUMENT TAIL"))
    }

    func testCompleteTextPreviewRejectsOverflowWithoutTruncation() {
        XCTAssertNil(DocumentPreviewRenderer.pdf(.markdown(.init(text: String(repeating: "x", count: 400_001), entities: [], wantsPage: false))))
    }
}
