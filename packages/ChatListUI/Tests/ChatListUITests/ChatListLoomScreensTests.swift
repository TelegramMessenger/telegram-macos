import XCTest
import InputDataUI
import LoomCore
@testable import ChatListUI

final class ChatListLoomScreensTests: XCTestCase {
    private let screenIds = [
        "contacts.add",
        "main.update",
        "chatlist.folders",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesChatListScreensWithBundledDocuments() throws {
        ChatListLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            if id == "chatlist.folders" {
                XCTAssertTrue(entry.requiresAccount)
                XCTAssertNotNil(entry.makeConfiguration)
            }
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
