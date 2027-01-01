import Colors
import LoomApp
import MessageTypes
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class ExactTextEditsTests: XCTestCase {
    private let color = PlatformColor(0x000000)
    private let joining = ["🏽", "\u{FE0F}", "\u{200D}🔥", "\u{301}"]

    func testACopiedCustomEmojiLeavesWhatJoinsItsPlaceholder() throws {
        for next in joining {
            let spans = ChatTextSpans("a", color: color, font: .normal(.text)).appending(.customEmoji(1, color: color, font: .normal(.text), text: "👍"))
                .appending(ChatTextSpans(next + "b", color: color, font: .normal(.text)))
            let copy = try XCTUnwrap(spans.copy(NSRange(location: 0, length: spans.string.utf16.count), trims: false, linkURL: { _ in nil }))
            XCTAssertEqual(Array(copy.text.utf16), Array(("a👍" + next + "b").utf16))
        }
    }

    func testAPartOfAServiceTextIsReplacedExactly() {
        let texts = ["a👍🏽b", "e\u{301}x", "\n\u{300}\u{200D}a", "\r\nx", "❤\u{200D}🔥", "🇺🇿🇫🇷"]
        for text in texts {
            var cuts = [0]
            for scalar in text.unicodeScalars { cuts.append(cuts[cuts.count - 1] + scalar.utf16.count) }
            for (index, start) in cuts.enumerated() {
                for end in cuts[index...] {
                    for word in ["", "Ann", "\u{301}"] {
                        let composer = ChatTextComposer(text)
                        composer.replaceCharacters(in: NSRange(location: start, length: end - start), with: ChatTextComposer(word))
                        var units = Array(text.utf16)
                        units.replaceSubrange(start ..< end, with: Array(word.utf16))
                        XCTAssertEqual(Array(composer.string.utf16), units)
                    }
                }
            }
        }
    }

    func testAMarkOnAPartOfACharacterKeepsTheText() {
        let part = 1 ..< 3
        let date = resolveFormattedDateEntities("😀😀", entities: [.init(range: part, type: .FormattedDate(format: .relative, date: 0))])
        XCTAssertTrue(date.text.hasPrefix("\u{FFFD}") && date.text.hasSuffix("\u{FFFD}"))
        let emoji = ChatTextSpans(message: "😀😀", entities: [.init(range: part, type: .CustomEmoji(stickerPack: nil, fileId: 1))], fontSize: 13, color: color, emoji: .embedded([:]))
        XCTAssertEqual(emoji?.string, "\u{FFFD}🤡\u{FFFD}")
    }

    func testPartsOfADocumentKeepTheirLettersAndTheBoldOnes() {
        let parts: Value = [["text": "To "], ["text": "\u{200D}**Ann**", "bold": true], ["text": "!"]]
        let spans = ChatTextComposer(runs: parts, color: color, font: .normal(.text), bold: .medium(.text)).spans(color: color)
        XCTAssertEqual(Array(spans.string.utf16), Array("To \u{200D}**Ann**!".utf16))
        XCTAssertEqual([0, 3, 11].map(spans.face(at:)), [.normal(.text), .medium(.text), .normal(.text)])
    }
}
