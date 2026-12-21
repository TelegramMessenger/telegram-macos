import LoomTelegramAPI
import XCTest

final class LoomInlineResultsTests: XCTestCase {
    func testOffsetsStayScopedToTheSameBotChatAndQuery() throws {
        let query = LoomInlineQuery(bot: 12, chat: 15, text: "🍒")
        let next = try XCTUnwrap(query.next("second"))
        XCTAssertEqual(next, LoomInlineQuery(bot: 12, chat: 15, text: "🍒", offset: "second"))
        XCTAssertNil(next.next("second"))
        XCTAssertNil(next.next(""))
        XCTAssertNil(next.next(nil))
        let provider = LoomInlineResults.mock([
            query: .init(ids: ["a"], next: next, attachment: 1),
            next: .init(ids: ["b", "c"], next: nil, attachment: 2)
        ])
        var pages: [Int] = [], ids: [String] = []
        var cursor: LoomInlineQuery? = query
        var completed = 0
        while let request = cursor, pages.count < 3 {
            let cancel = provider.request(request, { page in
                cursor = page?.next
                if let page { pages.append(page.attachment); ids += page.ids }
            }, { completed += 1 })
            cancel()
        }
        XCTAssertEqual(completed, 2)
        XCTAssertEqual(pages, [1, 2])
        XCTAssertEqual(ids, ["a", "b", "c"])
    }
}
