import InputDataUI
import XCTest
import Postbox
import TelegramCore
import TelegramTheme
@testable import ChatListUI

final class SearchControllerEntriesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestTheme.scaledOnce
    }

    func testSearchResultsBindTheirRowContentToTheScreen() {
        let host: Any.Type = ChatListSearchLoomResults.self
        XCTAssertTrue(host is LoomScreenLibrary.Type)
    }

}
