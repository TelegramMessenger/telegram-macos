import InputDataUI
import XCTest
@testable import CallsUI

final class CallAskTests: XCTestCase {
    func testCallConfirmationsAskWithTheRegisteredCallPalette() {
        CallAsk.register()
        XCTAssertEqual(CallAsk.palette, "call")
        XCTAssertNotNil(LoomAsk.palettes[CallAsk.palette])
    }
}
