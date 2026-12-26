import Foundation
import TelegramCore
import XCTest
@testable import ChatCompactRows

final class ChatCompactGameContentTests: XCTestCase {
    func testAGameShowsItsTitleOnceAndNeverItsShortName() {
        let game = TelegramMediaGame(gameId: 1, accessHash: 1, name: "sample", title: "Sample Game", description: "A small game", image: nil, file: nil)
        let content = ChatCompactTextEntry.gameContent(game)
        XCTAssertEqual([content.websiteName, content.title, content.text].compactMap { $0 }, ["Sample Game", "A small game"])
    }

    func testPrepareMediaRunsOffMainThreadWhenCalledOnMainAndInlineOffMain() {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertTrue(ChatCompactRowHelpers.prepareMedia { !Thread.isMainThread })
        let done = expectation(description: "background")
        DispatchQueue.global().async {
            let value = ChatCompactRowHelpers.prepareMedia { !Thread.isMainThread ? 42 : 0 }
            XCTAssertEqual(value, 42)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}
