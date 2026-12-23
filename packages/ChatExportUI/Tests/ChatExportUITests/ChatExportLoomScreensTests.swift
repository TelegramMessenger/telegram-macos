import XCTest
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import ChatExportUI

final class ChatExportLoomScreensTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.chatExportLoadHistoryPage)
        super.tearDown()
    }

    func testChatExportAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId, MessageHistoryAnchorIndex, Int, Atomic<ChatLocationContextHolder?>, ChatLocationInput), Signal<MessageHistoryView, NoError>>.chatExportLoadHistoryPage.name, "chatExport.loadHistoryPage")
        XCTAssertFalse(AppActions.isRegistered(.chatExportLoadHistoryPage))
        AppActions.register(.chatExportLoadHistoryPage) { _, _ in .never() }
        XCTAssertTrue(AppActions.isRegistered(.chatExportLoadHistoryPage))
        AppActions.unregister(.chatExportLoadHistoryPage)
        XCTAssertFalse(AppActions.isRegistered(.chatExportLoadHistoryPage))
    }
}
