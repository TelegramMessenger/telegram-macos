import Foundation
import FoundationUtils
import XCTest

final class MessagePartsTests: XCTestCase {
    private func old(_ message: String, _ limit: Int) -> [String] {
        let text = NSString(string: message)
        if text.length < limit { return [message] }
        var parts: [String] = [], start = 0
        while start < text.length {
            let chunk = NSString(string: text.substring(with: NSRange(location: start, length: min(limit, text.length - start))))
            var index = chunk.length
            if index >= limit {
                func cut(_ matches: (Int) -> Bool) -> Int? { stride(from: chunk.length, to: 0, by: -1).first(where: matches) }
                func isIn(_ set: CharacterSet) -> (Int) -> Bool { { chunk.substring(with: NSRange(location: $0 - 1, length: 1)).rangeOfCharacter(from: set) != nil } }
                index = cut { chunk.substring(with: NSRange(location: max(0, $0 - 2), length: 2)) == "\n\n" } ?? cut(isIn(.newlines)) ?? cut(isIn(.whitespaces)) ?? index
            }
            parts.append(chunk.substring(to: index))
            start += index
        }
        return parts
    }

    func testPartsMatchTheOldCode() {
        let alphabet = ["a", "б", " ", "\n", "\n\n", "\t", "\u{2028}", "\u{a0}", "\r\n", "x", "y"]
        var random = SystemRandomNumberGenerator()
        for index in 0 ..< 4000 {
            let limit = [2, 3, 7, 16][index % 4], text = (0 ..< Int.random(in: 0 ... 60, using: &random)).map { _ in alphabet.randomElement(using: &random)! }.joined()
            XCTAssertEqual(messageParts(text, limit: limit), old(text, limit), text.debugDescription)
        }
    }

    func testNothingIsLostAndNoCharacterIsBroken() {
        let text = String(repeating: "👩‍🚀🇳🇴ab", count: 900)
        let parts = messageParts(text, limit: 4096)
        XCTAssertEqual(parts.joined(), text)
        XCTAssertFalse(parts.joined().contains("\u{fffd}"))
        XCTAssertLessThanOrEqual(parts.map(\.utf16.count).max() ?? 0, 4096)
        XCTAssertEqual(messageParts("one\n\ntwo\nthree four", limit: 12), ["one\n\n", "two\n", "three four"])
        XCTAssertEqual(messageParts("", limit: 4096), [""])
    }
}
