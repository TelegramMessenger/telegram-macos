#if !canImport(AppKit)
import DocumentXPC
import Foundation
import PlatformServices
import XCTest
@testable import InstantPageRendering

final class PortableDocumentPreviewTests: XCTestCase {
    private func attributes(_ content: DocumentFilePreview.Text, at index: Int) throws -> [NSAttributedString.Key: Any] {
        try XCTUnwrap(DocumentPreviewRenderer.label(content)).bridged.attributes(at: index, effectiveRange: nil)
    }

    private func font(_ attributes: [NSAttributedString.Key: Any]) -> PlatformPDFFont? {
        (attributes[NSAttributedString.Key("NSFont")] as? PlatformPDFFontValue)?.pdfFont
    }

    func testMarkdownFontsReachThePDFWriter() throws {
        let markdown = DocumentInlineMarkdown(text: "a b c d", entities: [
            .init(range: 2..<3, type: .Bold), .init(range: 4..<5, type: .Italic), .init(range: 6..<7, type: .Code),
        ], wantsPage: false)
        XCTAssertEqual(font(try attributes(.markdown(markdown), at: 0)), PlatformPDFFont(size: 14))
        XCTAssertEqual(font(try attributes(.markdown(markdown), at: 2)), PlatformPDFFont(size: 14, isBold: true))
        XCTAssertEqual(font(try attributes(.markdown(markdown), at: 4)), PlatformPDFFont(size: 14, isItalic: true))
        XCTAssertEqual(font(try attributes(.markdown(markdown), at: 6)), PlatformPDFFont(size: 14, isMonospaced: true))
    }

    func testRichRunsReachThePDFWriter() throws {
        let value = DocumentAttributedText(text: "a bold", runs: [
            .init(location: 2, length: 4, fontName: "Courier", fontSize: 18, bold: true, foreground: [1, 0, 0, 1]),
        ])
        let found = try attributes(.rich(value), at: 2)
        XCTAssertEqual(font(found), PlatformPDFFont(name: "Courier", size: 18, isBold: true, isMonospaced: true))
        XCTAssertEqual((found[NSAttributedString.Key("NSColor")] as? PlatformPDFColorValue)?.pdfColor.components, [1, 0, 0, 1])
    }

    func testParagraphsKeepTheirSideInThePDF() throws {
        for (number, side) in [(0, PlatformPDFAlignment.leading), (1, .center), (2, .trailing)] {
            let value = DocumentAttributedText(text: "a", runs: [.init(location: 0, length: 1, alignment: number)])
            let page = DocumentPreviewRenderer.pageText(try XCTUnwrap(DocumentPreviewRenderer.label(.rich(value))))
            XCTAssertEqual(page.attributes(at: 0, effectiveRange: nil).values.compactMap { $0 as? PlatformPDFAlignment }, [side])
        }
    }

    func testTextThatNeedsShapingGivesNoPDF() {
        XCTAssertNil(DocumentPreviewRenderer.pdf(.markdown(.init(text: "שלום", entities: [], wantsPage: false))))
    }

    func testOverlongTextGivesNoPDF() {
        XCTAssertNil(DocumentPreviewRenderer.pdf(.markdown(.init(text: String(repeating: "x", count: 400_001), entities: [], wantsPage: false))))
    }
}
#endif
