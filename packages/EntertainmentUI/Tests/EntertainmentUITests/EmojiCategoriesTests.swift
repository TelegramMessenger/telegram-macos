@testable import EntertainmentUI
import TelegramHelpers
import XCTest

final class EmojiCategoriesTests: XCTestCase {
    func testThePickerShowsTheCategoriesOfTheSharedStore() {
        let read = expectation(description: "categories")
        var shown: [Int: [String]] = [:]
        DispatchQueue.global().async {
            shown = emojiesInstance
            read.fulfill()
        }
        wait(for: [read], timeout: 60)
        XCTAssertEqual((1...8).map { shown[$0] ?? [] }, EmojiPanelStore.shared.panel().categories)
        XCTAssertEqual(shown.count, EmojiCategory.allCases.count)
    }

    func testTheLocalEmojiOfAQueryIsItsWholeShortcut() {
        let queries = ["smile", "thumbsup", "heart eyes", "thumbs up", ":smile:", "smile:", "cat::dog", "D\u{200B}(", "", "nosuchword", "SMILE"]
        XCTAssertEqual(queries.map(PickerEmojiData.localEmoji), [["😄"], ["👍"], ["😍"], [], [], [], [], [], [], [], []])
    }
}
