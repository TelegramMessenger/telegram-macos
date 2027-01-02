import HTMLBubblePolicy
import XCTest

final class HTMLPreviewTests: XCTestCase {
    func testPreviewDecodesTextAndFlags() {
        let empty = HTMLPreview("")
        XCTAssertFalse(empty.isWidget)
        XCTAssertEqual(empty.plainText, "")
        let html = "<!--prelude--><style>.sample { display: none }</style><div CLASS='open widget' data-width=320 data-height='210' data-morph>First &amp; <b>second</b></div>"
        let preview = HTMLPreview(html)
        XCTAssertTrue(preview.isWidget)
        XCTAssertEqual(preview.plainText, "First & second")
        XCTAssertFalse(preview.containsBodyTag)
        let body = HTMLPreview("<body class='widget'>")
        XCTAssertTrue(body.isWidget)
        XCTAssertTrue(body.containsBodyTag)
    }

    func testOnlyTheFirstFourMegabytesAreRead() {
        let limit = 4 * 1024 * 1024
        let page = HTMLPreview(String(repeating: "x", count: limit - 1) + "🐈<BODY>")
        XCTAssertTrue(page.containsBodyTag)
        XCTAssertTrue(page.plainText.hasSuffix("�"))
        XCTAssertFalse(page.isWidget)
        let comment = "<!--" + String(repeating: "x", count: limit - 11) + "-->"
        XCTAssertEqual(HTMLPreview(comment + "text and more").plainText, "text")
    }
}
