import Colors
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class ChatTextSpansBlocksTests: XCTestCase {
    func testOverlappingBlocksEndWithTheText() throws {
        let text = "one two three four"
        let length = text.utf16.count
        for separatesParagraphs in [false, true] {
            let blocks = ChatTextSpans.Blocks(quote: .init(main: PlatformColor(0x00ff00)), code: PlatformColor(0x996633), pre: PlatformColor(0x996633), isDark: false, separatesParagraphs: separatesParagraphs)
            for end in [length, length + 1, length + 1_000] {
                let entities = [MessageTextEntity(range: 0 ..< end, type: .BlockQuote(isCollapsed: false)),
                                MessageTextEntity(range: 4 ..< end, type: .Pre(language: "swift")), MessageTextEntity(range: 8 ..< 13, type: .Bold)]
                let quoted = try XCTUnwrap(ChatTextSpans.quoting(text, entities: entities, blocks: blocks))
                XCTAssertEqual(quoted.string, text)
                XCTAssertEqual(quoted.entities.sorted { $0.range.lowerBound < $1.range.lowerBound }, [
                    MessageTextEntity(range: 0 ..< length, type: .BlockQuote(isCollapsed: false)),
                    MessageTextEntity(range: 4 ..< length, type: ChatTextSpans.preFace), MessageTextEntity(range: 8 ..< 13, type: .Bold),
                ], "end \(end)")
            }
        }
    }
    func testSplitOverlappingQuotesRetainsHiddenPreFacesAndOwner() {
        let swift = MessageTextEntityType.Pre(language: "swift"), rust = MessageTextEntityType.Pre(language: "rust")
        let quote = MessageTextEntityType.BlockQuote(isCollapsed: false)
        let entities: [MessageTextEntity] = [.init(range: 1 ..< 5, type: swift), .init(range: 0 ..< 3, type: quote),
                                             .init(range: 3 ..< 7, type: rust), .init(range: 2 ..< 6, type: .Bold)]
        XCTAssertEqual(ChatTextSpans.separatingBlocks(entities, length: 7), [
            .init(range: 2 ..< 6, type: .Bold),
            .init(range: 1 ..< 3, type: ChatTextSpans.preFace), .init(range: 3 ..< 5, type: ChatTextSpans.preFace),
            .init(range: 0 ..< 3, type: quote), .init(range: 3 ..< 5, type: swift), .init(range: 5 ..< 7, type: rust),
        ])
    }

    func testLinksAreCutInTheOrderOfTheText() {
        let links: [(range: NSRange, value: Any)] = [(NSRange(location: 17, length: 11), "site"), (NSRange(location: 4, length: 7), "peer")]
        let segments = ChatTextSpans.linking([.init("ask @helper, "), .init("see example.org")], links: links, color: .white)
        XCTAssertEqual(segments.map(\.text), ["ask ", "@helper", ", ", "see ", "example.org"])
        XCTAssertEqual(segments.map { $0.link as? String }, [nil, "peer", nil, nil, "site"])
    }

    func testParagraphPlacementKeepsMappedQuoteAndBold() throws {
        let text = "a\nx\nb"
        let blocks = ChatTextSpans.Blocks(quote: .init(main: PlatformColor(0x00ff00)), code: PlatformColor(0x996633), pre: PlatformColor(0x996633), isDark: false)
        let entities = [MessageTextEntity(range: 1..<4, type: .BlockQuote(isCollapsed: false)), MessageTextEntity(range: 0..<5, type: .Bold)]
        let result = try XCTUnwrap(ChatTextSpans.quoting(text, entities: entities, blocks: blocks))
        XCTAssertEqual(result.string, text)
        XCTAssertEqual(result.entities, [MessageTextEntity(range: 2..<3, type: .BlockQuote(isCollapsed: false)), MessageTextEntity(range: 0..<5, type: .Bold)])
    }
}
