import LoomCore
import SwiftSignalKit
import StarsRules
import XCTest

final class GiftWearActionTests: XCTestCase {
    private let action = GiftWearAction()
    private let errors = Atomic<[String]>(value: [])
    private let pending = ValuePipe<GiftWearAction.Outcome>()

    private var call: LoomCall {
        let token = LoomCallToken { [errors] result in
            if case let .failure(error) = result { _ = errors.modify { $0 + [error.value.asString ?? ""] } }
        }
        return LoomCall(token: token) { _, _ in }
    }

    func testOnlyOneGiftIsPutOnAtATime() {
        var applied = 0
        action.perform(pending.signal(), call: call) { if case .applied = $0 { applied += 1 } }
        action.perform(.single(.applied), call: call) { _ in XCTFail("a second gift started") }
        XCTAssertEqual(errors.with { $0 }, ["cancelled"])
        pending.putNext(.applied)
        XCTAssertEqual(applied, 1)
        action.perform(.single(.applied), call: call) { _ in applied += 1 }
        XCTAssertEqual(applied, 2)
    }

    func testAClosedScreenCancelsTheRequestAndTakesNoMore() {
        action.perform(pending.signal(), call: call) { _ in XCTFail("the screen is closed") }
        action.setActive(false)
        pending.putNext(.applied)
        action.perform(.single(.applied), call: call) { _ in XCTFail("the screen is closed") }
        XCTAssertEqual(errors.with { $0 }, ["cancelled", "cancelled"])
        XCTAssertFalse(action.isActive)
    }
}
