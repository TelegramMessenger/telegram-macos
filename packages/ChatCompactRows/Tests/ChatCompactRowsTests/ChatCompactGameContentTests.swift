import TelegramCore
import XCTest
@testable import ChatCompactRows

final class ChatCompactGameContentTests: XCTestCase {
    func testAGameShowsItsTitleOnceAndNeverItsShortName() {
        let game = TelegramMediaGame(gameId: 1, accessHash: 1, name: "sample", title: "Sample Game", description: "A small game", image: nil, file: nil)
        let content = ChatCompactTextEntry.gameContent(game)
        XCTAssertEqual([content.websiteName, content.title, content.text].compactMap { $0 }, ["Sample Game", "A small game"])
    }
}
