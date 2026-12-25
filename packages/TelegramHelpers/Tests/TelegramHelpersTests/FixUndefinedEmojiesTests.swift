import Foundation
import TelegramCore
import XCTest
@testable import TelegramHelpers

final class FixUndefinedEmojiesTests: XCTestCase {
    private func attributedRoute(_ text: String, _ entities: [MessageTextEntity]) -> (String, [NSRange]) {
        let string = NSMutableAttributedString(string: text)
        for (index, entity) in entities.enumerated() {
            string.addAttribute(NSAttributedString.Key("entity\(index)"), value: index, range: NSRange(location: entity.range.lowerBound, length: entity.range.count))
        }
        let symbols: [(String, String)] = [("✌", "✌️"), ("❤", "❤️"), ("♥", "❤️"), ("1⃣", "1️⃣"), ("➡", "➡️")]
        for (from, to) in symbols {
            while true {
                let range = (string.string as NSString).range(of: from)
                guard range.location != NSNotFound else { break }
                string.replaceCharacters(in: range, with: to)
            }
        }
        let ranges = entities.indices.map { index -> NSRange in
            var found: [NSRange] = []
            string.enumerateAttribute(NSAttributedString.Key("entity\(index)"), in: NSRange(location: 0, length: string.length)) { value, range, _ in
                if value != nil { found.append(range) }
            }
            return found.reduce(found.first ?? NSRange(location: 0, length: 0)) { NSUnionRange($0, $1) }
        }
        return (string.string, ranges)
    }

    func testAHeartInsideALongerEmojiIsReplacedOnce() {
        for (text, wanted) in [("❤\u{200D}🔥", "❤\u{FE0F}\u{200D}🔥"), ("a ❤\u{200D}🩹 ❤", "a ❤\u{FE0F}\u{200D}🩹 ❤\u{FE0F}"), ("👩\u{200D}❤\u{200D}👨", "👩\u{200D}❤\u{FE0F}\u{200D}👨"),
                               ("👩\u{200D}❤\u{200D}💋\u{200D}👨", "👩\u{200D}❤\u{FE0F}\u{200D}💋\u{200D}👨")] {
            let fixed = fixingUndefinedEmojies(text, entities: [.init(range: 0 ..< text.utf16.count, type: .Bold)])
            XCTAssertEqual(Array(fixed.text.utf16), Array(wanted.utf16))
            XCTAssertEqual(fixed.entities.map(\.range), [0 ..< wanted.utf16.count])
        }
    }

    func testEntitiesFollowTheReplacedSymbolsLikeAttributes() {
        let text = "a✌b ❤ love ♥ x 1⃣ go ➡ end ✌"
        let source = text as NSString
        func range(_ part: String) -> Range<Int> {
            let found = source.range(of: part)
            return found.location ..< NSMaxRange(found)
        }
        let entities: [MessageTextEntity] = [
            .init(range: range("a✌b"), type: .Bold),
            .init(range: range("✌b ❤"), type: .Italic),
            .init(range: range("love"), type: .Underline),
            .init(range: range("♥ x 1⃣"), type: .Spoiler),
            .init(range: range("go"), type: .Code),
            .init(range: range("➡ end ✌"), type: .Strikethrough),
        ]
        let fixed = fixingUndefinedEmojies(text, entities: entities)
        let reference = attributedRoute(text, entities)
        XCTAssertEqual(fixed.text, reference.0)
        XCTAssertEqual(fixed.entities.map { NSRange(location: $0.range.lowerBound, length: $0.range.count) }, reference.1)
        XCTAssertEqual(fixed.entities.map(\.type), entities.map(\.type))
    }
}
