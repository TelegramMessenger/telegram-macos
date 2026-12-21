import XCTest
import InputDataUI
@testable import SettingsUI
final class StickerSettingsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "stickers.archived",
        "stickers.customEmoji",
        "stickers.featured",
        "stickers.installed",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesStickerSettingsScreensWithBundledDocuments() throws {
        StickerSettingsLoomScreens.register()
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
