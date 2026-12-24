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
}
