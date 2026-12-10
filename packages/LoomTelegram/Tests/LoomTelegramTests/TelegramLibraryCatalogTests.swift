import Foundation
import LoomCore
import XCTest
@testable import LoomTelegram

final class TelegramLibraryCatalogTests: XCTestCase {
    func testBundledCatalogPreservesLibraryScopesAndDeclarations() {
        let registry = LoomTelegramLibraries.registry()

        XCTAssertEqual(LoomTelegramLibraries.library("selfAuction"), LoomTelegramLibraries.starGiftSelfAuction)
        XCTAssertTrue(LoomTelegramLibraries.declarations.contains(LoomTelegramLibraries.starGiftSelfAuction))
        XCTAssertEqual(registry.libraries["payments"], LoomTelegramLibraries.payments)
        XCTAssertFalse(LoomTelegramLibraries.declarations.contains(LoomTelegramLibraries.payments))
        XCTAssertNil(registry.libraries["mock"])
        XCTAssertEqual(LoomTelegramLibraries.library("mock"), LoomTelegramLibraries.mockups)
        XCTAssertEqual(registry.function("payments.addCard")?.sensitive, .money)
        XCTAssertEqual(registry.function("chatHeader.moveMonoforum")?.parameters, ["namespace", "from", "to"])
    }

    func testCatalogRejectsInvalidFunctionDeclarations() {
        let invalid = [
            #"{"name":"tap","kind":"action","access":"unknown","summary":""}"#,
            #"{"name":"tap","kind":"action","access":"app","sensitive":"unknown","summary":""}"#,
            #"{"name":"tap","kind":"action","access":"app","optional":1,"summary":""}"#,
        ]
        for function in invalid {
            let catalog = #"[{"name":"feature","summary":"","functions":[\#(function)]}]"#
            XCTAssertThrowsError(try TelegramLibraryCatalog(data: Data(catalog.utf8)))
        }
    }
}
