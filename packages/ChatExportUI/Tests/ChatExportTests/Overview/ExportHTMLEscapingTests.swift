import XCTest
@testable import ChatExport

final class ExportHTMLEscapingTests: XCTestCase {
    private static let script: [Unicode.Scalar: String] = ["\\": "\\\\", "'": "\\'", "\n": "\\n", "\u{2028}": "\\u2028", "\u{2029}": "\\u2029"]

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

    func testMarksOutsideASCIIAreToldFromTheirNeighbours() {
        XCTAssertEqual(ExportHTMLAssets.escape("—\u{2027}\u{2028}…\u{2029}\u{202A}'\\", Self.script), "—\u{2027}\\u2028…\\u2029\u{202A}\\'\\\\")
    }

    func testRandomTextGivesTheAnswerOfAReplacementPerScalar() {
        let parts = ["&", "<", ">", "\"", "'", "\\", "\n", "\r", "\r\n", "a", "Hello ", "Привет ", "и\u{306}", "\u{301}", "\u{2027}", "\u{2028}", "\u{2029}", "👨‍👩‍👧", "🇺🇿", "\u{0}", "中", "\u{10FFFF}"]
        for _ in 0 ..< 3_000 {
            let text = (0 ..< Int.random(in: 0 ... 14)).map { _ in parts.randomElement() ?? "" }.joined()
            let expected = text.unicodeScalars.map { Self.script[$0] ?? String($0) }.joined()
            XCTAssertEqual(Array(ExportHTMLAssets.escape(text, Self.script).utf8), Array(expected.utf8), text.debugDescription)
        }
    }
}
