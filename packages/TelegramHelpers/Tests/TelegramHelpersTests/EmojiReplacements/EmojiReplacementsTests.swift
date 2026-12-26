import XCTest
@testable import TelegramHelpers

final class EmojiReplacementsTests: XCTestCase {
    private func replaced(_ input: String, skipping literals: [NSRange]) -> String {
        let result = NSMutableString(string: input)
        for replacement in input.emojiShortcutReplacements(skipping: literals).reversed() {
            result.replaceCharacters(in: replacement.range, with: replacement.emoji)
        }
        return result as String
    }

    func testEveryShortcutIsAStandaloneToken() {
        let keys = emojiReplacements.keys.sorted()
        let input = keys.joined(separator: " ")
        let expected = keys.compactMap { emojiReplacements[$0] }.joined(separator: " ")
        XCTAssertEqual(replaced(input, skipping: []), expected)
    }

    func testEveryFlagOfThePanelHasAShortcut() {
        let flags = EmojiOrdering.bundled.categories[EmojiCategory.flags.rawValue].filter { $0.unicodeScalars.allSatisfy { (0x1F1E6 ... 0x1F1FF).contains($0.value) } }
        XCTAssertEqual(Set(flags), Set(emojiReplacements.filter { $0.key.hasPrefix(":flag_") && $0.key.count == 9 }.values))
        XCTAssertEqual([":flag_de:", ":flag_gb:", ":flag_uk:", ":flag_zw:", ":flag_black:"].map { emojiReplacements[$0] }, ["🇩🇪", "🇬🇧", "🇬🇧", "🇿🇼", "🏴"])
        XCTAssertEqual([":clock1:", ":clock12:", ":clock130:", ":clock1230:", ":clock13:"].map { emojiReplacements[$0] }, ["🕐", "🕛", "🕜", "🕧", nil])
    }

    func testShortcutsAmongOrdinaryWordsKeepUTF16OffsetsAndLiteralRanges() {
        let prefix = String(repeating: "Meet Alice at noon. 👩‍💻 e\u{301} 東京 ", count: 80)
        let input = prefix + "xylophone XD :) <3 :smile: :joy: hello"
        let literal = (input as NSString).range(of: "<3")
        XCTAssertEqual(replaced(input, skipping: [literal]), prefix + "xylophone 😆 🙂 <3 😄 😂 hello")
        XCTAssertEqual(input.emojiShortcutReplacements(skipping: []).first { $0.emoji == "😄" }?.range, (input as NSString).range(of: ":smile:"))
    }

    func testWhitespaceAndPunctuationBoundaries() {
        let input = ":)\u{00a0}:smile:\t<3\r\n:joy:\u{2028}XD\u{3000}:-)! 👩🏾‍🚀:) :D! :)b e\u{301} :P"
        let expected = "🙂\u{00a0}😄\t❤️\r\n😂\u{2028}😆\u{3000}:-)! 👩🏾‍🚀:) :D! :)b e\u{301} 😛"
        XCTAssertEqual(replaced(input, skipping: []), expected)
    }

    func testShortcutBoundariesMatchFoundationWhitespace() {
        for value in Array(0 ... 127) + [0x85, 0xa0, 0x1680, 0x200b, 0x2028, 0x2029, 0x3000, 0x1f680] {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let separator = String(scalar)
            let input = "👩🏾‍🚀 :smile:" + separator + ":joy:"
            let splits = CharacterSet.whitespacesAndNewlines.contains(scalar)
            let literal = (input as NSString).range(of: ":joy:")
            XCTAssertEqual(replaced(input, skipping: [literal]), splits ? "👩🏾‍🚀 😄" + separator + ":joy:" : input)
        }
    }

    func testLiteralOffsetsSurviveDifferentReplacementLengths() {
        let input = "👋 :smile: :joy: :P :smile: end"
        let joy = (input as NSString).range(of: ":joy:")
        let last = (input as NSString).range(of: ":smile:", options: .backwards)
        XCTAssertEqual(replaced(input, skipping: [last, NSRange(location: joy.location + 1, length: 1)]), "👋 😄 :joy: 😛 :smile: end")
        XCTAssertEqual(input.emojiShortcutReplacements(skipping: []).map(\.range), [(input as NSString).range(of: ":smile:"), joy, (input as NSString).range(of: ":P"), last])
    }
}
