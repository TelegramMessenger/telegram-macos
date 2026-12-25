import XCTest
import Strings

final class KeyboardLayoutTests: XCTestCase {
    func testRussianKeysBecomeLatinAndOtherCharactersStay() {
        let cases: [(String, String)] = [
            ("", ""), ("руддщ", "hello"), ("Ьфкшщ", "mario"), ("hello", "hello"), ("руддщ 42 wor", "hello 42 wor"),
            ("и\u{306}", "q"), ("объём", "j\u{431}\u{44A}\u{451}v"), ("👩🏽‍🔧 кот", "👩🏽‍🔧 rjn")
        ]
        for (text, expected) in cases { XCTAssertEqual(text.typedSpellings, expected == text ? [text] : [text.lowercased(), expected], text) }
    }
}
