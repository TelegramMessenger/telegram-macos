import AppKit
import XCTest
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNightThreeTests: XCTestCase {
    func testOutgoingMarkdownKeepsUnclosedFenceAndParsesCompletedFormatting() throws {
        let open = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("```swift\nunfinished".utf8), arriving: false, display: false))
        XCTAssertEqual(open.text, "```swift\nunfinished")
        let complete = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("**bold** [web](https://example.org)".utf8), arriving: false, display: false))
        XCTAssertEqual(complete.text, "bold web")
        XCTAssertEqual(complete.entities.map(\.type), [.Bold, .TextUrl(url: "https://example.org")])
    }

    @available(macOS 12.0, *)
    func testPreparedFormulaIncludesValidatedPixels() throws {
        let result = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data("A \\(x^2\\) formula.".utf8)))
        let formula = try XCTUnwrap(result.formulas.first)
        let image = try XCTUnwrap(formula.image)
        XCTAssertTrue(image.isValid)
        XCTAssertGreaterThan(image.width, 1)
        let roundtrip = try XCTUnwrap(DocumentWire.decode(DocumentPreparedMarkdown.self, data: DocumentWire.encode(result)))
        XCTAssertEqual(roundtrip.formulas.first?.image?.data, image.data)
        XCTAssertTrue(try XCTUnwrap(DocumentWire.encode(result)).starts(with: Data("DOCMDPR2".utf8)))
    }

    func testWallpaperPixelScaleIsExplicitAndPreservesLogicalSize() throws {
        let bytes = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\"><rect width=\"64\" height=\"64\"/></svg>".utf8)
        for scale: CGFloat in [1, 2] {
            let input = DocumentWallpaperInput(data: bytes, size: CGSize(width: 64, height: 64), pattern: nil, render: true, scale: scale)
            let decoded = try XCTUnwrap(DocumentWire.decode(DocumentWallpaperInput.self, data: DocumentWire.encode(input)))
            let preview = try XCTUnwrap(DocumentParser.wallpaperSVG(decoded)?.image)
            XCTAssertEqual(preview.width, Int(64 * scale))
            XCTAssertEqual(preview.height, Int(64 * scale))
            XCTAssertEqual(preview.size, CGSize(width: 64, height: 64))
        }
    }

    func testSVGDocumentPreservesNativeColoursAndFullAspectRatio() throws {
        let bytes = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"800\" height=\"100\"><rect width=\"400\" height=\"100\" fill=\"red\"/><rect x=\"400\" width=\"400\" height=\"100\" fill=\"blue\"/></svg>".utf8)
        let source = try XCTUnwrap(NSImage(data: bytes)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let result = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: bytes, page: 0, includeText: false))
        XCTAssertEqual(result.1.width * source.height, source.width * result.1.height)
        let expected = try XCTUnwrap(DocumentImagePreview(image: source, size: CGSize(width: source.width, height: source.height)))
        let actual = try XCTUnwrap(DocumentImagePreview(image: result.1, size: CGSize(width: result.1.width, height: result.1.height)))
        XCTAssertEqual(actual.data, expected.data)
        XCTAssertTrue(actual.data.contains(255))
    }

    func testCompleteTextPreviewIncludesTailOnLaterPages() throws {
        let input = NSAttributedString(string: String(repeating: "Received line with formatting.\n", count: 1000) + "DOCUMENT TAIL", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let data = try XCTUnwrap(DocumentFilePreview.pdf(input))
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(document.pageCount, 1)
        XCTAssertTrue(try XCTUnwrap(document.string).contains("DOCUMENT TAIL"))
        XCTAssertTrue(try XCTUnwrap(document.page(at: document.pageCount - 1)?.string).contains("DOCUMENT TAIL"))
    }

    func testCompleteTextPreviewRejectsOverflowWithoutTruncation() {
        XCTAssertNil(DocumentFilePreview.pdf(NSAttributedString(string: String(repeating: "x", count: 400_001))))
    }

    func testAssistantChatLinksTranslateBeforeCrossingBoundary() throws {
        for (id, target) in [(Int64(42), "tg://openmessage?user_id=42"), ((1 << 32) | 4001, "tg://openmessage?chat_id=4001"), ((2 << 32) | 777, "tg://privatepost?channel=777")] {
            for (suffix, translated) in [("", ""), ("&message=7", id >> 32 == 2 ? "&post=7" : "&message_id=7")] {
                let written = "tg://chat?id=\(id)" + suffix
                for source in ["[Test](\(written))", written] {
                    let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false))
                    XCTAssertEqual(parsed.entities.map(\.type), [.TextUrl(url: target + translated)])
                }
            }
        }
    }

    func testInvalidAssistantChatsNeverBecomeClickable() throws {
        for target in ["tg://chat?id=0", "tg://chat?id=abc", "tg://chat?id=42&message=0", "tg://chat?id=42&message=2147483648", "tg://chat?id=12884901893", "tg://chat?id=42&post=7"] {
            let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("[Test](\(target))".utf8), arriving: false))
            XCTAssertEqual(parsed.text, "Test")
            XCTAssertTrue(parsed.entities.isEmpty, target)
        }
    }

    func testUnfinishedAssistantChatTargetIsNotLinked() throws {
        let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("[Test](tg://chat?id=42 now".utf8), arriving: true))
        XCTAssertTrue(parsed.entities.isEmpty)
    }
}
