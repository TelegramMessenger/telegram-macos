import DocumentRecords
import XCTest

final class DocumentFilePreviewPolicyTests: XCTestCase {
    func testRequiresIsolation() {
        for ext in ["svg", "SVG", "rtf", "rtfd", "md", "markdown"] {
            XCTAssertTrue(DocumentFilePreviewPolicy.requiresIsolation(extension: ext), ext)
        }
        for ext in ["", "png", "jpg", "txt", "pdf"] {
            XCTAssertFalse(DocumentFilePreviewPolicy.requiresIsolation(extension: ext), ext)
        }
    }

    func testFormatFromExtensionAndMimeType() {
        XCTAssertEqual(DocumentFilePreviewPolicy.format(extension: "SVG", mimeType: "image/png"), "svg")
        XCTAssertEqual(DocumentFilePreviewPolicy.format(extension: "", mimeType: "text/markdown; charset=utf-8"), "md")
        XCTAssertEqual(DocumentFilePreviewPolicy.format(extension: "txt", mimeType: "APPLICATION/RTF"), "rtf")
        XCTAssertEqual(DocumentFilePreviewPolicy.format(extension: "png", mimeType: "image/svg+xml"), "svg")
        XCTAssertEqual(DocumentFilePreviewPolicy.format(extension: "", mimeType: "application/rtfd"), "rtfd")
        XCTAssertEqual(DocumentFilePreviewPolicy.format(extension: "", mimeType: " text/x-markdown ; charset=utf-8 "), "md")
        XCTAssertNil(DocumentFilePreviewPolicy.format(extension: "png", mimeType: "image/png"))
        XCTAssertNil(DocumentFilePreviewPolicy.format(extension: "", mimeType: nil))
    }

    func testImageBoundsValidation() {
        XCTAssertTrue(DocumentFilePreviewPolicy.isValidImageBounds(width: 1, height: 1))
        XCTAssertTrue(DocumentFilePreviewPolicy.isValidImageBounds(width: 2048, height: 1024))
        XCTAssertFalse(DocumentFilePreviewPolicy.isValidImageBounds(width: 0.5, height: 100))
        XCTAssertFalse(DocumentFilePreviewPolicy.isValidImageBounds(width: 2049, height: 100))
        XCTAssertFalse(DocumentFilePreviewPolicy.isValidImageBounds(width: .nan, height: 100))
        XCTAssertFalse(DocumentFilePreviewPolicy.isValidImageBounds(width: 100, height: .infinity))
    }
}
