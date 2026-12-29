import Foundation
import Colors
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class ChatTextSpansRecoloringTests: XCTestCase {
    func testRecoloringChangesOnlyTheInk() throws {
        let text = "bold nested link مرحبا بالعالم quote"
        let url = "https://telegram.org"
        let entities = [("bold nested", .Bold), ("nested", .Italic), ("nested link", .TextUrl(url: url)), ("مرحبا بالعالم", .Bold), ("بالعالم", .Underline),
                        ("بالعالم", .TextUrl(url: url + "/ar")), ("quote", .BlockQuote(isCollapsed: true))].map { (part: String, type: MessageTextEntityType) in
            let range = (text as NSString).range(of: part)
            return MessageTextEntity(range: range.location ..< NSMaxRange(range), type: type)
        }
        let message = try XCTUnwrap(ChatTextSpans(message: text, entities: entities, fontSize: 13, color: .black, linkColor: PlatformColor(0x0000ff), codeColor: PlatformColor(0x996633),
                                                  blocks: .init(quote: .init(main: PlatformColor(0x00ff00), secondary: PlatformColor(0x00ffff), tertiary: nil), code: PlatformColor(0x996633), pre: PlatformColor(white: 0.5, alpha: 1), isDark: false),
                                                  link: { type, _ in if case let .TextUrl(url) = type { return url } else { return nil } }))
        let emoji = ChatTextSpans.customEmoji(7, color: PlatformColor(0xff8000), font: .systemFont(ofSize: 15), spoken: "party", text: "🎉")
        let composer = ChatTextComposer("start ", color: .black, font: .systemFont(ofSize: 13))
        composer.add(link: url, for: composer.append(string: "رابط", color: PlatformColor(0x0000ff), font: .boldSystemFont(ofSize: 13)), color: PlatformColor(0x0000ff))
        for source in [message, emoji.appending(message).appending(emoji), composer.spans(color: PlatformColor(white: 0.5, alpha: 1))] {
            for ink in [PlatformColor(0xff0000), .white] {
                let result = source.recolored(PlatformColor(0x800080)).recolored(ink)
                XCTAssertEqual(result.string, source.string)
                XCTAssertEqual(result.spoken, source.spoken)
                XCTAssertEqual(result.marks.map { "\($0)" }, source.marks.map { "\($0)" })
                XCTAssertEqual(result.links.map { "\($0)" }, source.links.map { "\($0)" })
                XCTAssertEqual(result.emojis.map { "\($0)" }, source.emojis.map { "\($0)" })
                for (run, original) in zip(result.spans.rich.runs, source.spans.rich.runs) {
                    var restored = run
                    restored.color = original.color
                    restored.quote = original.quote
                    XCTAssertEqual(restored, original)
                }
                XCTAssertEqual(result.spans.rich.runs.count, source.spans.rich.runs.count)
                for index in 0 ..< source.string.utf16.count {
                    XCTAssertEqual(result.face(at: index), source.face(at: index))
                    XCTAssertEqual(result.ink(at: index), ink)
                }
                let quotes = try XCTUnwrap(result.quotedParagraph()).quotes
                XCTAssertEqual(quotes.map(\.range), source.blocks.map(\.range))
                XCTAssertTrue(quotes.allSatisfy { $0.main == ink.cgColor && $0.secondary == ink.cgColor && $0.tertiary == nil && $0.style.collapsible })
            }
        }
        XCTAssertEqual(message.links.map { $0.value as? String }, [url + "/ar", url])
        XCTAssertTrue(emoji.appending(message).recolored(PlatformColor(0xff0000)).spoken.contains("party"))
    }

    func testDetectedLinksKeepUncoveredPiecesAndRefuseEmojiCuts() throws {
        var source = ChatTextSpans("abcdef", color: .black, font: .systemFont(ofSize: 13))
        source.links = [.init(range: NSRange(location: 0, length: 6), value: "old")]
        let overlaid = try XCTUnwrap(source.overlaying(links: [(NSRange(location: 2, length: 2), "new")], color: PlatformColor(0x0000ff)))
        XCTAssertEqual(overlaid.string, "abcdef")
        XCTAssertEqual(overlaid.links.map(\.range), [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2), NSRange(location: 4, length: 2)])
        XCTAssertEqual(overlaid.links.map { $0.value as? String }, ["old", "new", "old"])
        let emoji = ChatTextSpans.customEmoji(7, color: .black, font: .systemFont(ofSize: 13))
        XCTAssertNil(emoji.overlaying(links: [(NSRange(location: 1, length: 1), "partial")], color: .black))
    }
}
