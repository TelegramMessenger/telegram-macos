import AppKit
import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentRoundFiveTests: XCTestCase {
    private let lockdown = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")

    func testFaviconPreservesNativeColoursAndUncroppedDimensions() throws {
        let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"800\" height=\"100\"><rect width=\"400\" height=\"100\" fill=\"red\"/><rect x=\"400\" width=\"400\" height=\"100\" fill=\"blue\"/></svg>".utf8)
        let original = try XCTUnwrap(NSImage(data: data))
        let image = try XCTUnwrap(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let expected = try XCTUnwrap(DocumentImagePreview(image: image, size: original.size))
        for scale: CGFloat in [1, 2] {
            let value = try XCTUnwrap(DocumentParser.renderFavicon(.init(data: data, size: CGSize(width: 32, height: 32), scale: scale, allowSVG: true)))
            XCTAssertEqual(value.size, original.size)
            XCTAssertEqual(value.width, image.width)
            XCTAssertEqual(value.height, image.height)
            XCTAssertEqual(value.width * 100, value.height * 800)
            XCTAssertEqual(value.data, expected.data)
            XCTAssertTrue(stride(from: 0, to: value.data.count - 3, by: 4).contains { value.data[$0] > 200 && value.data[$0 + 2] < 30 })
            XCTAssertTrue(stride(from: 0, to: value.data.count - 3, by: 4).contains { value.data[$0] < 30 && value.data[$0 + 2] > 200 })
        }
    }

    func testLockdownRejectsExpansionWhilePreprocessing() {
        let labels = DocumentMarkdownLockdown(imageWithAlt: String(repeating: "x", count: 4096), image: "")
        XCTAssertNil(DocumentLockdownMarkdown.sanitize(String(repeating: "![a](https://example.org) ", count: 100), labels: labels))
    }

    func testLockdownTransformsLinksAndImagesOnlyInsideHelper() throws {
        let input = "[Example](https://www.example.org) ![Cat](https://images.org/cat.png) ![](https://images.org/a) <img src='https://evil.org'> [Unsafe](file:///tmp/a)"
        let result = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(input.utf8), arriving: false, lockdown: lockdown))
        XCTAssertEqual(result.text, "Example (example.org) Cat (image from images.org) (image from images.org)  Unsafe")
        XCTAssertTrue(result.entities.isEmpty)
        XCTAssertFalse(result.wantsPage)
        XCTAssertTrue(result.isValid)
    }

    func testLockdownBoundsInputBeforePreprocessingAndRetainsPlainBracketStorm() throws {
        let input = String(repeating: "[", count: 10_000)
        let result = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(input.utf8), arriving: false, lockdown: lockdown))
        XCTAssertEqual(result.text, input)
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(String(repeating: "[", count: 400_001).utf8), arriving: false, lockdown: lockdown))
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data("valid".utf8), arriving: false, lockdown: .init(imageWithAlt: String(repeating: "x", count: 4097), image: "")))
    }

    func testLockdownLocalizedSubstitutionsAreLiteralAndNoLinksSurvive() throws {
        let input = "![{host} [Join](tg://login)](https://images.org/a) [Site](https://www.example.org)"
        let result = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(input.utf8), arriving: false, lockdown: lockdown))
        XCTAssertFalse(result.entities.contains { if case .TextUrl = $0.type { return true }; return false })
        XCTAssertFalse(result.wantsPage)
    }
}
