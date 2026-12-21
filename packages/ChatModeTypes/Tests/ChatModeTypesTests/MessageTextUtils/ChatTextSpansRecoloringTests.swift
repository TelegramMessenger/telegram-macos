import AppKit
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
        let message = try XCTUnwrap(ChatTextSpans(message: text, entities: entities, fontSize: 13, color: .black, linkColor: .blue, codeColor: .brown,
                                                  blocks: .init(quote: .init(main: .green, secondary: .cyan, tertiary: nil), code: .brown, pre: .gray, isDark: false),
                                                  link: { type, _ in if case let .TextUrl(url) = type { return url } else { return nil } }))
        let emoji = ChatTextSpans.customEmoji(7, color: .orange, font: .systemFont(ofSize: 15), spoken: "party", text: "🎉")
        let composer = ChatTextComposer("start ", color: .black, font: .systemFont(ofSize: 13))
        composer.add(link: url, for: composer.append(string: "رابط", color: .blue, font: .boldSystemFont(ofSize: 13)), color: .blue)
        for source in [message, emoji.appending(message).appending(emoji), composer.spans(color: .gray)] {
            for ink in [NSColor.red, .white] {
                let result = source.recolored(.purple).recolored(ink)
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
                XCTAssertTrue(quotes.allSatisfy { $0.main == ink && $0.secondary == ink && $0.tertiary == nil && $0.style.collapsible })
            }
        }
        XCTAssertEqual(message.links.map { $0.value as? String }, [url + "/ar", url])
        XCTAssertTrue(emoji.appending(message).recolored(.red).spoken.contains("party"))
    }
}
