import DocumentRecords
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

    func testSpacesAndReferencesKeepTheirPlacesAmongLetters() throws {
        let texts = [
            "a  b \n\t c\u{0C}d": "a b c d", "<p> ё  <b> 👍 </b> й</p>": "ё 👍 й\n", "a\u{A0} \u{A0}b\u{2028}c": "a\u{A0} \u{A0}b\u{2028}c",
            "<pre>a  b\n\tё</pre>": "a  b\n\tё\n", "a&#32;&#32;b&Tab;": "a b&Tab;", "x &lt; y &amp;&amp; z": "x < y && z", "1 < 2 & 3 <4": "1 < 2 & 3 <4",
            "&thetasym;&Alpha;&notit;&not;&copyx": "ϑΑ&notit;¬©x", "&unknown;&#x1F44D;&#0;&#150;": "&unknown;👍\u{FFFD}–", "e\u{301}&#x301;<i>\u{301}</i>": "e\u{301}\u{301}\u{301}",
            "<TABLE><Tr><tD>1<td>ж</TABLE>z": "1\tж\nz", "a<!-- > -- -->b<?x?>c<script>ж<b></SCRIPT >d": "abcd",
        ]
        for (html, text) in texts {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: false), html)
            XCTAssertEqual(Array(value.text.unicodeScalars), Array(text.unicodeScalars), html)
            XCTAssertEqual(value.runs.reduce(0) { $0 + $1.length }, value.text.utf16.count, html)
        }
    }

    func testStylesAndLinksAreReadFromAttributes() throws {
        func runs(_ html: String) throws -> [DocumentTextRun] { try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: false), html).runs }
        for css in ["font-weight:bold", " FONT-WEIGHT : 700", "color:red;\tfont-weight:600!important", "\u{A0}font-weight:bolder"] {
            XCTAssertEqual(try runs("<span STYLE='\(css)'>ж</span>").map(\.bold), [true], css)
        }
        XCTAssertEqual(try runs("<span style=\"\u{301}font-weight:bold\">ж</span>").map(\.bold), [false])
        XCTAssertEqual(try runs("<a title='>' HREF=\"http://e.com/ж?a=1&amp;b&copy=2&lt;\">x</a>").map(\.link), ["http://e.com/ж?a=1&b&copy=2<"])
    }

    func testTheLengthOfAnAttributeIsCountedInCharactersNotBytes() throws {
        for unit in ["a", "ж", "👍"] {
            for (count, isKept) in [(8_192, true), (8_193, false)] {
                let html = "<b title=\"\(String(repeating: unit, count: count))\" style=\"font-style:italic\">x</b>"
                let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: false))
                XCTAssertEqual(value.runs.map(\.italic), [isKept], "\(unit) \(count)")
            }
        }
    }
}
