import AppKit
import XCTest
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer
@testable import DocumentTextCore

final class DocumentNightThreeTests: XCTestCase {
    func testFormulaRasterPresentationTintsPremultipliedPixels() throws {
        let preview = DocumentImagePreview(data: Data([0, 0, 0, 128]), width: 1, height: 1, size: CGSize(width: 1, height: 1))
        let raster = DocumentFormulaRaster(image: preview, fontSize: 20, ascent: 1, descent: 0)
        let value = try XCTUnwrap(raster.presentation(fontSize: 20, color: DocumentFormulaColor(red: 1, green: 0.5, blue: 0, alpha: 0.5)))
        XCTAssertEqual([UInt8](value.image.data), [64, 32, 0, 64])
        XCTAssertNil(raster.presentation(fontSize: 20, color: DocumentFormulaColor(red: 1, green: 0.5, blue: 0, alpha: 1.1)))
    }

    func testInlineMarkdownFencesTrailingMarkersAndAssistantChatLinks() throws {
        XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data("```swift\nunfinished".utf8), arriving: false, display: false)?.text, "```swift\nunfinished")
        let complete = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("**bold** [web](https://example.org)".utf8), arriving: false, display: false))
        XCTAssertEqual(complete.text, "bold web")
        XCTAssertEqual(complete.entities.map(\.type), [.Bold, .TextUrl(url: "https://example.org")])
        for source in ["hello*", "😀*", "*", "hello**", "**hello*"] {
            XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false)?.text, source)
        }
        for (id, target) in [(Int64(42), "tg://openmessage?user_id=42"), ((1 << 32) | 4001, "tg://openmessage?chat_id=4001"), ((2 << 32) | 777, "tg://privatepost?channel=777")] {
            for (suffix, translated) in [("", ""), ("&message=7", id >> 32 == 2 ? "&post=7" : "&message_id=7")] {
                let written = "tg://chat?id=\(id)" + suffix
                for source in ["[Test](\(written))", written] {
                    XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false)?.entities.map(\.type), [.TextUrl(url: target + translated)])
                }
            }
        }
        for target in ["tg://chat?id=0", "tg://chat?id=abc", "tg://chat?id=42&message=0", "tg://chat?id=42&message=2147483648", "tg://chat?id=12884901893", "tg://chat?id=42&post=7"] {
            let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("[Test](\(target))".utf8), arriving: false))
            XCTAssertEqual(parsed.text, "Test"); XCTAssertTrue(parsed.entities.isEmpty, target)
        }
        XCTAssertTrue(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("[Test](tg://chat?id=42 now".utf8), arriving: true)).entities.isEmpty)
    }

    @available(macOS 12.0, *)
    func testPreparedFormulaMetricsAndSVGScalingPreservePixels() throws {
        let prepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data("A \\(x^2\\) formula.".utf8)))
        let image = try XCTUnwrap(prepared.formulas.first?.image)
        XCTAssertTrue(image.isValid); XCTAssertGreaterThan(image.width, 1)
        let encoded = try XCTUnwrap(DocumentWire.encode(prepared))
        XCTAssertTrue(encoded.starts(with: Data("DOCMDPR2".utf8)))
        XCTAssertEqual(DocumentWire.decode(DocumentPreparedMarkdown.self, data: encoded)?.formulas.first?.image?.data, image.data)

        let metricPrepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data("A \\(x_2\\) formula.".utf8)))
        let raster = try XCTUnwrap(DocumentWire.decode(DocumentPreparedMarkdown.self, data: DocumentWire.encode(metricPrepared))?.formulas.first?.raster)
        XCTAssertGreaterThan(raster.descent, 0)
        let light = try XCTUnwrap(raster.presentation(fontSize: 16, color: DocumentFormulaColor(red: 0, green: 0, blue: 0, alpha: 1)))
        let dark = try XCTUnwrap(raster.presentation(fontSize: 24, color: DocumentFormulaColor(red: 1, green: 1, blue: 1, alpha: 1)))
        XCTAssertEqual(dark.width / light.width, 1.5, accuracy: 0.0001)
        XCTAssertEqual(dark.ascent / light.ascent, 1.5, accuracy: 0.0001)
        XCTAssertEqual(dark.descent / light.descent, 1.5, accuracy: 0.0001)
        XCTAssertNotEqual(light.image.data, dark.image.data)
        XCTAssertEqual(light.image.data.enumerated().filter { $0.offset % 4 == 3 }.map(\.element), dark.image.data.enumerated().filter { $0.offset % 4 == 3 }.map(\.element))

        let square = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\"><rect width=\"64\" height=\"64\"/></svg>".utf8)
        for scale: CGFloat in [1, 2] {
            let decoded = try XCTUnwrap(DocumentWire.decode(DocumentWallpaperInput.self, data: DocumentWire.encode(DocumentWallpaperInput(data: square, size: CGSize(width: 64, height: 64), pattern: nil, render: true, scale: scale))))
            let preview = try XCTUnwrap(DocumentParser.wallpaperSVG(decoded)?.image)
            XCTAssertEqual([preview.width, preview.height], [Int(64 * scale), Int(64 * scale)])
            XCTAssertEqual(preview.size, CGSize(width: 64, height: 64))
        }
        let wide = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"800\" height=\"100\"><rect width=\"400\" height=\"100\" fill=\"red\"/><rect x=\"400\" width=\"400\" height=\"100\" fill=\"blue\"/></svg>".utf8)
        let source = try XCTUnwrap(NSImage(data: wide)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let result = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: wide, page: 0, includeText: false))
        XCTAssertEqual(result.1.width * source.height, source.width * result.1.height)
        XCTAssertEqual(DocumentImagePreview(image: result.1, size: CGSize(width: result.1.width, height: result.1.height))?.data, DocumentImagePreview(image: source, size: CGSize(width: source.width, height: source.height))?.data)
    }
}
