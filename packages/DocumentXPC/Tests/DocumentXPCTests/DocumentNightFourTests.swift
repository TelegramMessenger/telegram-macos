import AppKit
import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNightFourTests: XCTestCase {
    func testUnmatchedTrailingMarkdownIsSafeInService() throws {
        for source in ["hello*", "😀*", "*", "hello**", "**hello*"] {
            let result = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false))
            XCTAssertEqual(result.text, source)
        }
    }

    @available(macOS 12.0, *)
    func testFormulaMetricsSurviveWireAndReaderPresentation() throws {
        let prepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data("A \\(x_2\\) formula.".utf8)))
        let roundtrip = try XCTUnwrap(DocumentWire.decode(DocumentPreparedMarkdown.self, data: DocumentWire.encode(prepared)))
        let formula = try XCTUnwrap(roundtrip.formulas.first)
        let raster = try XCTUnwrap(formula.raster)
        XCTAssertGreaterThan(raster.descent, 0)
        let light = try XCTUnwrap(raster.presentation(fontSize: 16, color: .black))
        let dark = try XCTUnwrap(raster.presentation(fontSize: 24, color: .white))
        XCTAssertEqual(dark.size.width / light.size.width, 1.5, accuracy: 0.0001)
        XCTAssertEqual(dark.ascent / light.ascent, 1.5, accuracy: 0.0001)
        XCTAssertEqual(dark.descent / light.descent, 1.5, accuracy: 0.0001)
        let a = try XCTUnwrap(DocumentImagePreview(image: light.image, size: light.size))
        let b = try XCTUnwrap(DocumentImagePreview(image: dark.image, size: dark.size))
        XCTAssertNotEqual(a.data, b.data)
        XCTAssertEqual(a.data.enumerated().filter { $0.offset % 4 == 3 }.map(\.element), b.data.enumerated().filter { $0.offset % 4 == 3 }.map(\.element))
    }
}
