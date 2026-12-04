import Foundation
import XCTest
import InputDataUI
import LoomCore
@testable import AuthUI

final class AuthLoomScreensTests: XCTestCase {
    private let screenIds = [
        "auth.loading",
        "auth.root",
        "auth.code",
        "auth.awaitingreset",
        "auth.signup",
        "auth.password",
        "auth.emailsetup",
        "auth.phone",
        "auth.email",
        "auth.word",
        "auth.qr",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesAuthScreensWithBundledDocuments() throws {
        AuthLoomScreens.register()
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
