import XCTest
@testable import ChatExport

final class ExportHTMLEscapingTests: XCTestCase {
    func testOnlyTheMarksOfHTMLChange() {
        let texts = [
            "": "", "Привет": "Привет", "a & b": "a &amp; b", "<й>": "&lt;й&gt;", "&amp;": "&amp;amp;", "\"\u{301}👨‍👩‍👧<": "&quot;\u{301}👨‍👩‍👧&lt;",
            "one\r\ntwo\nthree\rfour\r\r\n": "one<br>two<br>three\rfour\r<br>",
        ]
        for (text, html) in texts {
            XCTAssertEqual(Array(ExportHTMLAssets.escapePlain(text, convertNewlines: true).utf8), Array(html.utf8), text)
        }
        XCTAssertEqual(Array(ExportHTMLAssets.escapePlain("a\r\n<", convertNewlines: false).utf8), Array("a\r\n&lt;".utf8))
    }
}
