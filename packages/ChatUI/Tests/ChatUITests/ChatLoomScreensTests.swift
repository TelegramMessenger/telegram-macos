import XCTest
import InputDataUI
import LoomCore
@testable import ChatUI

final class ChatLoomScreensTests: XCTestCase {
    private let screenIds = [
        "chat.declinesuggestpost",
        "chat.edit_post_suggestion",
        "chat.fact_check",
        "chat.newcontact",
        "chat.rich_editor.code_language",
        "chat.vcard",
        "chat.delete_group_messages",
        "chat.dice.stake",
        "chat.rich_editor.formula",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesChatScreensWithBundledDocuments() throws {
        ChatLoomScreens.register()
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
}
