import CryptoKit
import Foundation
import XCTest
@testable import AIAssistantUI

final class AIAssistantWidgetHTMLTests: XCTestCase {
    func testBuiltInHTMLMatchesPersistedWidgetSignatures() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("SHA-256 requires CryptoKit") }
        let widgets = [
            (AIAssistantActivityWidget.html, "b459140d3ce9a2c24cf3cd75e939f8ba9967106230104aa59a4be82ac8360a2c"),
            (AIAssistantStatusWidget.html, "21470f41102177934212843931b6954c07fdb89e7778c36676b494306036a7d0"),
            (AIAssistantLoopWidget.html, "ce939088712340bedc7c3ecfcb9a2b728c38173f08d702f229607b6ef4fdf002"),
            (AIAssistantPlanWidget.html, "4def424ec78833f35f9a021927b25191c9ba85f6a63063cade36b5bf7513c2e4"),
            (AIAssistantLiveWidget.html, "d0e2a8a7f2a3e5137de557da52adf6421f577d95d85b9382b5ee3ec09d4bac6a"),
            (AIAssistantConfirmWidget.html, "635faece38e24259269752cc27578a62b15e0f6a0969b3d270550c94bc2fe66a"),
        ]
        for (html, signature) in widgets {
            let digest = SHA256.hash(data: Data(html.utf8)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, signature)
        }
    }

    func testStockWidgetsAreFoundByTheirExactBytes() {
        for stock in AIAssistantStockWidget.kinds {
            let copy = String(decoding: Array(stock.html.utf8), as: UTF8.self)
            XCTAssertEqual(AIAssistantStockWidget.kind(stock.html)?.html, stock.html)
            XCTAssertEqual(AIAssistantStockWidget.kind(copy)?.html, stock.html)
            var changed = Array(stock.html.utf8)
            changed[0] = changed[0] == 0x3C ? 0x3E : 0x3C
            XCTAssertNil(AIAssistantStockWidget.kind(String(decoding: changed, as: UTF8.self)))
            XCTAssertNil(AIAssistantStockWidget.kind(stock.html + " "))
            XCTAssertNil(AIAssistantStockWidget.kind(String(stock.html.dropLast())))
        }
        XCTAssertNil(AIAssistantStockWidget.kind(""))
        XCTAssertEqual(AIAssistantStockWidget.kind(AIAssistantActivityWidget.html)?.isActivity, true)
        XCTAssertEqual(AIAssistantStockWidget.kind(AIAssistantCompactWidget.html)?.isCompact, true)
        XCTAssertEqual(AIAssistantStockWidget.kind(AIAssistantStatusWidget.html)?.isActivity, false)
    }
}
