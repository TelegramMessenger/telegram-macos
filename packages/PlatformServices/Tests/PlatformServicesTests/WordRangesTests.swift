import Foundation
import XCTest
@testable import PlatformServices

final class WordRangesTests: XCTestCase {
    private func words(_ text: String) -> [String] {
        let units = text as NSString
        return WordBoundaries.words(in: units, NSRange(location: 0, length: units.length)).map { units.substring(with: $0) }
    }

    func testWordsKeepTheirApostrophesAndNumbers() {
        XCTAssertEqual(words("Don't pay 1,000.50, it’s 3.5!"), ["Don't", "pay", "1,000.50", "it’s", "3.5"])
        XCTAssertEqual(words("Привет, как дела?"), ["Привет", "как", "дела"])
        XCTAssertEqual(words("U koʻzlarini yumdi."), ["U", "koʻzlarini", "yumdi"])
        XCTAssertEqual(words(" … -- 👍🏽 "), [])
        XCTAssertEqual(words(""), [])
    }

    func testLanguagesWithoutSpacesAreDivided() {
        XCTAssertEqual(words("ภาษาไทย"), ["ภาษา", "ไทย"])
        XCTAssertEqual(words("得意な料理は何ですか。"), ["得意", "な", "料理", "は", "何", "です", "か"])
        XCTAssertEqual(words("我们学习中文。"), ["我们", "学习", "中文"])
    }

    func testRangesCountUTF16UnitsOfTheWholeText() {
        let text = "👍🏽 one two three" as NSString
        let range = NSRange(location: text.range(of: "two").location, length: 9)
        XCTAssertEqual(WordBoundaries.words(in: text, range), [text.range(of: "two"), text.range(of: "three")])
        XCTAssertEqual(text.wordRanges(in: range), WordBoundaries.words(in: text, range))
        XCTAssertEqual(WordBoundaries.words(in: text, NSRange(location: text.length, length: 0)), [])
    }
}
