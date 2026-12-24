import LoomCore
import SwiftSignalKit
import StarsRules
import XCTest

final class GiftWearActionTests: XCTestCase {
    private func call(_ results: Atomic<[String]>) -> (LoomCall, LoomCallToken) {
        let token = LoomCallToken { result in
            if case let .failure(error) = result { _ = results.modify { $0 + [error.value.asString ?? ""] } }
        }
        return (LoomCall(token: token) { _, _ in }, token)
    }

    func testOnlyOneGiftIsPutOnAtATime() {
        let action = GiftWearAction()
        let errors = Atomic<[String]>(value: [])
        let pending = ValuePipe<GiftWearAction.Outcome>()
        var applied = 0
        action.perform(pending.signal(), call: call(errors).0) { if case .applied = $0 { applied += 1 } }
        action.perform(.single(.applied), call: call(errors).0) { _ in XCTFail("a second gift started") }
        XCTAssertEqual(errors.with { $0 }, ["cancelled"])
        pending.putNext(.applied)
        XCTAssertEqual(applied, 1)
        action.perform(.single(.applied), call: call(errors).0) { _ in applied += 1 }
        XCTAssertEqual(applied, 2)
    }

    func testAClosedScreenCancelsTheRequestAndTakesNoMore() {
        let action = GiftWearAction()
        let errors = Atomic<[String]>(value: [])
        let pending = ValuePipe<GiftWearAction.Outcome>()
        action.perform(pending.signal(), call: call(errors).0) { _ in XCTFail("the screen is closed") }
        action.setActive(false)
        pending.putNext(.applied)
        action.perform(.single(.applied), call: call(errors).0) { _ in XCTFail("the screen is closed") }
        XCTAssertEqual(errors.with { $0 }, ["cancelled", "cancelled"])
        XCTAssertFalse(action.isActive)
    }
}
