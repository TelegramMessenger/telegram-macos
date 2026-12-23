import DocumentTextCore
import XCTest

final class DocumentPortableHTMLTests: XCTestCase {
    func testSpaceBeforeLinkKeepsItsOwnStyle() throws {
        let html = "Hello 😀 <a href=\"https://example.org\"><b>Привет</b></a><img src=\"https://example.org/x.png\">!"
        for sanitized in [false, true] {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: sanitized))
            XCTAssertEqual(value.text, "Hello 😀 Привет!")
            XCTAssertTrue(value.runs.allSatisfy { $0.fontName == nil && $0.fontSize == nil && $0.attachment == nil })
            if sanitized { XCTAssertTrue(value.isSanitized) }
            let link = try XCTUnwrap(value.runs.first { $0.link != nil })
            XCTAssertTrue(link.bold)
            XCTAssertEqual(NSRange(location: link.location, length: link.length), (value.text as NSString).range(of: "Привет"))
        }
    }
}
