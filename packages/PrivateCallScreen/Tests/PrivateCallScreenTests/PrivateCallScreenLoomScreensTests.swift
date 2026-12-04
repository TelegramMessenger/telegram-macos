import XCTest
import InputDataUI
import LoomCore
@testable import PrivateCallScreen

final class PrivateCallScreenLoomScreensTests: XCTestCase {
    private let screenIds = [
        "call.peer",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesThePrivateCallScreenWithItsBundledDocument() throws {
        PrivateCallScreenLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertFalse(entry.requiresAccount, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
