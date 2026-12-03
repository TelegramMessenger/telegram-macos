import XCTest
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import ChatExportUI

final class ChatExportLoomScreensTests: XCTestCase {
    private let screenIds = [
        "chat.export",
        "export.account",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.chatExportLoadHistoryPage)
        super.tearDown()
    }

    func testRegisterPopulatesChatExportScreensWithBundledDocuments() throws {
        ChatExportLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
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
