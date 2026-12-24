import Foundation
import XCTest
@testable import InputView
#if canImport(ChatInputText)
@testable import ChatInputText
#endif

final class SpokenTextTests: XCTestCase {
    func testEmbeddedIconsAreNotSpoken() {
        let string = NSMutableAttributedString(string: "🤡 Durov")
        string.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        XCTAssertEqual(SpokenText.spokenText(string), "Durov")
        let iconOnly = NSMutableAttributedString(string: "🤡")
        iconOnly.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSRange(location: 0, length: iconOnly.length))
        XCTAssertEqual(SpokenText.spokenText(iconOnly), "")
        XCTAssertEqual(SpokenText.spokenText(NSAttributedString(string: "🤡 party")), "🤡 party", "a real emoji typed as text stays spoken")
    }

    func testEmbeddedIconsWithSpokenTextAreSpoken() {
        let string = NSMutableAttributedString(string: "Balance\n🤡\u{2009}82,984")
        let icon = NSMakeRange(("Balance\n" as NSString).length, ("🤡" as NSString).length)
        string.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: icon)
        string.addAttribute(SpokenText.spokenTextAttribute, value: "Stars", range: icon)
        XCTAssertEqual(SpokenText.spokenText(string), "Balance\nStars 82,984")
        let glued = NSMutableAttributedString(string: "🤡100")
        glued.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        glued.addAttribute(SpokenText.spokenTextAttribute, value: "Stars", range: NSMakeRange(0, ("🤡" as NSString).length))
        XCTAssertEqual(SpokenText.spokenText(glued), "Stars 100")
        let named = NSMutableAttributedString(string: "🤡 100 Stars")
        named.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        named.addAttribute(SpokenText.spokenTextAttribute, value: "Stars", range: NSMakeRange(0, ("🤡" as NSString).length))
        XCTAssertEqual(SpokenText.spokenText(named), "100 Stars")
        let inline = NSMutableAttributedString(string: "1612 🤡 for sale")
        inline.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(5, ("🤡" as NSString).length))
        XCTAssertEqual(SpokenText.spokenText(inline), "1612 for sale")
    }

    func testOnlyTheEndsOfPlainTextAreTrimmed() {
        for (text, spoken) in [("", ""), (" \r\n\u{2028}\u{3000}", ""), ("\t a  \u{2009} \n  b\u{A0}\n", "a  \u{2009} \n  b"), ("\u{301} a\0 ", "\u{301} a\0"), ("a\u{200D} ", "a\u{200D}")] {
            assertSame(SpokenText.spokenText(text, embedded: []), spoken)
            assertSame(SpokenText.spokenText(text, embedded: [(NSRange(location: 40, length: 1), "Stars")]), spoken)
        }
    }

    func testSpacesAroundEmbeddedIconsAreJoined() {
        for (text, spoken) in [
            ("a *b", "a b"), ("a * b", "a b"), ("a\u{2009}*b", "a\u{2009}b"), ("a\u{2009}*\u{202F}b", "a b"), ("a\u{200A}\u{200A}*b", "a b"), ("a\u{A0}*\u{A0}b", "a\u{A0}\u{A0}b"),
            ("a *\n b", "a\nb"), ("a \n* \n b", "a\n\nb"), ("a*\u{2009}\n\u{2009}b", "a\u{2009}\n\u{2009}b"), ("a*\u{2009}\u{2009}\n b", "a\nb"),
            ("a *\r\n b", "a \r\nb"), ("a *\u{2028} b", "a \u{2028} b"), ("*  a  b  ", "a b"), ("*", ""), (" * \n ", ""), ("a * \u{301}b", "a \u{301}b"), ("a*\0 \0", "a\0 \0"),
        ] {
            assertSame(SpokenText.spokenText(text, embedded: [((text as NSString).range(of: "*"), nil)]), spoken)
        }
    }

    func testEmbeddedRangesCountUTF16Units() {
        let clown = NSRange(location: 1, length: 2)
        assertSame(SpokenText.spokenText("a🤡\u{FE0F}b", embedded: [(clown, nil)]), "a\u{FE0F}b")
        assertSame(SpokenText.spokenText("a🤡\u{200D}🤡b", embedded: [(clown, "Stars")]), "a Stars \u{200D}🤡b")
        assertSame(SpokenText.spokenText("🤡🤡 1", embedded: [(NSRange(location: 0, length: 2), "Stars"), (NSRange(location: 2, length: 2), "TON")]), "Stars TON 1")
        assertSame(SpokenText.spokenText("🤡🤡 1", embedded: [(NSRange(location: 2, length: 2), "TON"), (NSRange(location: 0, length: 2), "Stars")]), "Stars TON 1")
        assertSame(SpokenText.spokenText("🤡 1 stars", embedded: [(NSRange(location: 0, length: 2), "Stars"), (NSRange(location: 9, length: 1), nil)]), "1 star")
        assertSame(SpokenText.spokenText("ab", embedded: [(NSRange(location: 1, length: 1), nil), (NSRange(location: 1, length: 2), nil)]), "a")
    }

    private func assertSame(_ text: String, _ expected: String, line: UInt = #line) {
        XCTAssertEqual(Array(text.unicodeScalars), Array(expected.unicodeScalars), line: line)
    }
}
