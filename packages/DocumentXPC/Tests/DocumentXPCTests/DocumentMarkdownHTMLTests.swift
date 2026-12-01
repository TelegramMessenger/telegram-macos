import Foundation
import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentMarkdownHTMLTests: XCTestCase {
    private let source = """
    # Title

    <!-- [cover: a Mac in a glass box] -->

    Text with <b>inline</b> tags and **bold**.

    <div>
    block html
    </div>

    Last paragraph.
    """

    func testHTMLCommentsAndBlocksDoNotRejectTheWholeDocument() throws {
        guard #available(macOS 12.0, *) else { return }
        let markdown = try XCTUnwrap(DocumentParser.importMarkdown(data: Data(source.utf8), sanitized: true))
        XCTAssertTrue(markdown.isValid)
        XCTAssertTrue(markdown.isSanitized)
        XCTAssertFalse(markdown.text.contains("<!--"))
        XCTAssertFalse(markdown.text.contains("<div>"))
        XCTAssertTrue(markdown.text.contains("Title"))
        XCTAssertTrue(markdown.text.contains("Last paragraph."))
        XCTAssertTrue(markdown.text.contains("inline"))
        XCTAssertTrue(markdown.runs.allSatisfy { $0.inline <= 0x1ff })
        XCTAssertNotNil(markdown.makeAttributedString(baseURL: nil))
    }

    func testPreparedMarkdownWithHTMLCommentSurvivesTheWire() throws {
        guard #available(macOS 12.0, *) else { return }
        let prepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data(source.utf8)))
        let wire = try XCTUnwrap(DocumentPreparedMarkdownWire.encode(prepared))
        let decoded = try XCTUnwrap(DocumentPreparedMarkdownWire.decode(wire))
        XCTAssertEqual(decoded.markdown.text, prepared.markdown.text)
        XCTAssertNotNil(decoded.markdown.makeAttributedString(baseURL: nil))
    }
}
